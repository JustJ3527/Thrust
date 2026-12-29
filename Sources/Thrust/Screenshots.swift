#if DEBUG
import AppKit
import SwiftUI
import ThrustCore
import WebKit

/// Outil de développement : `THRUST_SHOTS=dossier` capture chaque écran puis quitte.
enum Screenshots {
    static func run(model: AppModel, web: WebController, window: NSWindow, folder: String) {
        let out = URL(fileURLWithPath: folder)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        window.setContentSize(NSSize(width: 1280, height: 800))
        // Une fenêtre recouverte suspend l’animation : on la garde au premier plan.
        window.level = .floating
        Task { @MainActor in
            func wait(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)) }
            func shot(_ name: String) async {
                guard let image = try? await web.view.takeSnapshot(configuration: nil) else { return }
                write(image, out.appendingPathComponent("\(name).png"))
            }
            await wait(6)
            for theme in ["light", "dark"] {
                model.theme = theme
                await wait(1)
                for view in ["systeme", "app", "puce", "memoire", "stockage", "energie", "liste", "reglages"] {
                    web.call("window.thrust.show(view)", ["view": view])
                    await wait(3)
                    await shot("\(view)-\(theme)")
                }
                web.call("window.thrust.show(view)", ["view": "systeme"])
                for (name, view) in [("popover", AnyView(PopoverView(model: model, openWindow: {}))),
                                     ("panneau", AnyView(DesktopPanelView(model: model)))] {
                    let renderer = ImageRenderer(content: view.environment(\.colorScheme, theme == "dark" ? .dark : .light))
                    renderer.scale = 2
                    NSApp.appearance?.performAsCurrentDrawingAppearance {
                        if let image = renderer.nsImage { write(image, out.appendingPathComponent("\(name)-\(theme).png")) }
                    }
                }
            }
            // Le dialogue page → app : un réglage modifié depuis la page doit arriver.
            let before = model.rule(.app)
            _ = try? await web.view.evaluateJavaScript(
                "window.webkit.messageHandlers.thrust.postMessage({type:'rule',kind:'app',enabled:true,threshold:12});0")
            await wait(1)
            print("DIALOGUE:", model.rule(.app) == AlertRule(enabled: true, threshold: 12) ? "ok" : "ÉCHEC")
            model.setRule(.app, before)
            let errors = try? await web.view.evaluateJavaScript("JSON.stringify(window.thrust.errors)")
            print("ERREURS PAGE:", errors ?? "page muette")
            model.theme = "auto"
            NSApp.terminate(nil)
        }
    }

    private static func write(_ image: NSImage, _ url: URL) {
        guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
              let data = bitmap.representation(using: .png, properties: [:]) else { return }
        try? data.write(to: url)
    }
}
#endif
