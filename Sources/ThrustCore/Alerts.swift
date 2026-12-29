import Foundation

public struct AlertRule: Codable, Sendable, Equatable {
    public var enabled: Bool
    public var threshold: Double
    public init(enabled: Bool, threshold: Double) {
        self.enabled = enabled
        self.threshold = threshold
    }
}

public enum AlertKind: String, Codable, Sendable, CaseIterable {
    case disk, memory, cpu, app, battery, heat

    public var defaultRule: AlertRule {
        switch self {
        case .disk: AlertRule(enabled: true, threshold: 30)      // Go libres
        case .memory: AlertRule(enabled: true, threshold: 60)    // secondes de forte pression
        case .cpu: AlertRule(enabled: true, threshold: 90)       // % pendant 5 minutes
        case .app: AlertRule(enabled: false, threshold: 6)       // Go
        case .battery: AlertRule(enabled: false, threshold: 20)  // %
        case .heat: AlertRule(enabled: true, threshold: 95)      // °C pendant 1 minute
        }
    }

    public var range: ClosedRange<Double> {
        switch self {
        case .disk: 5...200
        case .memory: 10...600
        case .cpu: 50...100
        case .app: 1...64
        case .battery: 5...50
        case .heat: 70...105
        }
    }
}

public struct Alert: Codable, Sendable, Equatable {
    public var kind: AlertKind
    public var title: String
    public var message: String
    public var date: Date
}

/// Décide quand prévenir. Aucune dépendance au système : testable directement.
public struct AlertEngine {
    public static let cooldown: TimeInterval = 3600
    public static let cpuDuration: TimeInterval = 300
    public static let heatDuration: TimeInterval = 60

    private var since: [AlertKind: Date] = [:]
    private var lastSent: [String: Date] = [:]

    public init() {}

    public mutating func evaluate(_ snapshot: SystemSnapshot, apps: [AppGroup],
                                  rules: [AlertKind: AlertRule], now: Date = Date()) -> [Alert] {
        var alerts: [Alert] = []
        func rule(_ kind: AlertKind) -> AlertRule? {
            let rule = rules[kind] ?? kind.defaultRule
            return rule.enabled ? rule : nil
        }
        func send(_ kind: AlertKind, _ key: String, _ title: String, _ message: String) {
            if let last = lastSent[key], now.timeIntervalSince(last) < Self.cooldown { return }
            lastSent[key] = now
            alerts.append(Alert(kind: kind, title: title, message: message, date: now))
        }
        func lasted(_ kind: AlertKind, _ condition: Bool, _ duration: TimeInterval) -> Bool {
            guard condition else { since[kind] = nil; return false }
            let start = since[kind] ?? now
            since[kind] = start
            return now.timeIntervalSince(start) >= duration
        }

        let freeGB = Double(snapshot.disk.free) / 1e9
        if let r = rule(.disk), snapshot.disk.total > 0, freeGB < r.threshold {
            send(.disk, "disk", "Disque presque plein", "Il reste \(Int(freeGB)) Go sur \(snapshot.disk.name).")
        }
        let memoryRule = rule(.memory)
        if lasted(.memory, memoryRule != nil && snapshot.memory.pressure != .normal, memoryRule?.threshold ?? 0) {
            send(.memory, "memory", "Mémoire saturée", "La pression mémoire reste élevée.")
        }
        let cpuRule = rule(.cpu)
        if lasted(.cpu, cpuRule.map { snapshot.cpu.total >= $0.threshold } ?? false, Self.cpuDuration) {
            send(.cpu, "cpu", "Processeur très sollicité",
                 "Plus de \(Int(cpuRule?.threshold ?? 0)) % depuis 5 minutes.")
        }
        let heatRule = rule(.heat)
        let temperature = snapshot.sensors?.cpu
        if lasted(.heat, heatRule.map { (temperature ?? 0) >= $0.threshold } ?? false, Self.heatDuration) {
            send(.heat, "heat", "Le Mac chauffe", "Le processeur est à \(Int(temperature ?? 0)) °C.")
        }
        if let r = rule(.app) {
            for app in apps where Double(app.memory) / 1_073_741_824 > r.threshold && !app.isProtected {
                send(.app, "app:\(app.id)", "App gourmande",
                     "\(app.name) dépasse \(Int(r.threshold)) Go de mémoire.")
            }
        }
        if let r = rule(.battery), let battery = snapshot.battery, !battery.pluggedIn,
           Double(battery.percent) <= r.threshold {
            send(.battery, "battery", "Batterie faible", "Il reste \(battery.percent) %.")
        }
        return alerts
    }
}
