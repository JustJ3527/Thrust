import Foundation
import IOKit

public struct Fan: Codable, Sendable, Equatable {
    public var rpm: Double
    public var min: Double
    public var max: Double
}

/// Températures en °C, puissances en watts. Une valeur absente n'est pas mesurable sur ce Mac.
public struct SensorStats: Codable, Sendable, Equatable {
    public var cpu: Double?
    public var cpuHottest: Double?
    public var gpu: Double?
    public var ssd: Double?
    public var battery: Double?
    public var fans: [Fan]
    /// Consommation de tout le Mac.
    public var systemPower: Double?
    /// Ce que fournit l'adaptateur secteur.
    public var adapterPower: Double?
    public var gpuPower: Double?
    /// Positive en charge, négative en décharge.
    public var batteryPower: Double?
    /// État thermique annoncé par macOS : 0 normal, 1 tiède, 2 ralenti, 3 critique.
    public var thermalState: Int
}

/// Lit les capteurs sans droits administrateur et sans jamais rien écrire.
/// Les noms des capteurs ne sont pas documentés par Apple : les valeurs sont indicatives.
final class SensorReader {
    private let smc = SMC()
    private let cpuKeys: [String]
    private let gpuKeys: [String]
    private let energy = GPUEnergy()

    init(chip: String) {
        // Liste vérifiée sur M4 ; ailleurs, on prend tous les capteurs de la même famille.
        let m4 = chip.contains("M4")
        let all = m4 ? [] : (smc?.keys() ?? [])
        cpuKeys = m4 ? ["Te05", "Te09", "Te0H", "Te0S", "Tp01", "Tp05", "Tp09", "Tp0D", "Tp0V", "Tp0Y", "Tp0b", "Tp0e"]
            : all.filter { $0.hasPrefix("Tp") || $0.hasPrefix("Te") }
        gpuKeys = m4 ? ["Tg0G", "Tg0H", "Tg0K", "Tg0L", "Tg0d", "Tg0e", "Tg0j", "Tg0k"]
            : all.filter { $0.hasPrefix("Tg") }
    }

    func cpuTemperature() -> Double? { Self.average(temperatures(cpuKeys)) }

    func sample(elapsed: TimeInterval?) -> SensorStats {
        let cpu = temperatures(cpuKeys), gpu = temperatures(gpuKeys)
        let count = Int(smc?.value("FNum") ?? 0)
        let fans = (0..<min(count, 4)).compactMap { index -> Fan? in
            guard let rpm = smc?.value("F\(index)Ac") else { return nil }
            return Fan(rpm: rpm, min: smc?.value("F\(index)Mn") ?? 0, max: smc?.value("F\(index)Mx") ?? 0)
        }
        return SensorStats(
            cpu: Self.average(cpu), cpuHottest: cpu.max(), gpu: Self.average(gpu),
            ssd: temperatures(["TH0x"]).first, battery: temperatures(["TB0T"]).first, fans: fans,
            systemPower: power("PSTR"), adapterPower: power("PDTR"),
            gpuPower: energy?.watts(elapsed: elapsed), batteryPower: Self.batteryPower(),
            thermalState: ProcessInfo.processInfo.thermalState.rawValue)
    }

    private func temperatures(_ keys: [String]) -> [Double] {
        keys.compactMap { smc?.value($0) }.filter { $0 > 5 && $0 < 130 }
    }

    private func power(_ key: String) -> Double? {
        smc?.value(key).flatMap { $0 >= 0 && $0 < 1000 ? $0 : nil }
    }

    static func average(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    private static func batteryPower() -> Double? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        func number(_ key: String) -> Int64? {
            (IORegistryEntryCreateCFProperty(service, key as CFString, nil, 0)?.takeRetainedValue() as? NSNumber)?.int64Value
        }
        guard let millivolts = number("Voltage"), let milliamps = number("InstantAmperage") else { return nil }
        return Double(millivolts) * Double(milliamps) / 1_000_000
    }
}

/// Le contrôleur système d'Apple (SMC). Seul le réglage des ventilateurs y écrit.
final class SMC {
    private struct KeyData {
        struct Version { var major: UInt8 = 0, minor: UInt8 = 0, build: UInt8 = 0, reserved: UInt8 = 0; var release: UInt16 = 0 }
        struct Limits { var version: UInt16 = 0, length: UInt16 = 0; var cpu: UInt32 = 0, gpu: UInt32 = 0, memory: UInt32 = 0 }
        struct Info { var size: UInt32 = 0, type: UInt32 = 0; var attributes: UInt8 = 0; var pad0: UInt8 = 0, pad1: UInt8 = 0, pad2: UInt8 = 0 }
        var key: UInt32 = 0
        var version = Version()
        var limits = Limits()
        var info = Info()
        var result: UInt8 = 0, status: UInt8 = 0, command: UInt8 = 0
        var index: UInt32 = 0
        var bytes: (UInt64, UInt64, UInt64, UInt64) = (0, 0, 0, 0)
    }

    private var connection: io_connect_t = 0
    private var infos: [UInt32: KeyData.Info] = [:]

