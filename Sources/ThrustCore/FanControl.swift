import Foundation

/// Ordres envoyés par l'app à son assistant, une ligne chacun.
public enum FanCommand: Equatable {
    case manual(Double), auto, ping

    public init?(line: String) {
        let words = line.split(separator: " ")
        switch (words.first, words.count) {
        case ("ping", 1): self = .ping
        case ("auto", 1): self = .auto
        case ("set", 2):
            guard let rpm = Double(words[1]), rpm.isFinite else { return nil }
            self = .manual(rpm)
        default: return nil
        }
    }

    public var line: String {
        switch self {
        case .ping: "ping\n"
        case .auto: "auto\n"
        case .manual(let rpm): "set \(Int(rpm))\n"
        }
    }
}

/// Règle les ventilateurs. Les écritures n'aboutissent qu'avec les droits administrateur.
public final class FanController {
    /// Au-delà, Thrust rend toujours la main à macOS.
    public static let safetyTemperature = 95.0

    private let smc: SMC
    private let sensors: SensorReader
    private let count: Int

    public init?() {
        guard let smc = SMC() else { return nil }
        self.smc = smc
        count = min(Int(smc.value("FNum") ?? 0), 4)
        guard count > 0 else { return nil }
        sensors = SensorReader(chip: SystemSampler.sysctlString("machdep.cpu.brand_string") ?? "")
    }

    public var cpuTemperature: Double? { sensors.cpuTemperature() }

    /// Jamais sous la vitesse minimale ni au-dessus de la maximale du ventilateur.
    public static func clamp(_ rpm: Double, min low: Double, max high: Double) -> Double? {
        guard low > 0, high > low, rpm.isFinite else { return nil }
        return Swift.min(Swift.max(rpm, low), high)
    }

    private func modeKey(_ fan: Int) -> String {
        smc.value("F\(fan)Md") != nil ? "F\(fan)Md" : "F\(fan)md"
    }

    /// Vrai tant que tous les ventilateurs obéissent à Thrust.
    public var isManual: Bool { (0..<count).allSatisfy { smc.value(modeKey($0)) == 1 } }

    public func setManual(_ rpm: Double) -> Bool {
        for fan in 0..<count {
            let mode = modeKey(fan)
            if smc.value(mode) != 1, !smc.write(mode, 1) {
                // Puces M3 et M4 : macOS garde la main tant que « Ftst » n'est pas levé,
                // puis met quelques secondes à la céder.
                guard smc.write("Ftst", 1) else { return false }
                let limit = Date().addingTimeInterval(10)
                while !smc.write(mode, 1) {
                    if Date() > limit { return false }
                    Thread.sleep(forTimeInterval: 0.2)
                }
            }
            guard let low = smc.value("F\(fan)Mn"), let high = smc.value("F\(fan)Mx"),
                  let target = Self.clamp(rpm, min: low, max: high),
                  smc.write("F\(fan)Tg", target) else { return false }
        }
        return true
    }

    public func restoreAuto() {
        for fan in 0..<count { _ = smc.write(modeKey(fan), 0) }
        // Toujours relâcher « Ftst » : sinon macOS reste bridé dans sa gestion thermique.
        if smc.value("Ftst") != nil { _ = smc.write("Ftst", 0) }
    }
}
