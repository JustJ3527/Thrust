import AppKit

/// Quitte les apps à la demande, avec les garde-fous.
public enum AppControl {
    /// Renvoie le message à afficher.
    public static func quit(_ group: AppGroup, force: Bool) -> String {
        guard !group.isProtected else { return "\(group.name) est protégé : Thrust n’y touche pas." }

        let running = NSWorkspace.shared.runningApplications.filter {
            group.bundlePath != nil && $0.bundleURL?.path == group.bundlePath
        }
        if !running.isEmpty {
            let accepted = running.map { force ? $0.forceTerminate() : $0.terminate() }
            return accepted.contains(true)
                ? "Demande envoyée à \(group.name)."
                : "\(group.name) a refusé de quitter."
        }
        // Processus sans interface : on vérifie que le numéro désigne toujours le même.
        var sent = 0
        for process in group.processes where ProcessSampler.isSameProcess(process) {
            if kill(process.pid, force ? SIGKILL : SIGTERM) == 0 { sent += 1 }
        }
        return sent > 0 ? "Demande envoyée à \(group.name)." : "\(group.name) n’est plus actif."
    }
}
