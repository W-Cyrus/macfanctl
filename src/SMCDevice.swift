import Foundation
import Darwin

struct SensorResolution: Equatable {
    let keys: [String]
    let matchedPrefixes: [String]
    let fallbackPrefixes: [String]?
}

typealias CPUSensorResolution = SensorResolution

protocol FanHardware {
    var fanCount: Int { get }
    func read(_ key: String) -> Double?
    func write(_ key: String, _ value: Double) -> Int32
    func fanMode(_ index: Int) -> UInt8?
    func setFanMode(_ index: Int, _ mode: UInt8) -> Int32
    func fans(_ indices: [Int]?) -> [SMCDevice.Fan]
    func discoverSensors(prefixes: [String]) -> [String]
    func temperature(keys: [String], mode: String) -> (value: Double?, samples: [(String, Double)])
    func fanSnapshot(_ fan: SMCDevice.Fan) -> FanSnapshot
    func power() -> (system: Double?, chip: Double?)
}

extension FanHardware {
    private func resolveSensors(
        prefixes: [String],
        allowFallback: Bool,
        fallbackGroups: [[String]]
    ) -> SensorResolution {
        let direct = discoverSensors(prefixes: prefixes)
        if !direct.isEmpty, !allowFallback || temperature(keys: direct, mode: "max").value != nil {
            return SensorResolution(keys: direct, matchedPrefixes: prefixes, fallbackPrefixes: nil)
        }
        if allowFallback {
            for candidate in fallbackGroups where candidate != prefixes {
                let keys = discoverSensors(prefixes: candidate)
                if !keys.isEmpty, temperature(keys: keys, mode: "max").value != nil {
                    return SensorResolution(keys: keys, matchedPrefixes: candidate, fallbackPrefixes: candidate)
                }
            }
        }
        return SensorResolution(keys: direct, matchedPrefixes: prefixes, fallbackPrefixes: nil)
    }

    /// Resolve CPU temperature sensor keys from configured prefixes, falling
    /// back across known Apple Silicon SMC key families only when the
    /// configured prefixes are built-in defaults (`["Tp", "Te"]` or legacy
    /// `["TPD", "TRD"]`). Explicit custom prefixes remain fail-closed.
    func resolveCPUSensors(prefixes: [String]) -> SensorResolution {
        let allowFallback = (prefixes == defaultCPUSensorPrefixes || prefixes == legacyCPUSensorPrefixes)
        return resolveSensors(prefixes: prefixes,
                              allowFallback: allowFallback,
                              fallbackGroups: fallbackCPUSensorPrefixGroups)
    }

    /// Resolve GPU temperature sensor keys from configured prefixes, falling
    /// back to base Apple M1's active GPU thermal diodes (`Th1a..Th1z`,
    /// `Ts1a..Ts1z`) when `["Tg"]` is absent or reports only disabled stubs.
    func resolveGPUSensors(prefixes: [String]) -> SensorResolution {
        let allowFallback = (prefixes == defaultGPUSensorPrefixes)
        return resolveSensors(prefixes: prefixes,
                              allowFallback: allowFallback,
                              fallbackGroups: fallbackGPUSensorPrefixGroups)
    }
}

struct SMCPowerKeys {
    private let systemKey: String?
    private let chipKey: String?

    init(read: (String) -> Double?) {
        systemKey = ["PSTR"].first { Self.watts($0, read: read) != nil }
        chipKey = ["PDTR", "PHPC", "PCPC"].first { Self.watts($0, read: read) != nil }
    }

    func sample(read: (String) -> Double?) -> (system: Double?, chip: Double?) {
        (systemKey.flatMap { Self.watts($0, read: read) }, chipKey.flatMap { Self.watts($0, read: read) })
    }

    private static func watts(_ key: String, read: (String) -> Double?) -> Double? {
        guard let value = read(key), value.isFinite, value > 0.1, value < 300 else { return nil }
        return value
    }
}

/// Thin Swift wrapper over the C AppleSMC bridge.
final class SMCDevice: FanHardware {
    struct Fan {
        let index: Int
        let minRPM: Double
        let maxRPM: Double
    }

    private var fanModeKeys: [Int: String] = [:]
    private lazy var powerKeys = SMCPowerKeys(read: read)

    init?() {
        if smc_open() != 0 { return nil }
    }
    deinit { smc_close() }

    var fanCount: Int {
        var value: UInt8 = 0
        guard smc_read_u8("FNum", &value) == 0 else { return 0 }
        return Int(value)
    }

    func read(_ key: String) -> Double? {
        var value = 0.0
        return smc_read_number(key, &value) == 0 ? value : nil
    }

    // Discover once, then revalidate each sample of the cached keys.
    func power() -> (system: Double?, chip: Double?) {
        powerKeys.sample(read: read)
    }

    func readU8(_ key: String) -> UInt8? {
        var value: UInt8 = 0
        return smc_read_u8(key, &value) == 0 ? value : nil
    }

    @discardableResult func writeU8(_ key: String, _ value: UInt8) -> Int32 {
        smc_write_u8(key, value)
    }

    @discardableResult func write(_ key: String, _ value: Double) -> Int32 {
        smc_write_number(key, value)
    }

    private func modeKey(for index: Int) -> String? {
        if let key = fanModeKeys[index] { return key }
        // AppleSMC key names are case-sensitive and differ across models.
        for key in ["F\(index)Md", "F\(index)md"] where readU8(key) != nil {
            fanModeKeys[index] = key
            return key
        }
        return nil
    }

