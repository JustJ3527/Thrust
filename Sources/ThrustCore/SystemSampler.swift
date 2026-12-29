import Darwin
import Foundation
import IOKit
import IOKit.ps

/// Lit l'état de la machine. Les débits sont calculés entre deux appels à `sample()`.
public final class SystemSampler {
    private var previousTicks: [[UInt32]] = []
    private var previousNetwork: (bytesIn: UInt64, bytesOut: UInt64)?
    private var previousDisk: (read: UInt64, written: UInt64)?
    private var previousDate: Date?
    private let efficiencyCores: Set<Int>
    private let chip: String
    private var battery: (date: Date, value: BatteryStats?)?
    private let sensors: SensorReader

    public init() {
        chip = Self.sysctlString("machdep.cpu.brand_string") ?? "Mac"
        efficiencyCores = Self.readEfficiencyCores()
        sensors = SensorReader(chip: chip)
    }

    public func sample() -> SystemSnapshot {
        let now = Date()
        let elapsed = previousDate.map { max(now.timeIntervalSince($0), 0.001) }
        previousDate = now
        return SystemSnapshot(
            chip: chip, cpu: cpu(), memory: memory(), disk: disk(elapsed),
            gpu: gpu(), network: network(elapsed), battery: batteryCached(now),
            sensors: sensors.sample(elapsed: elapsed))
    }

    // MARK: Processeur

