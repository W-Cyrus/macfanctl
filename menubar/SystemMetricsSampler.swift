import Combine
import Darwin
import Foundation
import IOKit

enum MonitorModule: String, CaseIterable, Identifiable {
    case cpu, gpu, memory, power, disk, network

    var id: String { rawValue }
    var title: String {
        switch self {
        case .cpu: return tr("CPU 负载", "CPU Load")
        case .gpu: return tr("GPU 负载", "GPU Load")
        case .memory: return tr("内存占用", "Memory")
        case .power: return tr("实时功耗", "Power")
        case .disk: return tr("磁盘读写", "Disk I/O")
        case .network: return tr("网络速率", "Network")
        }
    }
    var symbol: String {
        switch self {
        case .cpu: return "cpu"
        case .gpu: return "square.3.layers.3d"
        case .memory: return "memorychip"
        case .power: return "bolt"
        case .disk: return "internaldrive"
        case .network: return "network"
        }
    }
    static let defaults: Set<Self> = [.cpu, .gpu, .memory, .power]
}

struct SystemMetrics {
    struct Traffic {
        let read: Double
        let write: Double
    }
    var cpu: Double?
    var gpu: Double?
    var usedMemory: UInt64?
    var totalMemory: UInt64?
    var disk: Traffic?
    var network: Traffic?
}

final class SystemMetricsSampler: ObservableObject {
    enum Consumer: Hashable { case popover, overview }
    struct Counters {
        var cpu: [UInt32]?
        var gpu: Double? = nil
        var memory: (used: UInt64, total: UInt64)?
        var disk: (UInt64, UInt64)?
        var network: (UInt64, UInt64)?
        var time: TimeInterval
    }

    @Published private(set) var metrics = SystemMetrics()
    @Published private(set) var modules: Set<MonitorModule>
    private(set) var activeConsumers: Set<Consumer> = []
    var isSampling: Bool { timer != nil }
    private var timer: Timer?
    private var previous: Counters?
    private var generation = 0
    private var inFlight = false
    private var warmupWorkItem: DispatchWorkItem?
    private let queue = DispatchQueue(label: "macfanctl.metrics", qos: .utility)
    private let preferences: UserDefaults
    private let read: (Set<MonitorModule>) -> Counters

    init(preferences: UserDefaults = .standard,
         read: @escaping (Set<MonitorModule>) -> Counters = SystemMetricsSampler.readCounters) {
        self.preferences = preferences
        modules = Set(MonitorModule.allCases.filter {
            preferences.object(forKey: "ui.modules.\($0.rawValue)") as? Bool ?? MonitorModule.defaults.contains($0)
        })
        self.read = read
    }

    func setModule(_ module: MonitorModule, enabled: Bool) {
        guard enabled != modules.contains(module) else { return }
        if enabled { modules.insert(module) } else { modules.remove(module) }
        preferences.set(enabled, forKey: "ui.modules.\(module.rawValue)")
        warmupWorkItem?.cancel()
        warmupWorkItem = nil
        resetSamples()
        if isSampling {
            sample()
            scheduleWarmupIfNeeded()
        }
    }