    init?() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS else { return nil }
    }

    deinit { IOServiceClose(connection) }

    private func call(_ input: inout KeyData) -> KeyData? {
        var output = KeyData()
        var size = MemoryLayout<KeyData>.stride
        guard IOConnectCallStructMethod(connection, 2, &input, size, &output, &size) == KERN_SUCCESS,
              output.result == 0 else { return nil }
        return output
    }

    private static func code(_ key: String) -> UInt32 { key.utf8.reduce(0) { $0 << 8 | UInt32($1) } }

    private static func name(_ code: UInt32) -> String {
        String(bytes: [24, 16, 8, 0].map { UInt8((code >> $0) & 255) }, encoding: .ascii) ?? ""
    }

    func value(_ key: String) -> Double? {
        let code = Self.code(key)
        if infos[code] == nil {
            var request = KeyData()
            request.key = code
            request.command = 9
            infos[code] = call(&request)?.info
        }
        guard let info = infos[code] else { return nil }
        var request = KeyData()
        request.key = code
        request.info.size = info.size
        request.command = 5
        guard var answer = call(&request) else { return nil }
        let bytes = withUnsafeBytes(of: &answer.bytes) { Array($0.prefix(Int(min(info.size, 32)))) }
        let type = Self.name(info.type)
        if type == "flt ", bytes.count == 4 {
            return Double(bytes.withUnsafeBytes { $0.loadUnaligned(as: Float32.self) })
        }
        if type.hasPrefix("ui") { return Double(bytes.reduce(0) { $0 << 8 | Int($1) }) }
        return nil
    }

    /// Écrit un nombre dans une clé existante. Sans droits administrateur, macOS refuse.
    func write(_ key: String, _ value: Double) -> Bool {
        guard self.value(key) != nil, let info = infos[Self.code(key)] else { return false }
        var request = KeyData()
        request.key = Self.code(key)
        request.info.size = info.size
        request.command = 6
        let type = Self.name(info.type)
        withUnsafeMutableBytes(of: &request.bytes) { buffer in
            if type == "flt " {
                buffer.storeBytes(of: Float32(value), as: Float32.self)
            } else {
                for i in 0..<Int(info.size) { buffer[i] = UInt8((Int(value) >> (8 * (Int(info.size) - 1 - i))) & 255) }
            }
        }
        return call(&request) != nil
    }

    /// Toutes les clés disponibles (quelques milliers) : à n'appeler qu'une fois.
    func keys() -> [String] {
        (0..<Int(value("#KEY") ?? 0)).compactMap { index in
            var request = KeyData()
            request.command = 8
            request.index = UInt32(index)
            return call(&request).map { Self.name($0.key) }
        }
    }
}

/// Énergie consommée par le GPU, d'après le compteur « Energy Model » (bibliothèque privée IOReport).
/// macOS n'y remplit pas la part du processeur sans droits administrateur.
private final class GPUEnergy {
    private typealias CopyChannels = @convention(c) (CFString?, CFString?, UInt64, UInt64, UInt64) -> Unmanaged<CFMutableDictionary>?
    private typealias Subscribe = @convention(c) (UnsafeRawPointer?, CFMutableDictionary,
        UnsafeMutablePointer<Unmanaged<CFMutableDictionary>?>, UInt64, CFTypeRef?) -> Unmanaged<AnyObject>?
    private typealias Samples = @convention(c) (AnyObject, CFMutableDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
    private typealias Text = @convention(c) (CFDictionary) -> Unmanaged<CFString>?
    private typealias Integer = @convention(c) (CFDictionary, Int32) -> Int64

    private let subscription: AnyObject
    private let channels: CFMutableDictionary
    private let take: Samples
    private let name: Text
    private let unit: Text
    private let integer: Integer
    private var previous: Int64?

    init?() {
        guard let library = dlopen("/usr/lib/libIOReport.dylib", RTLD_NOW) else { return nil }
        func symbol<T>(_ name: String, _: T.Type) -> T? { dlsym(library, name).map { unsafeBitCast($0, to: T.self) } }
        guard let copy = symbol("IOReportCopyChannelsInGroup", CopyChannels.self),
              let subscribe = symbol("IOReportCreateSubscription", Subscribe.self),
              let take = symbol("IOReportCreateSamples", Samples.self),
              let name = symbol("IOReportChannelGetChannelName", Text.self),
              let unit = symbol("IOReportChannelGetUnitLabel", Text.self),
              let integer = symbol("IOReportSimpleGetIntegerValue", Integer.self),
              let wanted = copy("Energy Model" as CFString, nil, 0, 0, 0)?.takeRetainedValue() else { return nil }
        var subscribed: Unmanaged<CFMutableDictionary>?
        guard let subscription = subscribe(nil, wanted, &subscribed, 0, nil)?.takeRetainedValue(),
              let channels = subscribed?.takeUnretainedValue() else { return nil }
        (self.subscription, self.channels, self.take) = (subscription, channels, take)
        (self.name, self.unit, self.integer) = (name, unit, integer)
    }

    func watts(elapsed: TimeInterval?) -> Double? {
        guard let sample = take(subscription, channels, nil)?.takeRetainedValue() as NSDictionary?,
              let list = sample["IOReportChannels"] as? [NSDictionary] else { return nil }
        for item in list {
            let channel = item as CFDictionary
            guard name(channel)?.takeUnretainedValue() as String? == "GPU Energy" else { continue }
            let scale: Double
            switch (unit(channel)?.takeUnretainedValue() as String?)?.trimmingCharacters(in: .whitespaces) {
            case "nJ": scale = 1e-9
            case "uJ": scale = 1e-6
            case "mJ": scale = 1e-3
            default: return nil
            }
            let now = integer(channel, 0)
            defer { previous = now }
            guard let previous, let elapsed, now >= previous else { return nil }
            return Double(now - previous) * scale / elapsed
        }
        return nil
    }
}
