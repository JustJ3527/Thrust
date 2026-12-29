import Foundation
import Testing
@testable import ThrustCore

private func snapshot(free: UInt64 = 100_000_000_000, pressure: MemoryPressure = .normal,
                      cpu: Double = 10, battery: BatteryStats? = nil) -> SystemSnapshot {
    SystemSnapshot(
        chip: "Apple M4",
        cpu: CPUStats(performance: [], efficiency: [], user: cpu, system: 0),
        memory: MemoryStats(total: 16, app: 4, wired: 2, compressed: 1, swapUsed: 0, pressure: pressure),
        disk: DiskStats(name: "HD", total: 500_000_000_000, free: free, readPerSecond: 0, writePerSecond: 0),
        gpu: GPUStats(usage: 0, memory: 0, cores: 10),
        network: NetworkStats(inPerSecond: 0, outPerSecond: 0),
        battery: battery)
}

private func entry(_ pid: Int32, _ path: String, uid: UInt32 = 501, memory: UInt64 = 100) -> ProcessEntry {
    ProcessEntry(pid: pid, uid: uid, name: (path as NSString).lastPathComponent, path: path,
                 memory: memory, cpu: 1, startTime: 10)
}

@Test func helpersAreGroupedWithTheirApp() {
    let groups = ProcessSampler.group([
        entry(10, "/Applications/Xcode.app/Contents/MacOS/Xcode", memory: 500),
        entry(11, "/Applications/Xcode.app/Contents/Helpers/Index.app/Contents/MacOS/Index", memory: 300),
        entry(12, "/usr/local/bin/node", memory: 100),
    ], me: 501)
    #expect(groups.map(\.name) == ["Xcode", "node"])
    #expect(groups[0].memory == 800)
    #expect(groups[0].processes.count == 2)
    #expect(!groups[0].isProtected)
}

@Test func systemAndForeignProcessesAreProtected() {
    #expect(ProcessSampler.isProtected(entry(1, "/sbin/launchd", uid: 0), me: 501))
    #expect(ProcessSampler.isProtected(entry(20, "/Applications/A.app/Contents/MacOS/A", uid: 0), me: 501))
    #expect(ProcessSampler.isProtected(entry(21, "/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder"), me: 501))
    #expect(ProcessSampler.isProtected(entry(22, "/usr/libexec/something"), me: 501))
    #expect(!ProcessSampler.isProtected(entry(23, "/System/Applications/Music.app/Contents/MacOS/Music"), me: 501))
}

@Test func psOutputKeepsPathsWithSpaces() {
    let entries = ProcessSampler.parsePS("  88   88 204800  3.5 /System/Library/My Service/Window Server\nbad line\n")
    #expect(entries.count == 1)
    #expect(entries[0].name == "Window Server")
    #expect(entries[0].memory == 204800 * 1024)
}

@Test func diskAlertRespectsCooldown() {
    var engine = AlertEngine()
    let start = Date()
    let low = snapshot(free: 10_000_000_000)
    #expect(engine.evaluate(low, apps: [], rules: [:], now: start).map(\.kind) == [.disk])
    #expect(engine.evaluate(low, apps: [], rules: [:], now: start + 60).isEmpty)
    #expect(engine.evaluate(low, apps: [], rules: [:], now: start + 3601).count == 1)
}

@Test func cpuAlertNeedsFiveContinuousMinutes() {
    var engine = AlertEngine()
    let start = Date()
    let busy = snapshot(cpu: 97)
    #expect(engine.evaluate(busy, apps: [], rules: [:], now: start).isEmpty)
    #expect(engine.evaluate(snapshot(), apps: [], rules: [:], now: start + 200).isEmpty)
    #expect(engine.evaluate(busy, apps: [], rules: [:], now: start + 400).isEmpty)
    #expect(engine.evaluate(busy, apps: [], rules: [:], now: start + 701).map(\.kind) == [.cpu])
}

@Test func disabledRuleStaysSilent() {
    var engine = AlertEngine()
    let rules: [AlertKind: AlertRule] = [.disk: AlertRule(enabled: false, threshold: 30)]
    #expect(engine.evaluate(snapshot(free: 1), apps: [], rules: rules).isEmpty)
}

@Test func categoriesNeverExceedUsedSpace() {
    let report = StorageScanner.report(totals: ["dev": 80, "photos": 40], used: 100, folders: [],
                                       reclaimable: 500, unreadable: [])
    #expect(report.categories.reduce(0) { $0 + $1.bytes } <= 100)
    #expect(report.reclaimable == 100)
}

@Test func historyKeepsOnePointPerMinuteForADay() {
    var history = History()
    let start = Date()
    for offset in [0.0, 10, 61, 90_000] {
        history.add(HistoryPoint(date: start + offset, cpu: 1, memory: 1, battery: nil))
    }
    #expect(history.points.count == 1)
}

