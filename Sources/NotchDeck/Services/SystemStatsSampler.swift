import Darwin
import Foundation
import IOKit
import NotchDeckCore

/// Production StatsSampler: host_processor_info (CPU tick deltas),
/// host_statistics64 + sysctl (memory), getifaddrs (network rates),
/// IOKit IOAccelerator (GPU), URLResourceValues (disk).
/// Every metric degrades to nil ("n/a") instead of crashing, and no
/// private frameworks, SMC, or admin rights are involved.
@MainActor
final class SystemStatsSampler: StatsSampler {
    private var prevCPUTicks: [UInt32]?
    private var prevNetwork: [String: (down: UInt64, up: UInt64)] = [:]
    private var prevNetworkTime: Date?

    func sample(networkFilter: NetworkInterfaceFilter) -> SystemStats {
        var stats = SystemStats()
        stats.timestamp = Date()

        // CPU (total + per-core from tick deltas)
        if let ticks = cpuTicks() {
            if let prev = prevCPUTicks {
                stats.cpuTotalPercent = StatsDelta.cpuPercent(prevTicks: prev, currTicks: ticks)
                stats.perCorePercent = StatsDelta.cpuPerCorePercent(prevTicks: prev, currTicks: ticks)
            }
            prevCPUTicks = ticks
        }

        // Memory
        readMemory(into: &stats)

        // GPU (best effort)
        stats.gpuUtilizationPercent = gpuUtilization()

        // Network rates (first sample establishes the baseline -> nil rates)
        let rates = networkRates(filter: networkFilter)
        stats.networkDownBytesPerSecond = rates.down
        stats.networkUpBytesPerSecond = rates.up

        // Disk (boot volume)
        if let vals = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]),
           let total = vals.volumeTotalCapacity,
           let avail = vals.volumeAvailableCapacityForImportantUsage {
            stats.diskTotalBytes = UInt64(Int64(total))
            stats.diskUsedBytes = UInt64(max(Int64(0), Int64(total) - avail))
        }
        return stats
    }

    // MARK: - CPU

    private func cpuTicks() -> [UInt32]? {
        var numCPUs: mach_msg_type_number_t = 0
        var info: processor_info_array_t?
        var count: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &numCPUs, &info, &count) == KERN_SUCCESS,
              let info else { return nil }
        defer {
            let size = vm_size_t(count) * vm_size_t(MemoryLayout<integer_t>.size)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), size)
        }
        return Array(UnsafeBufferPointer(start: info, count: Int(count))).map { UInt32(bitPattern: $0) }
    }

    // MARK: - Memory

    private func readMemory(into stats: inout SystemStats) {
        var total: UInt64 = 0
        var size = MemoryLayout<UInt64>.size
        if sysctlbyname("hw.memsize", &total, &size, nil, 0) == 0 {
            stats.memoryTotalBytes = total
        }
        var pageSize: Int = 4096
        var pageSizeLen = MemoryLayout<Int>.size
        _ = sysctlbyname("hw.pagesize", &pageSize, &pageSizeLen, nil, 0)

        var vm = vm_statistics64_data_t()
        var vmCount = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &vm) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(vmCount)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &vmCount)
            }
        }
        guard kr == KERN_SUCCESS else { return }

        let ps = UInt64(pageSize)
        // Activity-Monitor-style used: active + wired + compressor.
        // (Inactive is reclaimable cache; speculative pages live in "free".)
        let usedPages = UInt64(vm.active_count) + UInt64(vm.wire_count) + UInt64(vm.compressor_page_count)
        stats.memoryUsedBytes = usedPages * ps
        stats.memoryAppBytes = UInt64(vm.internal_page_count) * ps // anonymous pages
        stats.memoryWiredBytes = UInt64(vm.wire_count) * ps
        stats.memoryCompressedBytes = UInt64(vm.compressor_page_count) * ps

        var level: Int32 = 0
        var levelSize = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &levelSize, nil, 0) == 0
            || sysctlbyname("kern.memorypressure", &level, &levelSize, nil, 0) == 0 {
            stats.memoryPressure = level == 1 ? .normal : level == 2 ? .warn : level == 4 ? .critical : .unknown
        }
    }

    // MARK: - GPU (IOKit IOAccelerator "Device Utilization %")

    private func gpuUtilization() -> Double? {
        let service = IOServiceGetMatchingService(kIOMasterPortDefault, IOServiceMatching("IOAccelerator"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var props: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dict = props?.takeRetainedValue() as? [String: Any],
              let perf = dict["PerformanceStatistics"] as? [String: Any],
              let value = perf["Device Utilization %"] as? NSNumber
        else { return nil }
        return value.doubleValue
    }

    // MARK: - Network (getifaddrs, 32-bit counter wraparound)

    private func networkRates(filter: NetworkInterfaceFilter) -> (down: Double?, up: Double?) {
        var ptr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ptr) == 0, let ptr else { return (nil, nil) }
        defer { freeifaddrs(ptr) }

        var current: [String: (down: UInt64, up: UInt64)] = [:]
        var node: UnsafeMutablePointer<ifaddrs>? = ptr
        while let currentNode = node {
            let ifa = currentNode.pointee
            if let addr = ifa.ifa_addr, addr.pointee.sa_family == UInt8(AF_LINK) {
                let name = String(cString: ifa.ifa_name)
                if name != "lo0", includeInterface(name, filter: filter),
                   let dataPtr = ifa.ifa_data {
                    let data = dataPtr.assumingMemoryBound(to: if_data.self).pointee
                    current[name] = (UInt64(data.ifi_ibytes), UInt64(data.ifi_obytes))
                }
            }
            node = ifa.ifa_next
        }

        let now = Date()
        defer {
            prevNetwork = current
            prevNetworkTime = now
        }
        guard let prevTime = prevNetworkTime, !prevNetwork.isEmpty else { return (nil, nil) }
        let elapsed = now.timeIntervalSince(prevTime)
        guard elapsed > 0 else { return (nil, nil) }

        var downDelta: UInt64 = 0
        var upDelta: UInt64 = 0
        for (name, counts) in current {
            guard let prev = prevNetwork[name] else { continue }
            downDelta += StatsDelta.counterDelta(prev: prev.down, curr: counts.down, modulus: 1 << 32)
            upDelta += StatsDelta.counterDelta(prev: prev.up, curr: counts.up, modulus: 1 << 32)
        }
        return (Double(downDelta) / elapsed, Double(upDelta) / elapsed)
    }

    private func includeInterface(_ name: String, filter: NetworkInterfaceFilter) -> Bool {
        switch filter {
        case .all:
            return name.hasPrefix("en") || name.hasPrefix("bridge")
        case .wifi:
            return name == "en0" // Wi-Fi is en0 on virtually all Macs
        case .ethernet:
            return name.hasPrefix("en") && name != "en0"
        }
    }
}