    func fanMode(_ index: Int) -> UInt8? {
        guard let key = modeKey(for: index) else { return nil }
        return readU8(key)
    }

    func setFanMode(_ index: Int, _ mode: UInt8) -> Int32 {
        guard let key = modeKey(for: index) else { return -20 }
        return writeU8(key, mode)
    }

    func fans(_ indices: [Int]?) -> [Fan] {
        let count = fanCount
        guard count > 0 else { return [] }
        // SMC keys are exactly four characters, so fan index 10+ cannot be
        // expressed as F%dMn/F%dMx. Apple Silicon has at most two fans; ignore
        // anything beyond index 9 rather than constructing a truncated key.
        let maxIndex = min(count, 10)
        let wanted = indices ?? Array(0..<maxIndex)
        return wanted.filter { $0 >= 0 && $0 < maxIndex }.compactMap { i in
            // Never invent a range: a fallback 0..7000 could command a fan
            // below its hardware minimum. If either bound is unreadable, leave
            // this fan untouched (system auto) instead of guessing.
            guard let mn = read("F\(i)Mn"), let mx = read("F\(i)Mx"),
                  mn.isFinite, mx.isFinite, mn >= 0, mx > 0, mx > mn else {
                return nil
            }
            return Fan(index: i, minRPM: mn, maxRPM: mx)
        }
    }

    func discoverSensors(prefixes: [String]) -> [String] {
        guard !prefixes.isEmpty else { return [] }
        let count = Int(smc_key_count())
        guard count > 0 else { return [] }
        var result: [String] = []
        var buffer = [CChar](repeating: 0, count: 5)
        for i in 0..<count {
            if smc_key_at(UInt32(i), &buffer) != 0 { continue }
            let key = String(cString: buffer)
            if prefixes.contains(where: { key.hasPrefix($0) }) { result.append(key) }
        }
        return result.sorted()
    }

    static func isValidTemperature(_ value: Double) -> Bool {
        value.isFinite && value >= 5.0 && value <= 120.0
    }

    private static func filterPowerGated(
        samples: [(String, Double)],
        referenceTemp: Double?,
        mode: String
    ) -> (value: Double?, samples: [(String, Double)]) {
        let filtered: [(String, Double)]
        if let referenceTemp, referenceTemp >= 25.0 {
            filtered = samples.filter { _, v in
                v.isFinite && v >= 15.0 && !(v < 20.0 && referenceTemp - v >= 15.0)
            }
        } else {
            filtered = samples
        }
        guard !filtered.isEmpty else { return (nil, []) }
        let values = filtered.map(\.1)
        let aggregate = mode == "avg" ? values.reduce(0, +) / Double(values.count) : values.max()!
        return (aggregate, filtered)
    }

    /// On some Apple Silicon Pro/Max chips, parked/clock-gated CPU diodes
    /// can report implausibly low temperatures (< 15°C) while active cores on
    /// the same silicon are warm (>= 25°C). Filter those dropouts before aggregating.
    static func filterPowerGatedCPU(
        samples: [(String, Double)],
        mode: String
    ) -> (value: Double?, samples: [(String, Double)]) {
        let referenceTemp = samples.map(\.1).filter(\.isFinite).max()
        return filterPowerGated(samples: samples, referenceTemp: referenceTemp, mode: mode)
    }

    /// On Apple Silicon unified SoCs, idle power-gated GPU thermal diodes can
    /// report implausibly low temperatures (< 15°C) while the CPU die on the
    /// same silicon is warm (>= 25°C). Filter those dropouts before aggregating.
    static func filterPowerGatedGPU(
        samples: [(String, Double)],
        cpu: Double?,
        mode: String
    ) -> (value: Double?, samples: [(String, Double)]) {
        filterPowerGated(samples: samples, referenceTemp: cpu, mode: mode)
    }

    /// Returns the aggregate temperature and every valid per-key sample.
    func temperature(keys: [String], mode: String) -> (value: Double?, samples: [(String, Double)]) {
        var values: [Double] = []
        var samples: [(String, Double)] = []
        for key in keys {
            if let v = read(key), Self.isValidTemperature(v) {
                values.append(v)
                samples.append((key, v))
            }
        }
        guard !values.isEmpty else { return (nil, samples) }
        let value = mode == "avg" ? values.reduce(0, +) / Double(values.count) : values.max()!
        return (value, samples)
    }

    /// A malformed SMC float can decode as NaN/Inf. Those values make
    /// JSONEncoder throw, which would replace the whole status document with
    /// `{}`. Clamp them to a finite fallback before they reach a snapshot.
    private func finite(_ value: Double?, fallback: Double = 0) -> Double {
        guard let value = value, value.isFinite else { return fallback }
        return value
    }

    func fanSnapshot(_ fan: Fan) -> FanSnapshot {
        let actual = max(0, finite(read("F\(fan.index)Ac")))
        let target = max(0, finite(read("F\(fan.index)Tg")))
        let minRPM = max(0, finite(fan.minRPM))
        let maxRPM = max(minRPM, max(0, finite(fan.maxRPM, fallback: minRPM)))
        return FanSnapshot(index: fan.index,
                           actual: actual,
                           target: target,
                           minRPM: minRPM,
                           maxRPM: maxRPM,
                           mode: Int(fanMode(fan.index) ?? 0))
    }
}
