import AppKit
import ThrustCore

enum Actions {
    static func confirmQuit(_ group: AppGroup) {
        let alert = NSAlert()
        alert.messageText = "Quitter \(group.name) ?"
        alert.informativeText = "Cela libérera environ \(Format.bytes(group.memory))."
        alert.addButton(withTitle: "Quitter")
        alert.addButton(withTitle: "Annuler")
        alert.addButton(withTitle: "Forcer à quitter")
        NSApp.activate(ignoringOtherApps: true)
        switch alert.runModal() {
        case .alertFirstButtonReturn: _ = AppControl.quit(group, force: false)
        case .alertThirdButtonReturn: _ = AppControl.quit(group, force: true)
        default: break
        }
    }
}
