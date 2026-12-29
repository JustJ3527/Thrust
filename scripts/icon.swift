// Dessine l'icône (une planète et son orbite) et écrit les tailles attendues par iconutil.
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func color(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func draw(_ size: CGFloat) {
    let s = size / 1024
    let tile = NSBezierPath(roundedRect: NSRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s),
                            xRadius: 185 * s, yRadius: 185 * s)
    NSGradient(colors: [color(0xE2875A), color(0xF3E3CC)])!.draw(in: tile, angle: 118)

    func orbit(front: Bool) {
        NSGraphicsContext.saveGraphicsState()
        let turn = NSAffineTransform()
        turn.translateX(by: 512 * s, yBy: 512 * s)
        turn.rotate(byDegrees: 18)
        turn.concat()
        let half = NSBezierPath(rect: NSRect(x: -400 * s, y: front ? -400 * s : 0, width: 800 * s, height: 400 * s))
        half.addClip()
        let ring = NSBezierPath(ovalIn: NSRect(x: -350 * s, y: -112 * s, width: 700 * s, height: 224 * s))
        ring.lineWidth = 15 * s
        color(0x8A5A38).setStroke()
        ring.stroke()
        NSGraphicsContext.restoreGraphicsState()
    }
    func sphere(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ light: Int, _ dark: Int) {
        let ball = NSBezierPath(ovalIn: NSRect(x: (x - r) * s, y: (y - r) * s, width: 2 * r * s, height: 2 * r * s))
        NSGradient(colors: [color(0xFFF2DF), color(light), color(dark)], atLocations: [0, 0.32, 1],
                   colorSpace: .sRGB)!.draw(in: ball, relativeCenterPosition: NSPoint(x: -0.35, y: 0.4))
    }
    orbit(front: false)
    sphere(512, 512, 208, 0xD4612F, 0x4A1B0C)
    orbit(front: true)
    sphere(815, 640, 62, 0xD8A066, 0x5A3A20)
}

for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = base * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        draw(CGFloat(pixels))
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(base)x\(base)\(scale == 2 ? "@2x" : "").png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name))
    }
}
