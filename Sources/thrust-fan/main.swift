import Darwin
import Foundation
import ThrustCore

// Assistant lancé avec les droits administrateur, le temps d'un réglage manuel des ventilateurs.
// Il n'obéit qu'à l'app de l'utilisateur, par un canal local, et rend la main à macOS dès que
// l'app se ferme, plante ou ne donne plus de nouvelles, ou que le processeur chauffe trop.
//
//   thrust-fan <chemin du canal> <identifiant de l'utilisateur>

private var interrupted: sig_atomic_t = 0

let arguments = CommandLine.arguments
guard arguments.count == 3, let user = uid_t(arguments[2]), geteuid() == 0 else { exit(64) }
guard let fans = FanController() else { exit(69) }

signal(SIGPIPE, SIG_IGN)
signal(SIGHUP, SIG_IGN)
for number in [SIGTERM, SIGINT, SIGQUIT] { signal(number) { _ in interrupted = 1 } }

let channel = socket(AF_UNIX, SOCK_STREAM, 0)
var address = sockaddr_un()
address.sun_family = sa_family_t(AF_UNIX)
let path = Array(arguments[1].utf8)
guard path.count < MemoryLayout.size(ofValue: address.sun_path) else { exit(64) }
withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path) }
let connected = withUnsafePointer(to: &address) {
    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(channel, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
}
var peer = uid_t.max, group = gid_t.max
guard connected == 0, getpeereid(channel, &peer, &group) == 0, peer == user else { exit(77) }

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
