#if DEBUG
import AppKit
import SwiftUI
import ThrustCore
import WebKit

/// Outil de développement : `THRUST_SHOTS=dossier` capture chaque écran puis quitte.
enum Screenshots {
    static func run(model: AppModel, web: WebController, window: NSWindow, folder: String,
                    menu: @escaping () -> NSWindow?) {
        let out = URL(fileURLWithPath: folder)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        window.setContentSize(NSSize(width: 1280, height: 800))
        // Une fenêtre recouverte suspend l’animation : on la garde au premier plan.
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        Task { @MainActor in
            func wait(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)) }
            @MainActor func shot(_ name: String) async {
                if !window.occlusionState.contains(.visible) { print("MASQUÉE:", name) }
                guard let image = try? await web.view.takeSnapshot(configuration: nil) else { return }
                write(image, out.appendingPathComponent("\(name).png"))
            }
            await wait(6)
            // Mesure de consommation : avec le flou, puis sans.
            if ProcessInfo.processInfo.environment["THRUST_PERF"] != nil {
                print("PERF avec"); fflush(stdout)
                await wait(30)
                _ = try? await web.view.evaluateJavaScript(
                    "document.head.insertAdjacentHTML('beforeend','<style>*{backdrop-filter:none!important;-webkit-backdrop-filter:none!important}</style>');0")
                print("PERF sans"); fflush(stdout)
                await wait(30)
                NSApp.terminate(nil)
                return
            }
            for theme in ["light", "dark"] {
                model.theme = theme
                await wait(1)
                for view in ["systeme", "app", "puce", "memoire", "stockage", "energie", "thermique", "liste", "reglages"] {
                    web.call("window.thrust.show(view)", ["view": view])
                    await wait(3)
                    await shot("\(view)-\(theme)")
                }
                web.call("window.thrust.show(view)", ["view": "systeme"])
                for (name, view) in [("popover", AnyView(PopoverView(model: model, openWindow: {}))),
                                     ("panneau", AnyView(DesktopPanelView(model: model)))] {
                    let renderer = ImageRenderer(content: view.background(Color.paper).environment(\.colorScheme, theme == "dark" ? .dark : .light))
                    renderer.scale = 2
                    NSApp.appearance?.performAsCurrentDrawingAppearance {
                        if let image = renderer.nsImage { write(image, out.appendingPathComponent("\(name)-\(theme).png")) }
                    }
                }
            }
            // Grand écran : netteté et mise en page.
            model.theme = "light"
            if let screen = window.screen {
                window.setFrame(screen.visibleFrame, display: true)
                await wait(2)
                for view in ["systeme", "stockage", "reglages", "liste"] {
                    web.call("window.thrust.show(view)", ["view": view])
                    await wait(3)
                    await shot("grand-\(view)")
                }
                let sizes = try? await web.view.evaluateJavaScript(
                    "JSON.stringify({css:[innerWidth,innerHeight],canvas:[gl.width,gl.height]})")
                print("ÉCRAN:", screen.frame.size, "densité", screen.backingScaleFactor, "PAGE:", sizes ?? "?")
            }
            // Les petites fenêtres en verre, capturées depuis le terminal.
            window.orderOut(nil)
            if let small = menu(), let height = NSScreen.screens.first?.frame.height {
                let f = small.frame
                let wall = NSWindow(contentRect: f.insetBy(dx: -60, dy: -60), styleMask: .borderless,
                                    backing: .buffered, defer: false)
                wall.isReleasedWhenClosed = false
                wall.backgroundColor = .systemGreen
                wall.level = .floating
                wall.orderFrontRegardless()
                small.orderFrontRegardless()
                defer { wall.orderOut(nil) }
                await wait(1.5)
                print("MENU:", Int(f.minX) - 30, Int(height - f.maxY) - 10, Int(f.width) + 60, Int(f.height) + 50)
                fflush(stdout)
                await wait(8)
            }
            window.makeKeyAndOrderFront(nil)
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
            // La croix : l'app doit quitter le Dock et continuer à tourner.
            print("DOCK avant:", NSApp.activationPolicy() == .regular)
            window.performClose(nil)
            await wait(2)
            print("DOCK après la croix:", NSApp.activationPolicy() == .regular,
                  "PID:", ProcessInfo.processInfo.processIdentifier)
            fflush(stdout)
            await wait(6)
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
