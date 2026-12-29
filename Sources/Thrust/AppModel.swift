import AppKit
import ServiceManagement
import ThrustCore

/// État partagé par la barre des menus, le panneau de bureau et la fenêtre.
final class AppModel: ObservableObject {
    @Published private(set) var snapshot: SystemSnapshot?
    @Published private(set) var apps: [AppGroup] = []
    @Published private(set) var report: StorageReport?
    @Published private(set) var scanning: String?
    @Published private(set) var recentAlerts: [Alert] = []
    @Published private(set) var rules: [AlertKind: AlertRule] = [:]
    @Published var showPanel: Bool { didSet { defaults.set(showPanel, forKey: "showPanel"); onPanelChange?() } }
    @Published var compactPanel: Bool { didSet { defaults.set(compactPanel, forKey: "compactPanel"); onPanelChange?() } }
    @Published var theme: String { didSet { defaults.set(theme, forKey: "theme"); applyTheme() } }

    private(set) var recent: [(cpu: Double, memory: Double, net: Double, gpu: Double, heat: Double?, power: Double?)] = []
    private(set) var history = History()

    lazy var fan = FanService(folder: folder) { [weak self] in
        self?.objectWillChange.send()
        self?.onTick?()
    }

    var onTick: (() -> Void)?
    var onPanelChange: (() -> Void)?
    var onAlert: ((Alert) -> Void)?
    /// Cadence voulue : rapide quand on regarde, lente au repos.
    var cadence: () -> Cadence = { .idle }

    enum Cadence {
        case watching, glancing, idle
        var interval: TimeInterval { switch self { case .watching: 2; case .glancing: 4; case .idle: 6 } }
        var othersInterval: TimeInterval { switch self { case .watching: 5; case .glancing: 30; case .idle: 60 } }
    }

    private let defaults = UserDefaults.standard
    private let queue = DispatchQueue(label: "thrust.sampling", qos: .utility)
    private let system = SystemSampler()
    private let processes = ProcessSampler()
    private var engine = AlertEngine()
    private var timer: DispatchSourceTimer?
    private var cancelScan = CancelFlag()

    private final class CancelFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isSet: Bool { lock.withLock { value } }
        func set() { lock.withLock { value = true } }
    }

    private let folder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent("Thrust", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    init() {
        showPanel = defaults.object(forKey: "showPanel") as? Bool ?? true
        compactPanel = defaults.bool(forKey: "compactPanel")
        theme = defaults.string(forKey: "theme") ?? "auto"
        rules = load("rules") ?? [:]
        report = load("storage")
        history = load("history") ?? History()
        recentAlerts = load("alerts") ?? []
    }

    func start() {
        applyTheme()
        _ = queue.sync { system.sample() }
        schedule(after: 0.5)
    }

    private func schedule(after delay: TimeInterval) {
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + delay, leeway: .milliseconds(200))
        timer.setEventHandler { [weak self] in self?.tick() }
        self.timer = timer
        timer.resume()
    }

    /// Relance tout de suite la mesure, par exemple quand la fenêtre s'ouvre.
    func refreshNow() {
        guard timer != nil else { return }
        timer?.cancel()
        schedule(after: 0.05)
    }

    private func tick() {
        timer?.cancel()
        let cadence = cadence()
        queue.async { [weak self] in
            guard let self else { return }
            let snapshot = system.sample()
            let apps = processes.sample(othersInterval: cadence.othersInterval)
            DispatchQueue.main.async {
                self.receive(snapshot, apps)
                self.timer?.cancel()
                self.schedule(after: cadence.interval)
            }
        }
    }

    private func receive(_ snapshot: SystemSnapshot, _ apps: [AppGroup]) {
        self.snapshot = snapshot
        self.apps = apps
        let memory = Double(snapshot.memory.used) / Double(max(snapshot.memory.total, 1)) * 100
        recent.append((snapshot.cpu.total, memory, snapshot.network.inPerSecond, snapshot.gpu.usage,
                       snapshot.sensors?.cpu, snapshot.sensors?.systemPower))
        if recent.count > 60 { recent.removeFirst(recent.count - 60) }

        let count = history.points.count
        history.add(HistoryPoint(date: Date(), cpu: snapshot.cpu.total, memory: memory,
                                 battery: snapshot.battery.map { Double($0.percent) }))
        if history.points.count != count { save(history, "history") }

        let alerts = engine.evaluate(snapshot, apps: apps, rules: rules)
        if !alerts.isEmpty {
            recentAlerts = Array((alerts + recentAlerts).prefix(20))
            save(recentAlerts, "alerts")
            alerts.forEach { onAlert?($0) }
        }
        onTick?()
    }

    // MARK: Réglages

    func rule(_ kind: AlertKind) -> AlertRule { rules[kind] ?? kind.defaultRule }

    func setRule(_ kind: AlertKind, _ rule: AlertRule) {
        let threshold = min(max(rule.threshold, kind.range.lowerBound), kind.range.upperBound)
        rules[kind] = AlertRule(enabled: rule.enabled, threshold: threshold)
        save(rules, "rules")
        onTick?()
    }

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do { newValue ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() }
            catch { NSLog("Thrust : démarrage automatique indisponible (%@)", error.localizedDescription) }
            objectWillChange.send()
        }
    }

    private func applyTheme() {
        NSApp?.appearance = theme == "light" ? NSAppearance(named: .aqua)
            : theme == "dark" ? NSAppearance(named: .darkAqua) : nil
    }

    // MARK: Stockage

    func scanStorage() {
        guard scanning == nil, let used = snapshot?.disk.used else { return }
        scanning = "Préparation…"
        let flag = CancelFlag()
        cancelScan = flag
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let report = StorageScanner().scan(used: used, isCancelled: { flag.isSet }) { path in
                DispatchQueue.main.async {
                    guard !flag.isSet else { return }
                    self?.scanning = path
                    self?.onTick?()
                }
            }
            DispatchQueue.main.async {
                guard let self, !flag.isSet else { return }
                self.scanning = nil
                if let report {
                    self.report = report
                    self.save(report, "storage")
                }
                self.onTick?()
            }
        }
    }

    func stopScan() {
        cancelScan.set()
        scanning = nil
        onTick?()
    }

    // MARK: Fichiers locaux

    private func load<T: Decodable>(_ name: String) -> T? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("\(name).json")) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private func save<T: Encodable>(_ value: T, _ name: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: folder.appendingPathComponent("\(name).json"), options: .atomic)
    }
}
