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
    struct MemoryBreakdown: Equatable {
        let used: UInt64
        let total: UInt64
        let app: UInt64
        let wired: UInt64
        let compressed: UInt64
        let cached: UInt64
    }
    var cpu: Double?
    var gpu: Double?
    var usedMemory: UInt64?
    var totalMemory: UInt64?
    var memoryBreakdown: MemoryBreakdown?
    var disk: Traffic?
    var network: Traffic?
}

final class SystemMetricsSampler: ObservableObject {
    enum Consumer: Hashable { case popover, overview }
    struct Counters {
        var cpu: [UInt32]?
        var gpu: Double? = nil
        var memory: (used: UInt64, total: UInt64)?
        var memoryBreakdown: SystemMetrics.MemoryBreakdown? = nil
        var disk: (UInt64, UInt64)?
        var network: (UInt64, UInt64)?
        var time: TimeInterval
    }

    private static let keyShowInPopover = "ui.modules.showInPopover"
    private static let keyShowInOverview = "ui.modules.showInOverview"

    @Published private(set) var metrics = SystemMetrics()
    @Published private(set) var modules: Set<MonitorModule>
    @Published private(set) var showInPopover: Bool
    @Published private(set) var showInOverview: Bool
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
        showInPopover = preferences.object(forKey: Self.keyShowInPopover) as? Bool ?? true
        showInOverview = preferences.object(forKey: Self.keyShowInOverview) as? Bool ?? true
        self.read = read
    }

    func isVisible(for consumer: Consumer) -> Bool {
        guard !modules.isEmpty else { return false }
        switch consumer {
        case .popover: return showInPopover
        case .overview: return showInOverview
        }
    }

    private var shouldSample: Bool {
        guard !modules.isEmpty else { return false }
        return activeConsumers.contains { isVisible(for: $0) }
    }

    func setShowInPopover(_ enabled: Bool) {
        guard enabled != showInPopover else { return }
        showInPopover = enabled
        preferences.set(enabled, forKey: Self.keyShowInPopover)
        syncTimerState()
    }

    func setShowInOverview(_ enabled: Bool) {
        guard enabled != showInOverview else { return }
        showInOverview = enabled
        preferences.set(enabled, forKey: Self.keyShowInOverview)
        syncTimerState()
    }

    func setModule(_ module: MonitorModule, enabled: Bool) {
        guard enabled != modules.contains(module) else { return }
        if enabled { modules.insert(module) } else { modules.remove(module) }
        preferences.set(enabled, forKey: "ui.modules.\(module.rawValue)")
        warmupWorkItem?.cancel()
        warmupWorkItem = nil
        resetSamples()
        syncTimerState(forceSample: true)
    }

    func setAllModules(enabled: Bool) {
        let target: Set<MonitorModule> = enabled ? Set(MonitorModule.allCases) : []
        guard target != modules else { return }
        modules = target
        for module in MonitorModule.allCases {
            preferences.set(enabled, forKey: "ui.modules.\(module.rawValue)")
        }
        warmupWorkItem?.cancel()
        warmupWorkItem = nil
        resetSamples()
        syncTimerState(forceSample: true)
    }

    func resetDefaultModules() {
        let target = MonitorModule.defaults
        let changed = target != modules || !showInPopover || !showInOverview
        guard changed else { return }
        modules = target
        showInPopover = true
        showInOverview = true
        for module in MonitorModule.allCases {
            preferences.set(target.contains(module), forKey: "ui.modules.\(module.rawValue)")
        }
        preferences.set(true, forKey: Self.keyShowInPopover)
        preferences.set(true, forKey: Self.keyShowInOverview)
        warmupWorkItem?.cancel()
        warmupWorkItem = nil
        resetSamples()
        syncTimerState(forceSample: true)
    }

    func setActive(_ consumer: Consumer, _ active: Bool) {
        if active { activeConsumers.insert(consumer) } else { activeConsumers.remove(consumer) }
        syncTimerState()
    }

    private func syncTimerState(forceSample: Bool = false) {
        if !shouldSample {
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
        } else if forceSample {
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
                    usedMemory: next.memory?.used ?? next.memoryBreakdown?.used,
                    totalMemory: next.memory?.total ?? next.memoryBreakdown?.total,
                    memoryBreakdown: next.memoryBreakdown,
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
        let mem = modules.contains(.memory) ? memoryUsage(host) : nil
        return Counters(cpu: modules.contains(.cpu) ? cpuTicks(host) : nil,
                        gpu: modules.contains(.gpu) ? gpuUtilization() : nil,
                        memory: mem.map { ($0.used, $0.total) },
                        memoryBreakdown: mem,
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

    /// Computes memory usage using the same formula as macOS Activity Monitor:
    /// Memory Used = App Memory (internal - purgeable) + Wired + Compressed.
    static func memoryBreakdown(from info: vm_statistics64, pageSize: UInt64, total: UInt64) -> SystemMetrics.MemoryBreakdown {
        let appPages = info.internal_page_count > info.purgeable_count
            ? UInt64(info.internal_page_count - info.purgeable_count)
            : 0
        let wiredPages = UInt64(info.wire_count)
        let compressedPages = UInt64(info.compressor_page_count)
        let cachedPages = UInt64(info.external_page_count) + UInt64(info.purgeable_count)

        let appBytes = appPages.multipliedReportingOverflow(by: pageSize).partialValue
        let wiredBytes = wiredPages.multipliedReportingOverflow(by: pageSize).partialValue
        let compressedBytes = compressedPages.multipliedReportingOverflow(by: pageSize).partialValue
        let cachedBytes = cachedPages.multipliedReportingOverflow(by: pageSize).partialValue
        let usedPages = appPages + wiredPages + compressedPages
        let usedBytes = min(total, usedPages.multipliedReportingOverflow(by: pageSize).partialValue)
        return SystemMetrics.MemoryBreakdown(
            used: usedBytes,
            total: total,
            app: appBytes,
            wired: wiredBytes,
            compressed: compressedBytes,
            cached: cachedBytes
        )
    }

    private static func memoryUsage(_ host: host_t) -> SystemMetrics.MemoryBreakdown? {
        var info = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        var hostPageSize: vm_size_t = 0
        let pageSize: UInt64 = host_page_size(host, &hostPageSize) == KERN_SUCCESS && hostPageSize > 0
            ? UInt64(hostPageSize)
            : UInt64(vm_kernel_page_size)
        let total = ProcessInfo.processInfo.physicalMemory
        return memoryBreakdown(from: info, pageSize: pageSize, total: total)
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
