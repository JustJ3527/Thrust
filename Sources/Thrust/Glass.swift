import AppKit
import SwiftUI

/// Le verre des petites fenêtres : Liquid Glass à partir de macOS 26, flou classique avant.
enum Glass {
    static let menuRadius: CGFloat = 32
    static let panelRadius: CGFloat = 34

    /// La forme des petites fenêtres : tout ce qui est peint doit la suivre, sinon des coins dépassent.
    static func shape(_ radius: CGFloat) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
    }

    /// Part des couleurs de Thrust posée sur le verre, pour garder le texte lisible.
    static var tintOpacity: Double {
        if #available(macOS 26, *) { return 0.45 }
        return 0.6
    }

    /// Le Liquid Glass dessine son propre relief ; l'ombre de fenêtre ajouterait des coins carrés.
    static var windowShadow: Bool {
        if #available(macOS 26, *) { return false }
        return true
    }

    static func wrap(_ content: NSView, radius: CGFloat) -> NSView {
        content.wantsLayer = true
        content.layer?.cornerRadius = radius
        content.layer?.cornerCurve = .continuous
        content.layer?.masksToBounds = true
        if #available(macOS 26, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = radius
            glass.contentView = content
            return clipped(glass, radius: radius)
        }
        let blur = NSVisualEffectView()
        blur.material = .popover
        blur.state = .active
        blur.maskImage = mask(radius)
        content.frame = blur.bounds
        content.autoresizingMask = [.width, .height]
        blur.addSubview(content)
        return blur
    }

    /// Découpe toute la fenêtre à la forme arrondie, verre compris.
    private static func clipped(_ view: NSView, radius: CGFloat) -> NSView {
        let container = NSView(frame: view.frame)
        container.wantsLayer = true
        container.layer?.cornerRadius = radius
        container.layer?.cornerCurve = .continuous
        container.layer?.masksToBounds = true
        view.frame = container.bounds
        view.autoresizingMask = [.width, .height]
        container.addSubview(view)
        return container
    }

    private static func mask(_ radius: CGFloat) -> NSImage {
        let side = radius * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

enum Motion {
    static var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    static func fade(_ window: NSWindow, to alpha: CGFloat, then: (() -> Void)? = nil) {
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = reduced ? 0 : 0.22
            window.animator().alphaValue = alpha
        }, completionHandler: then)
    }
}

/// La fenêtre ouverte depuis la barre des menus : ronde, en verre, sans flèche.
final class MenuPanel: NSPanel {
    var onCancel: (() -> Void)?

    init(content: NSView) {
        let size = content.fittingSize
        super.init(contentRect: NSRect(origin: .zero, size: size),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = Glass.windowShadow
        hidesOnDeactivate = false
        content.frame = NSRect(origin: .zero, size: size)
        contentView = Glass.wrap(content, radius: Glass.menuRadius)
    }

    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel?() }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           event.charactersIgnoringModifiers == "q" {
            NSApp.terminate(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    func appear(at origin: NSPoint) {
        setFrameOrigin(NSPoint(x: origin.x, y: origin.y + (Motion.reduced ? 0 : 10)))
        alphaValue = 0
        makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.reduced ? 0 : 0.26
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
            animator().alphaValue = 1
            animator().setFrame(NSRect(origin: origin, size: frame.size), display: true)
        }
    }

    func disappear() {
        Motion.fade(self, to: 0) { self.orderOut(nil) }
    }
}

/// Interrupteur aux couleurs de Thrust, avec une bascule élastique.
struct PillToggle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 8) {
                configuration.label
                Capsule()
                    .fill(configuration.isOn ? Color.accent : Color.ink.opacity(0.16))
                    .frame(width: 36, height: 21)
                    .overlay(alignment: .leading) {
                        Circle().fill(.white).frame(width: 17, height: 17)
                            .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                            .offset(x: configuration.isOn ? 17 : 2)
                    }
                    .animation(Motion.reduced ? nil : .spring(response: 0.34, dampingFraction: 0.68), value: configuration.isOn)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(configuration.isOn ? "activé" : "désactivé")
    }
}
