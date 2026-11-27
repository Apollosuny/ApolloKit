import Darwin
import Foundation
import IOKit

/// Cumulative CPU time across all cores, in scheduler ticks since boot.
public struct CPUTicks: Sendable, Equatable {
    public var user: UInt32
    public var system: UInt32
    public var idle: UInt32
    public var nice: UInt32

    public init(user: UInt32, system: UInt32, idle: UInt32, nice: UInt32) {
        self.user = user
        self.system = system
        self.idle = idle
        self.nice = nice
    }

    /// Share of the elapsed ticks spent busy. The kernel counters are 32-bit, so deltas use wrapping subtraction.
    public func usage(since previous: CPUTicks) -> Double? {
        let busy = UInt64(user &- previous.user) + UInt64(system &- previous.system) + UInt64(nice &- previous.nice)
        let total = busy + UInt64(idle &- previous.idle)
        guard total > 0 else { return nil }
        return Double(busy) / Double(total)
    }
}

/// Memory in use, counted the way Activity Monitor's "Memory Used" does: app memory + wired + compressed.
public struct MemoryUsage: Sendable, Equatable {
    public var usedBytes: UInt64
    public var totalBytes: UInt64

    public init(usedBytes: UInt64, totalBytes: UInt64) {
        self.usedBytes = usedBytes
        self.totalBytes = totalBytes
    }

    public init(pageSize: UInt64, internalPages: UInt64, purgeablePages: UInt64, wiredPages: UInt64, compressorPages: UInt64, totalBytes: UInt64) {
        let appPages = internalPages > purgeablePages ? internalPages - purgeablePages : 0
        let used = (appPages + wiredPages + compressorPages) * pageSize
        self.init(usedBytes: min(used, totalBytes), totalBytes: totalBytes)
    }

    public var fraction: Double {
        totalBytes > 0 ? Double(usedBytes) / Double(totalBytes) : 0
    }
}

/// Cumulative bytes through one network interface since it came up.
public struct NetworkInterfaceCounters: Sendable, Equatable {
    public var name: String
    public var receivedBytes: UInt64
    public var sentBytes: UInt64

    public init(name: String, receivedBytes: UInt64, sentBytes: UInt64) {
        self.name = name
        self.receivedBytes = receivedBytes
        self.sentBytes = sentBytes
    }

    /// Only physical Ethernet/Wi-Fi interfaces (`en*`). VPN tunnels (`utun*`), AWDL and bridges carry traffic
    /// that also crosses `en*`, so counting them would double the rate.
    public var isCounted: Bool { name.hasPrefix("en") }
}

/// Raw counters read at one moment; rates come from comparing two samples.
public struct SystemMetricsSample: Sendable, Equatable {
    /// Seconds since boot, so the interval between samples is immune to wall-clock changes.
    public var uptime: TimeInterval
    public var cpu: CPUTicks?
    public var memory: MemoryUsage?
    public var network: [NetworkInterfaceCounters]
    /// 0...1, or `nil` when the GPU driver does not publish utilization.
    public var gpuUsage: Double?

    public init(uptime: TimeInterval, cpu: CPUTicks?, memory: MemoryUsage?, network: [NetworkInterfaceCounters], gpuUsage: Double?) {
        self.uptime = uptime
        self.cpu = cpu
        self.memory = memory
        self.network = network
        self.gpuUsage = gpuUsage
    }
}

public struct SystemMetrics: Sendable, Equatable {
    /// 0...1 for CPU and GPU; `nil` when unknown (first sample, or unsupported hardware).
    public var cpuUsage: Double?
    public var gpuUsage: Double?
    public var memory: MemoryUsage?
    public var downloadBytesPerSecond: Double?
    public var uploadBytesPerSecond: Double?

    public init(cpuUsage: Double? = nil, gpuUsage: Double? = nil, memory: MemoryUsage? = nil, downloadBytesPerSecond: Double? = nil, uploadBytesPerSecond: Double? = nil) {
        self.cpuUsage = cpuUsage
        self.gpuUsage = gpuUsage
        self.memory = memory
        self.downloadBytesPerSecond = downloadBytesPerSecond
        self.uploadBytesPerSecond = uploadBytesPerSecond
    }

