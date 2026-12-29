import Darwin
import Foundation
import ThrustCore

/// Côté app du réglage des ventilateurs : lance l'assistant à la demande et lui parle.
final class FanService {
    enum State: Equatable {
        case auto
        case starting(Double)
        case manual(Double)
    }

    private(set) var state = State.auto { didSet { if state != oldValue { keepAwake(); onChange() } } }
    private(set) var message = ""

    private let path: String
    private let onChange: () -> Void
    private var listener: Int32 = -1
    private var channel: Int32 = -1
    private var accepting: DispatchSourceRead?
    private var reading: DispatchSourceRead?
    private var heartbeat: Timer?
    private var activity: NSObjectProtocol?
    private var pending = ""

    init(folder: URL, onChange: @escaping () -> Void) {
        path = folder.appendingPathComponent("fan.sock").path
        self.onChange = onChange
        signal(SIGPIPE, SIG_IGN)
    }

    var summary: [String: Any] {
        switch state {
        case .auto: ["state": "auto", "target": 0, "message": message]
        case .starting(let rpm): ["state": "starting", "target": rpm, "message": message]
        case .manual(let rpm): ["state": "manual", "target": rpm, "message": message]
        }
    }

    func setManual(_ rpm: Double) {
        message = ""
        if channel >= 0 {
            if case .starting = state { state = .starting(rpm) }
            send(.manual(rpm))
        } else if case .starting = state {
            state = .starting(rpm)
        } else {
            state = .starting(rpm)
            launchHelper()
        }
    }

    func setAuto() {
        message = ""
        if channel >= 0 { send(.auto) }
        state = .auto
        onChange()
    }

    /// Fermer le canal suffit : l'assistant remet les ventilateurs en automatique et s'arrête.
    func shutdown() {
        send(.auto)
        disconnect()
        stopListening()
        state = .auto
    }

    private func fail(_ text: String) {
        message = text
        state = .auto
        onChange()
    }

    private func launchHelper() {
        guard let helper = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("thrust-fan"),
              FileManager.default.isExecutableFile(atPath: helper.path), listen() else {
            fail("Réglage indisponible : assistant introuvable.")
            return
        }
        // Les chemins sont passés en arguments puis protégés par AppleScript : rien n'est interprété.
        let script = """
        on run argv
        do shell script (quoted form of item 1 of argv) & " " & (quoted form of item 2 of argv) & " " & \
        (quoted form of item 3 of argv) & " >/dev/null 2>&1 &" with prompt "Thrust veut régler le ventilateur." \
        with administrator privileges
        end run
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script, helper.path, path, String(getuid())]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { [weak self] process in
            guard process.terminationStatus != 0 else { return }
            DispatchQueue.main.async {
                self?.stopListening()
                self?.fail("Autorisation refusée : le ventilateur reste en automatique.")
            }
        }
        do { try process.run() } catch { fail("Réglage indisponible sur ce Mac.") }
    }

    private func listen() -> Bool {
        stopListening()
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return false }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        unlink(path)
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard bound == 0, chmod(path, 0o600) == 0, Darwin.listen(descriptor, 1) == 0 else {
            close(descriptor)
            return false
        }
        listener = descriptor
        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: .main)
        source.setEventHandler { [weak self] in self?.connectHelper() }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        accepting = source
        return true
    }

    private func connectHelper() {
        let descriptor = accept(listener, nil, nil)
        guard descriptor >= 0 else { return }
        var user = uid_t.max, group = gid_t.max
        // Seul l'assistant, lancé en administrateur, est écouté.
        guard getpeereid(descriptor, &user, &group) == 0, user == 0 else { close(descriptor); return }
        stopListening()
        channel = descriptor
        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: .main)
        source.setEventHandler { [weak self] in self?.receive() }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        reading = source
        heartbeat = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in self?.send(.ping) }
        if case .starting(let rpm) = state { send(.manual(rpm)) }
    }

    private func receive() {
        var buffer = [UInt8](repeating: 0, count: 256)
        let size = read(channel, &buffer, buffer.count)
        guard size > 0 else {
            disconnect()
            if state != .auto { fail("L’assistant s’est arrêté : le ventilateur est revenu en automatique.") }
            return
        }
        pending += String(decoding: buffer[0..<size], as: UTF8.self)
        while let end = pending.firstIndex(of: "\n") {
            let words = pending[..<end].split(separator: " ")
            pending.removeSubrange(...end)
            switch words.first {
            case "manual":
                // Une réponse tardive ne doit pas annuler un retour en automatique.
                if state != .auto, words.count == 2, let rpm = Double(words[1]) { state = .manual(rpm) }
            case "hot": fail("Repassé en automatique : le processeur dépasse 95 °C.")
            case "failed": fail("macOS a refusé le réglage : le ventilateur reste en automatique.")
            default: break
            }
        }
    }

    private func send(_ command: FanCommand) {
        guard channel >= 0 else { return }
        _ = command.line.withCString { write(channel, $0, strlen($0)) }
    }

    private func disconnect() {
        heartbeat?.invalidate()
        heartbeat = nil
        reading?.cancel()
        reading = nil
        channel = -1
        pending = ""
    }

    private func stopListening() {
        guard listener >= 0 else { return }
        accepting?.cancel()
        accepting = nil
        listener = -1
        unlink(path)
    }

    /// Sans cela, macOS peut endormir l'app et l'assistant la croirait partie.
    private func keepAwake() {
        if state == .auto {
            activity.map(ProcessInfo.processInfo.endActivity)
            activity = nil
        } else if activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep, reason: "Réglage manuel du ventilateur")
        }
    }
}