    func setActive(_ consumer: Consumer, _ active: Bool) {
        if active { activeConsumers.insert(consumer) } else { activeConsumers.remove(consumer) }
        if activeConsumers.isEmpty {
            warmupWorkItem?.cancel()
            warmupWorkItem = nil
            if let timer {
                timer.invalidate()
                self.timer = nil
                resetSamples()
            }
        } else if timer == nil {
            let timer = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in self?.sample() }
            timer.tolerance = 0.15
            self.timer = timer
            RunLoop.main.add(timer, forMode: .common)
            sample()
            scheduleWarmupIfNeeded()
        }
    }

    private func scheduleWarmupIfNeeded() {
        warmupWorkItem?.cancel()
        warmupWorkItem = nil
        guard isSampling, modules.contains(.cpu) || modules.contains(.disk) || modules.contains(.network) else {
            return
        }
        let targetGeneration = generation
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.warmupWorkItem = nil
            guard self.isSampling, self.generation == targetGeneration, !self.inFlight, self.previous != nil else {
                return
            }
            let needsWarmup = (self.modules.contains(.cpu) && self.metrics.cpu == nil)
                || (self.modules.contains(.disk) && self.metrics.disk == nil)
                || (self.modules.contains(.network) && self.metrics.network == nil)
            if needsWarmup {
                self.sample()
            }
        }
        warmupWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.30, execute: item)
    }

    private func resetSamples() {
        generation += 1
        previous = nil
        metrics = SystemMetrics()
    }

    private func sample() {
        guard isSampling, !inFlight else { return }
        let generation = generation
        let modules = modules
        inFlight = true
        queue.async { [weak self, read] in
            let next = read(modules)
            DispatchQueue.main.async {
                guard let self else { return }
                self.inFlight = false
                guard generation == self.generation else {
                    if self.isSampling {
                        self.sample()
                        self.scheduleWarmupIfNeeded()
                    }
                    return
                }
                let prior = self.previous
                self.previous = next
                let cpu = Self.cpuLoad(next.cpu, previous: prior?.cpu).map { min(1, max(0, $0)) }
                let gpu = next.gpu.flatMap { $0.isFinite ? min(1, max(0, $0)) : nil }
                self.metrics = SystemMetrics(
                    cpu: cpu,
                    gpu: gpu,
                    usedMemory: next.memory?.used, totalMemory: next.memory?.total,
                    disk: Self.rate(next.disk, previous: prior?.disk, elapsed: next.time - (prior?.time ?? next.time)),
                    network: Self.rate(next.network, previous: prior?.network, elapsed: next.time - (prior?.time ?? next.time)))
            }
        }
    }

    private static func cpuLoad(_ sample: [UInt32]?, previous: [UInt32]?) -> Double? {
        guard let sample, let previous, sample.count == previous.count else { return nil }
        let delta = zip(sample, previous).map { UInt64($0 &- $1) }
        let total = delta.reduce(0, +)
        guard total > 0 else { return nil }
        let idle = stride(from: Int(CPU_STATE_IDLE), to: delta.count, by: Int(CPU_STATE_MAX))
            .reduce(UInt64(0)) { $0 + delta[$1] }
        return Double(total - idle) / Double(total)
    }

    private static func rate(_ sample: (UInt64, UInt64)?, previous: (UInt64, UInt64)?,
                             elapsed: Double) -> SystemMetrics.Traffic? {
        guard let sample, let previous, elapsed > 0, sample.0 >= previous.0, sample.1 >= previous.1 else {
            return nil
        }
        return SystemMetrics.Traffic(read: Double(sample.0 - previous.0) / elapsed,
                                     write: Double(sample.1 - previous.1) / elapsed)
    }

    static func readCounters(_ modules: Set<MonitorModule>) -> Counters {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        return Counters(cpu: modules.contains(.cpu) ? cpuTicks(host) : nil,
                        gpu: modules.contains(.gpu) ? gpuUtilization() : nil,
                        memory: modules.contains(.memory) ? memoryUsage(host) : nil,
                        disk: modules.contains(.disk) ? diskBytes() : nil,
                        network: modules.contains(.network) ? networkBytes() : nil,
                        time: ProcessInfo.processInfo.systemUptime)
    }

    private static func gpuUtilization() -> Double? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"),
                                           &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        var best: Double?
        while true {
            let entry = IOIteratorNext(iterator)
            guard entry != 0 else { break }
            let stats = IORegistryEntryCreateCFProperty(entry, "PerformanceStatistics" as CFString,
                                                        kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? [String: Any]
            IOObjectRelease(entry)
            let raw = (stats?["Device Utilization %"] as? NSNumber)?.doubleValue
                ?? (stats?["Renderer Utilization %"] as? NSNumber)?.doubleValue
            if let raw, raw.isFinite {
                let normalized = min(1, max(0, raw / 100.0))
                best = best.map { max($0, normalized) } ?? normalized
            }
        }
        return best
    }

    private static func cpuTicks(_ host: host_t) -> [UInt32]? {
        var cpuCount: natural_t = 0
        var count: mach_msg_type_number_t = 0
        var buffer: processor_info_array_t?
        guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &cpuCount, &buffer, &count) == KERN_SUCCESS,
              let buffer else { return nil }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: buffer)),
                          vm_size_t(Int(count) * MemoryLayout<integer_t>.stride))
        }
        return UnsafeBufferPointer(start: buffer, count: Int(count)).map { UInt32(bitPattern: $0) }
    }

    private static func memoryUsage(_ host: host_t) -> (UInt64, UInt64)? {
        var info = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let total = ProcessInfo.processInfo.physicalMemory
        let pages = UInt64(info.active_count) + UInt64(info.wire_count) + UInt64(info.compressor_page_count)
        return (min(total, pages * UInt64(vm_kernel_page_size)), total)
    }

    private static func diskBytes() -> (UInt64, UInt64)? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"),
                                           &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        var bytes: (UInt64, UInt64) = (0, 0)
        var found = false
        while true {
            let driver = IOIteratorNext(iterator)
            guard driver != 0 else { break }
            let stats = IORegistryEntryCreateCFProperty(driver, "Statistics" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? [String: NSNumber]
            IOObjectRelease(driver)
            if let read = stats?["Bytes (Read)"], let write = stats?["Bytes (Write)"] {
                found = true
                bytes.0 += read.uint64Value
                bytes.1 += write.uint64Value
            }
        }
        return found ? bytes : nil
    }

    private static func networkBytes() -> (UInt64, UInt64)? {
        var addresses: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addresses) == 0, let head = addresses else { return nil }
        defer { freeifaddrs(head) }
        var bytes: (UInt64, UInt64) = (0, 0)
        var current: UnsafeMutablePointer<ifaddrs>? = head
        while let item = current {
            let address = item.pointee
            current = address.ifa_next
            guard address.ifa_addr.map({ Int32($0.pointee.sa_family) == AF_LINK }) == true,
                  address.ifa_flags & UInt32(IFF_LOOPBACK) == 0,
                  let data = address.ifa_data?.assumingMemoryBound(to: if_data.self).pointee else { continue }
            bytes.0 += UInt64(data.ifi_ibytes)
            bytes.1 += UInt64(data.ifi_obytes)
        }
        return bytes
    }
}