@Test func ratesIgnoreCounterResets() {
    #expect(SystemSampler.rate(200, 100, 2) == 50)
    #expect(SystemSampler.rate(10, 100, 2) == 0)
    #expect(SystemSampler.rate(10, nil, 2) == 0)
}

@Test func versionNamedExecutablesTakeTheirFolderName() {
    #expect(ProcessSampler.displayName("/Users/a/.local/share/claude/versions/2.1.358") == "claude")
    #expect(ProcessSampler.displayName("/System/X/com.apple.WebKit.WebContent") == "Pages web (WebKit)")
    #expect(ProcessSampler.displayName("/usr/local/bin/node") == "node")
}

/// Lance un vrai processus et vérifie que l'action le quitte, lui et lui seul.
@Test func quitStopsOnlyTheMatchingProcess() throws {
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/bin/sleep")
    task.arguments = ["30"]
    try task.run()
    defer { if task.isRunning { task.terminate() } }
    Thread.sleep(forTimeInterval: 0.3)

    let found = ProcessSampler().sample().flatMap(\.processes).first { $0.pid == task.processIdentifier }
    var target = try #require(found)
    var group = AppGroup(id: "t", name: "sleep", bundlePath: nil, memory: 0, cpu: 0,
                         processes: [target], startTime: target.startTime, isProtected: true)
    #expect(AppControl.quit(group, force: false).contains("protégé"))
    #expect(task.isRunning)

    // Même numéro mais autre heure de lancement : ce n'est plus le même processus.
    target.startTime -= 100
    group.isProtected = false
    group.processes = [target]
    _ = AppControl.quit(group, force: false)
    Thread.sleep(forTimeInterval: 0.3)
    #expect(task.isRunning)

    group.processes = [try #require(found)]
    _ = AppControl.quit(group, force: false)
    task.waitUntilExit()
    #expect(task.terminationReason == .uncaughtSignal)
}

@Test func scannerSortsAFakeHomeIntoCategories() throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: home) }
    for (folder, size) in [("Developer/app", 300_000), ("Pictures", 200_000), ("Documents", 100_000)] {
        let directory = home.appendingPathComponent(folder)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(count: size).write(to: directory.appendingPathComponent("file"))
    }
    #expect(StorageScanner.size(of: home.path) >= 600_000)
    #expect(StorageScanner.size(of: home.appendingPathComponent("nothing").path) == 0)
}

@Test func sensorsStayPlausible() {
    let sampler = SystemSampler()
    _ = sampler.sample()
    Thread.sleep(forTimeInterval: 1)
    guard let sensors = sampler.sample().sensors else { Issue.record("aucun capteur"); return }
    // Une valeur absente est permise (autre Mac), une valeur absurde non.
    for value in [sensors.cpu, sensors.cpuHottest, sensors.gpu, sensors.ssd, sensors.battery].compactMap({ $0 }) {
        #expect(value > 5 && value < 130)
    }
    for fan in sensors.fans { #expect(fan.rpm >= 0 && fan.rpm < 20_000) }
    if let watts = sensors.systemPower { #expect(watts > 0 && watts < 1000) }
    if let watts = sensors.gpuPower { #expect(watts >= 0 && watts < 500) }
}

@Test func heatAlertNeedsAFullMinute() {
    var engine = AlertEngine()
    let start = Date()
    var hot = snapshot()
    hot.sensors = SensorStats(cpu: 101, fans: [], thermalState: 0)
    #expect(engine.evaluate(hot, apps: [], rules: [:], now: start).isEmpty)
    #expect(engine.evaluate(hot, apps: [], rules: [:], now: start + 61).map(\.kind) == [.heat])
}

@Test func fanSpeedStaysWithinTheFansLimits() {
    #expect(FanController.clamp(0, min: 2317, max: 6550) == 2317)
    #expect(FanController.clamp(99_999, min: 2317, max: 6550) == 6550)
    #expect(FanController.clamp(4000, min: 2317, max: 6550) == 4000)
    #expect(FanController.clamp(.nan, min: 2317, max: 6550) == nil)
    #expect(FanController.clamp(4000, min: 0, max: 0) == nil)
}

@Test func onlyKnownFanCommandsAreAccepted() {
    #expect(FanCommand(line: "set 4000") == .manual(4000))
    #expect(FanCommand(line: FanCommand.manual(3500).line.trimmingCharacters(in: .newlines)) == .manual(3500))
    #expect(FanCommand(line: "auto") == .auto)
    #expect(FanCommand(line: "set nan") == nil)
    #expect(FanCommand(line: "set 1 2") == nil)
    #expect(FanCommand(line: "rm -rf /") == nil)
}

@Test func helperIsReinstalledOnlyWhenItDiffers() {
    let installed = FanHelper.configuration(user: 501)
    #expect(FanHelper.isCurrent(installed, user: 501))
    #expect(!FanHelper.isCurrent(installed, user: 502))
    #expect(!FanHelper.isCurrent(nil, user: 501))
}
