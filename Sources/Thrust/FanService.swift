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

    private let onChange: () -> Void
    private var channel: Int32 = -1
    private var reading: DispatchSourceRead?
    private var heartbeat: Timer?
    private var activity: NSObjectProtocol?
    private var installing = false
    private var pending = ""

    init(onChange: @escaping () -> Void) {
        self.onChange = onChange
        signal(SIGPIPE, SIG_IGN)
    }

    var isInstalled: Bool { FileManager.default.fileExists(atPath: FanHelper.plist) }

    private var isCurrent: Bool {
        FanHelper.isCurrent(NSDictionary(contentsOfFile: FanHelper.plist) as? [String: Any], user: getuid())
    }

    var summary: [String: Any] {
        var result: [String: Any] = ["state": "auto", "target": 0, "message": message, "installed": isInstalled]
        switch state {
        case .auto: break
        case .starting(let rpm): result["state"] = "starting"; result["target"] = rpm
        case .manual(let rpm): result["state"] = "manual"; result["target"] = rpm
        }
        return result
    }

    func setManual(_ rpm: Double) {
        message = ""
        if channel >= 0 {
            if case .starting = state { state = .starting(rpm) }
            send(.manual(rpm))
            return
        }
        state = .starting(rpm)
        guard !installing else { return }
        // Déjà installé : aucun mot de passe.
        if isCurrent, connectHelper() { return }
        install()
    }

    func setAuto() {
        message = ""
        if channel >= 0 { send(.auto) }
        state = .auto
        onChange()
    }

    /// Fermer le canal suffit : l'assistant remet les ventilateurs en automatique.
    func shutdown() {
        send(.auto)
        disconnect()
        state = .auto
    }

    /// Retire l'assistant du Mac (demande le mot de passe).
    func uninstall() {
        shutdown()
        runAsAdministrator(FanHelper.binary, "--uninstall",
                           prompt: "Thrust veut retirer son assistant de ventilateur.") { [weak self] _ in
            self?.onChange()
        }
    }

    private func fail(_ text: String) {
        message = text
        state = .auto
        onChange()
    }

    private func install() {
        guard let helper = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("thrust-fan"),
              FileManager.default.isExecutableFile(atPath: helper.path) else {
            fail("Réglage indisponible : assistant introuvable.")
            return
        }
        installing = true
        runAsAdministrator(helper.path, "--install",
                           prompt: "Thrust installe son assistant de ventilateur. Ce mot de passe n’est demandé qu’une fois.") { [weak self] succeeded in
            guard let self else { return }
            installing = false
            guard succeeded else { return fail("Autorisation refusée : le ventilateur reste en automatique.") }
            // « Auto » a pu être choisi pendant la saisie du mot de passe.
            guard state != .auto else { return onChange() }
            connectAfterInstall(attempts: 40)
        }
    }

    /// Juste après l'installation, launchd met un moment à créer le canal.
    private func connectAfterInstall(attempts: Int) {
        guard state != .auto, channel < 0 else { return onChange() }
        if connectHelper() { return }
        guard attempts > 0 else { return fail("L’assistant ne répond pas : le ventilateur reste en automatique.") }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.connectAfterInstall(attempts: attempts - 1)
        }
    }

    private func runAsAdministrator(_ program: String, _ option: String, prompt: String,
                                    then: @escaping (Bool) -> Void) {
        // Les valeurs sont passées en arguments puis protégées par AppleScript : rien n'est interprété.
        let script = """
        on run argv
        do shell script (quoted form of item 1 of argv) & " " & (quoted form of item 2 of argv) & " " & \
        (quoted form of item 3 of argv) with prompt (item 4 of argv) with administrator privileges
        end run
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script, program, option, String(getuid()), prompt]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { process in
            DispatchQueue.main.async { then(process.terminationStatus == 0) }
        }
        do { try process.run() } catch { then(false) }
    }

    /// Ouvre le canal de l'assistant ; launchd le démarre au besoin.
    private func connectHelper() -> Bool {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(FanHelper.socket.utf8)) }
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        var user = uid_t.max, group = gid_t.max
        guard connected == 0, getpeereid(descriptor, &user, &group) == 0, user == 0 else {
            close(descriptor)
            return false
        }
        channel = descriptor
        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: .main)
        source.setEventHandler { [weak self] in self?.receive() }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        reading = source
        heartbeat = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in self?.send(.ping) }
        if case .starting(let rpm) = state { send(.manual(rpm)) }
        return true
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
