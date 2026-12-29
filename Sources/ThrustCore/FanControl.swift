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

/// L'assistant installé sur le Mac : ses emplacements, partagés avec l'app.
public enum FanHelper {
    /// À augmenter quand son comportement change : l'app propose alors de le réinstaller.
    public static let version = "2"
    public static let label = "fr.thrust.fan"
    public static let binary = "/Library/PrivilegedHelperTools/fr.thrust.fan"
    public static let plist = "/Library/LaunchDaemons/fr.thrust.fan.plist"
    public static let socket = "/var/run/fr.thrust.fan.sock"

    /// Description pour launchd : démarrage à la demande, canal réservé à un seul utilisateur.
    public static func configuration(user: uid_t) -> [String: Any] {
        [
            "Label": label,
            "ProgramArguments": [binary, "--serve", String(user), version],
            "Sockets": ["Listener": ["SockPathName": socket, "SockPathMode": 0o600, "SockPathOwner": Int(user)]],
            // Relancé seulement après un plantage, pour rendre les ventilateurs à macOS.
            "KeepAlive": ["SuccessfulExit": false],
        ]
    }

    /// Vrai si l'assistant présent sur le Mac est celui qu'attend cette version, pour cet utilisateur.
    public static func isCurrent(_ configuration: [String: Any]?, user: uid_t) -> Bool {
        configuration?["ProgramArguments"] as? [String] == [binary, "--serve", String(user), version]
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

    public func setManual(_ rpm: Double, timeout: TimeInterval = 40) -> Bool {
        for fan in 0..<count {
            let mode = modeKey(fan)
            if smc.value(mode) != 1, !smc.write(mode, 1) {
                // Puces M3 et M4 : macOS garde la main tant que « Ftst » n'est pas levé,
                // puis met de 5 à plus de 12 secondes à la céder.
                guard smc.write("Ftst", 1) else { return false }
                let limit = Date().addingTimeInterval(timeout)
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
        guard smc.value("Ftst") != nil else { return }
        _ = smc.write("Ftst", 0)
        // La libération met un instant à prendre effet : on vérifie, et on insiste au besoin.
        for _ in 0..<15 where smc.value("Ftst") != 0 {
            Thread.sleep(forTimeInterval: 0.2)
            _ = smc.write("Ftst", 0)
        }
    }
}