    private func cpu() -> CPUStats {
        var count: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &count, &info, &infoCount) == KERN_SUCCESS,
              let info else { return CPUStats(performance: [], efficiency: [], user: 0, system: 0) }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info),
                          vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride))
        }
        let states = Int(CPU_STATE_MAX)
        let ticks = (0..<Int(count)).map { core in
            (0..<states).map { UInt32(bitPattern: info[core * states + $0]) }
        }
        var performance: [Double] = [], efficiency: [Double] = []
        var userSum: UInt64 = 0, systemSum: UInt64 = 0, allSum: UInt64 = 0
        for (index, core) in ticks.enumerated() {
            let before = index < previousTicks.count ? previousTicks[index] : [UInt32](repeating: 0, count: states)
            let delta = (0..<states).map { UInt64(core[$0] &- before[$0]) }
            let user = delta[Int(CPU_STATE_USER)] + delta[Int(CPU_STATE_NICE)]
            let system = delta[Int(CPU_STATE_SYSTEM)]
            let total = user + system + delta[Int(CPU_STATE_IDLE)]
            let load = total > 0 && !previousTicks.isEmpty ? Double(user + system) / Double(total) * 100 : 0
            if efficiencyCores.contains(index) { efficiency.append(load) } else { performance.append(load) }
            if !previousTicks.isEmpty { userSum += user; systemSum += system; allSum += total }
        }
        previousTicks = ticks
        let scale = allSum > 0 ? 100 / Double(allSum) : 0
        return CPUStats(performance: performance, efficiency: efficiency,
                        user: Double(userSum) * scale, system: Double(systemSum) * scale)
    }

    private static func readEfficiencyCores() -> Set<Int> {
        var result = Set<Int>()
        var index = 0
        while true {
            let entry = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/cpus/cpu\(index)")
            guard entry != 0 else { break }
            defer { IOObjectRelease(entry) }
            if let data = IORegistryEntryCreateCFProperty(entry, "cluster-type" as CFString, nil, 0)?
                .takeRetainedValue() as? Data, data.first == UInt8(ascii: "E") {
                result.insert(index)
            }
            index += 1
        }
        return result
    }

    // MARK: Mémoire

    private func memory() -> MemoryStats {
        var statistics = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let status = withUnsafeMutablePointer(to: &statistics) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        var page: vm_size_t = 0
        host_page_size(host, &page)
        let size = UInt64(page)
        let ok = status == KERN_SUCCESS
        let internalPages = UInt64(statistics.internal_page_count)
        let purgeable = UInt64(statistics.purgeable_count)

        var swap = xsw_usage()
        var swapSize = MemoryLayout<xsw_usage>.size
        sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0)

        return MemoryStats(
            total: ProcessInfo.processInfo.physicalMemory,
            app: ok ? (internalPages > purgeable ? internalPages - purgeable : 0) * size : 0,
            wired: ok ? UInt64(statistics.wire_count) * size : 0,
            compressed: ok ? UInt64(statistics.compressor_page_count) * size : 0,
            swapUsed: swap.xsu_used,
            pressure: MemoryPressure(rawValue: Self.sysctlInt("kern.memorystatus_vm_pressure_level") ?? 1) ?? .normal)
    }

    // MARK: Disque

    private func disk(_ elapsed: TimeInterval?) -> DiskStats {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        let values = try? url.resourceValues(forKeys: [
            .volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey,
        ])
        var read: UInt64 = 0, written: UInt64 = 0
        Self.forEachService("IOBlockStorageDriver") { entry in
            guard let stats = Self.property(entry, "Statistics") as? [String: Any] else { return }
            read += (stats["Bytes (Read)"] as? NSNumber)?.uint64Value ?? 0
            written += (stats["Bytes (Write)"] as? NSNumber)?.uint64Value ?? 0
        }
        let before = previousDisk
        previousDisk = (read, written)
        return DiskStats(
            name: values?.volumeName ?? "Macintosh HD",
            total: UInt64(values?.volumeTotalCapacity ?? 0),
            free: UInt64(max(values?.volumeAvailableCapacityForImportantUsage ?? 0, 0)),
            readPerSecond: Self.rate(read, before?.read, elapsed),
            writePerSecond: Self.rate(written, before?.written, elapsed))
    }

    // MARK: Graphiques

    private func gpu() -> GPUStats {
        var result = GPUStats(usage: 0, memory: 0, cores: 0)
        Self.forEachService("IOAccelerator") { entry in
            if let stats = Self.property(entry, "PerformanceStatistics") as? [String: Any] {
                result.usage = max(result.usage, (stats["Device Utilization %"] as? NSNumber)?.doubleValue ?? 0)
                result.memory += (stats["In use system memory"] as? NSNumber)?.uint64Value ?? 0
            }
            if let cores = Self.property(entry, "gpu-core-count") as? NSNumber { result.cores = cores.intValue }
        }
        return result
    }

    // MARK: Réseau

    private func network(_ elapsed: TimeInterval?) -> NetworkStats {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var length = 0
        var bytesIn: UInt64 = 0, bytesOut: UInt64 = 0
        if sysctl(&mib, 6, nil, &length, nil, 0) == 0, length > 0 {
            var buffer = [UInt8](repeating: 0, count: length)
            if sysctl(&mib, 6, &buffer, &length, nil, 0) == 0 {
                buffer.withUnsafeBytes { raw in
                    var offset = 0
                    while offset + MemoryLayout<if_msghdr>.size <= length {
                        let header = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
                        guard header.ifm_msglen > 0 else { break }
                        if Int32(header.ifm_type) == RTM_IFINFO2, offset + MemoryLayout<if_msghdr2>.size <= length {
                            let message = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                            var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE) + 1)
                            // Seules les interfaces physiques : un VPN compterait le trafic deux fois.
                            if if_indextoname(UInt32(message.ifm_index), &name) != nil,
                               String(cString: name).hasPrefix("en") {
                                bytesIn += message.ifm_data.ifi_ibytes
                                bytesOut += message.ifm_data.ifi_obytes
                            }
                        }
                        offset += Int(header.ifm_msglen)
                    }
                }
            }
        }
        let before = previousNetwork
        previousNetwork = (bytesIn, bytesOut)
        return NetworkStats(inPerSecond: Self.rate(bytesIn, before?.bytesIn, elapsed),
                            outPerSecond: Self.rate(bytesOut, before?.bytesOut, elapsed))
    }

    // MARK: Batterie

    private func batteryCached(_ now: Date) -> BatteryStats? {
        if let battery, now.timeIntervalSince(battery.date) < 10 { return battery.value }
        let value = readBattery()
        battery = (now, value)
        return value
    }

    private func readBattery() -> BatteryStats? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = description[kIOPSCurrentCapacityKey] as? Int,
                  let maximum = description[kIOPSMaxCapacityKey] as? Int, maximum > 0 else { continue }
            var cycles: Int?
            var health: Int?
            Self.forEachService("AppleSmartBattery") { entry in
                cycles = (Self.property(entry, "CycleCount") as? NSNumber)?.intValue
                // Selon le Mac, les capacités sont à la racine ou dans « BatteryData ».
                let data = Self.property(entry, "BatteryData") as? [String: Any]
                func capacity(_ key: String) -> Double? {
                    ((Self.property(entry, key) ?? data?[key]) as? NSNumber)?.doubleValue
                }
                if let nominal = capacity("NominalChargeCapacity"), let design = capacity("DesignCapacity"),
                   design > 0 {
                    health = min(100, Int(nominal / design * 100))
                }
            }
            return BatteryStats(
                percent: Int((Double(current) / Double(maximum) * 100).rounded()),
                charging: description[kIOPSIsChargingKey] as? Bool ?? false,
                pluggedIn: description[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue,
                cycles: cycles, health: health)
        }
        return nil
    }

    // MARK: Outils

    static func rate(_ current: UInt64, _ previous: UInt64?, _ elapsed: TimeInterval?) -> Double {
        guard let previous, let elapsed, current >= previous else { return 0 }
        return Double(current - previous) / elapsed
    }

    private static func forEachService(_ name: String, _ body: (io_registry_entry_t) -> Void) {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(name), &iterator) == KERN_SUCCESS
        else { return }
        defer { IOObjectRelease(iterator) }
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            body(entry)
            IOObjectRelease(entry)
        }
    }

    private static func property(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, nil, 0)?.takeRetainedValue()
    }

    private static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }

    private static func sysctlInt(_ name: String) -> Int? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname(name, &value, &size, nil, 0) == 0 ? Int(value) : nil
    }
}
