import Darwin
import Foundation

/// Liste les processus et les regroupe par app.
///
/// `libproc` ne renseigne que les processus de l'utilisateur. Pour les autres
/// (macOS, services), on lit la sortie de `ps`, sans droits administrateur.
public final class ProcessSampler {
    private var previousTime: [Int32: (start: UInt64, nanoseconds: Double)] = [:]
    private var previousDate: Date?
    private var others: [ProcessEntry] = []
    private var othersDate: Date?
    private let timebase: Double
    private let me = getuid()

    public init() {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        timebase = Double(info.numer) / Double(info.denom)
    }

    /// `othersInterval` : lancer `ps` coûte plus cher, on le fait moins souvent au repos.
    public func sample(othersInterval: TimeInterval = 5) -> [AppGroup] {
        let now = Date()
        let elapsed = previousDate.map { max(now.timeIntervalSince($0), 0.001) }
        previousDate = now

        var pids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 64)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        var entries: [ProcessEntry] = []
        var seen: [Int32: (start: UInt64, nanoseconds: Double)] = [:]
        var readable = Set<Int32>()

        for pid in pids.prefix(Int(max(count, 0))) where pid > 0 {
            var bsd = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, size) == size else { continue }
            var usage = rusage_info_v4()
            let status = withUnsafeMutablePointer(to: &usage) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
                }
            }
            guard status == 0 else { continue }
            let start = bsd.pbi_start_tvsec
            let used = Double(usage.ri_user_time &+ usage.ri_system_time) * timebase
            var cpu = 0.0
            if let elapsed, let before = previousTime[pid], before.start == start, used >= before.nanoseconds {
                cpu = (used - before.nanoseconds) / (elapsed * 1_000_000_000) * 100
            }
            seen[pid] = (start, used)
            readable.insert(pid)
            let path = Self.path(of: pid)
            entries.append(ProcessEntry(
                pid: pid, uid: bsd.pbi_uid, name: Self.name(of: pid, path: path), path: path,
                memory: usage.ri_phys_footprint, cpu: cpu, startTime: start))
        }
        previousTime = seen

        if othersDate.map({ now.timeIntervalSince($0) >= othersInterval }) ?? true {
            others = Self.readPS()
            othersDate = now
        }
        entries += others.filter { !readable.contains($0.pid) }
        return Self.group(entries, me: me)
    }

    static func path(of pid: Int32) -> String {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        return proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : ""
    }

    /// Nom lisible d'un exécutable : certains s'appellent d'après leur version.
    static func displayName(_ path: String) -> String {
        let file = (path as NSString).lastPathComponent
        if file.hasPrefix("com.apple.WebKit") { return "Pages web (WebKit)" }
        if !file.isEmpty, file.allSatisfy({ $0.isNumber || $0 == "." }) {
            var parent = (path as NSString).deletingLastPathComponent
            while (parent as NSString).lastPathComponent == "versions" {
                parent = (parent as NSString).deletingLastPathComponent
            }
            return (parent as NSString).lastPathComponent
        }
        return file
    }

    static func name(of pid: Int32, path: String) -> String {
        if !path.isEmpty { return displayName(path) }
        var buffer = [CChar](repeating: 0, count: 256)
        proc_name(pid, &buffer, UInt32(buffer.count))
        return String(cString: buffer)
    }

    private static func readPS() -> [ProcessEntry] {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/ps")
        task.arguments = ["-axww", "-o", "pid=,uid=,rss=,%cpu=,comm="]
        task.environment = ["LC_ALL": "C"]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        do { try task.run() } catch { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        return parsePS(String(decoding: data, as: UTF8.self))
    }

    static func parsePS(_ output: String) -> [ProcessEntry] {
        output.split(separator: "\n").compactMap { line in
            let fields = line.split(separator: " ", maxSplits: 4, omittingEmptySubsequences: true)
            guard fields.count == 5, let pid = Int32(fields[0]), let uid = UInt32(fields[1]),
                  let kilobytes = UInt64(fields[2]), let cpu = Double(fields[3]) else { return nil }
            let path = fields[4].trimmingCharacters(in: .whitespaces)
            return ProcessEntry(pid: pid, uid: uid, name: displayName(path), path: path,
                                memory: kilobytes * 1024, cpu: cpu, startTime: 0)
        }
    }

    /// Chemin de l'app la plus englobante : les assistants comptent avec leur app.
    static func bundlePath(of path: String) -> String? {
        guard let range = path.range(of: ".app/") else { return nil }
        return String(path[..<range.lowerBound]) + ".app"
    }

    private static let protectedNames: Set<String> = [
        "launchd", "kernel_task", "WindowServer", "loginwindow", "Dock", "SystemUIServer",
        "Finder", "ControlCenter", "NotificationCenter", "Thrust",
    ]

    static func isProtected(_ entry: ProcessEntry, me: uid_t) -> Bool {
        if entry.pid <= 1 || entry.uid != me || protectedNames.contains(entry.name) { return true }
        if entry.path.isEmpty { return true }
        // Les apps d'Apple livrées dans /System/Applications restent quittables.
        if entry.path.hasPrefix("/System/Applications/") { return false }
        return ["/System/", "/usr/libexec/", "/usr/sbin/", "/sbin/"].contains { entry.path.hasPrefix($0) }
    }

    static func group(_ entries: [ProcessEntry], me: uid_t) -> [AppGroup] {
        var groups: [String: AppGroup] = [:]
        for entry in entries {
            let bundle = bundlePath(of: entry.path)
            let key = bundle ?? "\(entry.uid == me ? "me" : "sys"):\(entry.name)"
            let name = bundle.map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension } ?? entry.name
            var group = groups[key] ?? AppGroup(id: key, name: name, bundlePath: bundle, memory: 0, cpu: 0,
                                                processes: [], startTime: 0, isProtected: false)
            group.memory += entry.memory
            group.cpu += entry.cpu
            group.processes.append(entry)
            if entry.startTime > 0, group.startTime == 0 || entry.startTime < group.startTime {
                group.startTime = entry.startTime
            }
            group.isProtected = group.isProtected || isProtected(entry, me: me)
            groups[key] = group
        }
        return groups.values.map { group in
            var sorted = group
            sorted.processes.sort { $0.memory > $1.memory }
            return sorted
        }.sorted { $0.memory > $1.memory }
    }
}

extension ProcessSampler {
    /// Vrai si le processus listé est toujours celui qui porte ce numéro.
    public static func isSameProcess(_ entry: ProcessEntry) -> Bool {
        guard entry.pid > 1, entry.startTime > 0 else { return false }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(entry.pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return false }
        return info.pbi_start_tvsec == entry.startTime && info.pbi_uid == getuid()
    }
}