    /// CPU and network need a previous sample; without one only the instantaneous values are filled in.
    public init(from previous: SystemMetricsSample?, to current: SystemMetricsSample) {
        self.init(gpuUsage: current.gpuUsage, memory: current.memory)
        guard let previous else { return }

        if let now = current.cpu, let before = previous.cpu {
            cpuUsage = now.usage(since: before)
        }

        let elapsed = current.uptime - previous.uptime
        guard elapsed > 0 else { return }
        let before = Dictionary(previous.network.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        var received: UInt64 = 0
        var sent: UInt64 = 0
        for interface in current.network where interface.isCounted {
            // An interface that just appeared, or whose counters reset, contributes nothing this round.
            guard let old = before[interface.name] else { continue }
            if interface.receivedBytes >= old.receivedBytes { received += interface.receivedBytes - old.receivedBytes }
            if interface.sentBytes >= old.sentBytes { sent += interface.sentBytes - old.sentBytes }
        }
        downloadBytesPerSecond = Double(received) / elapsed
        uploadBytesPerSecond = Double(sent) / elapsed
    }
}

/// Reads system counters through Mach, sysctl and IOKit. No root or entitlements needed.
public struct SystemMetricsReader: Sendable {
    private let host = mach_host_self()

    public init() {}

    public func sample() -> SystemMetricsSample {
        SystemMetricsSample(
            uptime: ProcessInfo.processInfo.systemUptime,
            cpu: cpuTicks(),
            memory: memoryUsage(),
            network: networkCounters(),
            gpuUsage: gpuUsage()
        )
    }

    func cpuTicks() -> CPUTicks? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let ticks = info.cpu_ticks
        return CPUTicks(
            user: ticks.0,   // CPU_STATE_USER
            system: ticks.1, // CPU_STATE_SYSTEM
            idle: ticks.2,   // CPU_STATE_IDLE
            nice: ticks.3    // CPU_STATE_NICE
        )
    }

    func memoryUsage() -> MemoryUsage? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        var pageSize: vm_size_t = 0
        guard result == KERN_SUCCESS, host_page_size(host, &pageSize) == KERN_SUCCESS else { return nil }
        return MemoryUsage(
            pageSize: UInt64(pageSize),
            internalPages: UInt64(stats.internal_page_count),
            purgeablePages: UInt64(stats.purgeable_count),
            wiredPages: UInt64(stats.wire_count),
            compressorPages: UInt64(stats.compressor_page_count),
            totalBytes: ProcessInfo.processInfo.physicalMemory
        )
    }

    /// Uses `NET_RT_IFLIST2` because its `if_data64` counters are 64-bit; `getifaddrs` wraps at 4 GB.
    func networkCounters() -> [NetworkInterfaceCounters] {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var length = 0
        guard sysctl(&mib, UInt32(mib.count), nil, &length, nil, 0) == 0, length > 0 else { return [] }
        var buffer = [UInt8](repeating: 0, count: length)
        guard sysctl(&mib, UInt32(mib.count), &buffer, &length, nil, 0) == 0 else { return [] }

        var counters: [NetworkInterfaceCounters] = []
        buffer.withUnsafeBytes { raw in
            var offset = 0
            while offset + MemoryLayout<if_msghdr>.size <= length {
                let header = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
                guard header.ifm_msglen > 0 else { break }
                defer { offset += Int(header.ifm_msglen) }

                guard header.ifm_type == RTM_IFINFO2,
                      offset + MemoryLayout<if_msghdr2>.size <= length,
                      header.ifm_flags & IFF_LOOPBACK == 0
                else { continue }
                let message = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                var nameBuffer = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                let name = nameBuffer.withUnsafeMutableBufferPointer { buffer in
                    if_indextoname(UInt32(message.ifm_index), buffer.baseAddress).map { String(cString: $0) }
                }
                guard let name else { continue }
                counters.append(NetworkInterfaceCounters(
                    name: name,
                    receivedBytes: message.ifm_data.ifi_ibytes,
                    sentBytes: message.ifm_data.ifi_obytes
                ))
            }
        }
        return counters
    }

    /// GPU drivers publish utilization in the IORegistry. The keys are undocumented, so a missing key means
    /// "unknown" rather than an error. Apple Silicon uses "Device Utilization %"; some Intel/AMD drivers use
    /// "GPU Activity(%)". With several GPUs the busiest one is reported.
    func gpuUsage() -> Double? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iterator) }

        var busiest: Int?
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            guard let property = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0),
                  let statistics = property.takeRetainedValue() as? [String: Any],
                  let percent = (statistics["Device Utilization %"] ?? statistics["GPU Activity(%)"]) as? Int
            else { continue }
            busiest = max(busiest ?? 0, percent)
        }
        return busiest.map { Double(min(max($0, 0), 100)) / 100 }
    }
}
