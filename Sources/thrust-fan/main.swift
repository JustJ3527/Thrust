import Darwin
import Foundation
import ThrustCore

// Assistant du réglage des ventilateurs, installé une fois avec le mot de passe administrateur.
// launchd le démarre quand l'app ouvre son canal. Il rend la main à macOS dès que l'app se ferme,
// plante ou ne donne plus de nouvelles, ou que le processeur chauffe trop, puis s'arrête.
//
//   thrust-fan --install <utilisateur>   copie l'assistant sur le Mac
//   thrust-fan --uninstall <utilisateur> le retire
//   thrust-fan --serve <utilisateur>     utilisé par launchd

private var interrupted: sig_atomic_t = 0

let arguments = CommandLine.arguments
guard arguments.count >= 3, let user = uid_t(arguments[2]), geteuid() == 0 else { exit(64) }

@discardableResult
func launchctl(_ options: String...) -> Int32 {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
    process.arguments = options
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    do { try process.run() } catch { return -1 }
    process.waitUntilExit()
    return process.terminationStatus
}

func remove() {
    launchctl("bootout", "system/\(FanHelper.label)")
    for path in [FanHelper.plist, FanHelper.binary, FanHelper.socket] { unlink(path) }
}

func install() throws {
    let files = FileManager.default
    let owner: [FileAttributeKey: Any] = [.ownerAccountID: 0, .groupOwnerAccountID: 0]
    remove()
    try files.createDirectory(atPath: "/Library/PrivilegedHelperTools", withIntermediateDirectories: true)
    var size = UInt32(4096)
    var own = [CChar](repeating: 0, count: Int(size))
    guard _NSGetExecutablePath(&own, &size) == 0 else { exit(70) }
    try files.copyItem(atPath: String(cString: own), toPath: FanHelper.binary)
    try files.setAttributes(owner.merging([.posixPermissions: 0o755]) { $1 }, ofItemAtPath: FanHelper.binary)
    let data = try PropertyListSerialization.data(
        fromPropertyList: FanHelper.configuration(user: user), format: .xml, options: 0)
    try data.write(to: URL(fileURLWithPath: FanHelper.plist), options: .atomic)
    try files.setAttributes(owner.merging([.posixPermissions: 0o644]) { $1 }, ofItemAtPath: FanHelper.plist)
    launchctl("enable", "system/\(FanHelper.label)")
    // Juste après un retrait, launchd peut refuser un court instant.
    for _ in 0..<20 {
        if launchctl("bootstrap", "system", FanHelper.plist) == 0 { return }
        usleep(250_000)
    }
    exit(71)
}

switch arguments[1] {
case "--install":
    do { try install() } catch { exit(73) }
    exit(0)
case "--uninstall":
    remove()
    exit(0)
case "--serve": break
default: exit(64)
}

// Sorties normales en 0 : launchd ne relance alors pas l'assistant.
guard let fans = FanController() else { exit(0) }
// Après un plantage, les ventilateurs peuvent être restés en manuel.
fans.restoreAuto()

signal(SIGPIPE, SIG_IGN)
for number in [SIGTERM, SIGINT, SIGQUIT] { signal(number) { _ in interrupted = 1 } }

// launchd remplace ce pointeur par la liste des canaux qu'il a préparés.
var sockets = UnsafeMutablePointer<Int32>(bitPattern: MemoryLayout<Int32>.stride)!
var count = 0
guard launch_activate_socket("Listener", &sockets, &count) == 0, count > 0 else { exit(0) }
let listener = sockets[0]
free(sockets)

/// Sert l'app tant qu'elle est là.
func serve(_ channel: Int32) {
    func tell(_ message: String) {
        _ = (message + "\n").withCString { write(channel, $0, strlen($0)) }
    }

    var target: Double?
    var pending = ""
    var lastNews = Date()
    tell("ready")

    loop: while interrupted == 0 {
        var descriptor = pollfd(fd: channel, events: Int16(POLLIN), revents: 0)
        if poll(&descriptor, 1, 1000) > 0 {
            var buffer = [UInt8](repeating: 0, count: 256)
            let size = read(channel, &buffer, buffer.count)
            guard size > 0 else { break }  // l'app s'est fermée
            pending += String(decoding: buffer[0..<size], as: UTF8.self)
            guard pending.count < 1024 else { break }
            while let end = pending.firstIndex(of: "\n") {
                let line = String(pending[..<end])
                pending.removeSubrange(...end)
                guard let command = FanCommand(line: line) else { continue }
                lastNews = Date()
                switch command {
                case .ping: break
                case .auto:
                    target = nil
                    fans.restoreAuto()
                    tell("auto")
                case .manual(let rpm):
                    if (fans.cpuTemperature ?? 0) >= FanController.safetyTemperature {
                        tell("hot")
                    } else if fans.setManual(rpm) {
                        target = rpm
                        tell("manual \(Int(rpm))")
                    } else {
                        target = nil
                        fans.restoreAuto()
                        tell("failed")
                    }
                    lastNews = Date()  // le déblocage a pu prendre longtemps
                }
            }
        }
        if Date().timeIntervalSince(lastNews) > 20 { break }
        if let rpm = target {
            if (fans.cpuTemperature ?? 0) >= FanController.safetyTemperature {
                target = nil
                fans.restoreAuto()
                tell("hot")
            } else if !fans.isManual, !fans.setManual(rpm) {  // après une veille, macOS reprend la main
                break loop
            }
        }
    }
    fans.restoreAuto()
}

while interrupted == 0 {
    var waiting = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
    // Personne depuis 30 secondes : on s'arrête, launchd relancera au besoin.
    guard poll(&waiting, 1, 30_000) > 0 else { break }
    let channel = accept(listener, nil, nil)
    guard channel >= 0 else { break }
    var peer = uid_t.max, group = gid_t.max
    if getpeereid(channel, &peer, &group) == 0, peer == user { serve(channel) }
    close(channel)
}
fans.restoreAuto()
