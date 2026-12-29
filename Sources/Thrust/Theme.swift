import AppKit
import CoreText
import SwiftUI
import ThrustCore

enum Resources {
    /// Dans l'app : Contents/Resources/web. En développement : le dossier `web` du dépôt.
    static let web: URL = {
        if let url = Bundle.main.resourceURL?.appendingPathComponent("web"),
           FileManager.default.fileExists(atPath: url.path) { return url }
        return URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("web")
    }()

    static func registerFonts() {
        for name in ["Fraunces.ttf", "DMSans.ttf"] {
            CTFontManagerRegisterFontsForURL(web.appendingPathComponent("fonts/\(name)") as CFURL, .process, nil)
        }
    }
}

extension Color {
    static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                           blue: CGFloat(hex & 255) / 255, alpha: 1)
        })
    }
    static let ink = dynamic(0x2B1F18, 0xF5E9DC)
    static let paper = dynamic(0xF0E7DA, 0x1A100C)
    static let glow = dynamic(0xE2875A, 0x8A3519)
    static let accent = dynamic(0xC4532D, 0xEF7A4C)
    static let data: [Color] = [0xC4532D, 0xD8A066, 0x9B7A55, 0xB8432A, 0x6D5646, 0xE8D3B4].map { dynamic($0, $0) }
}

extension Font {
    private static func variable(_ family: String, _ size: CGFloat, _ weight: CGFloat) -> Font {
        let axis = { (tag: String) in tag.utf8.reduce(0) { $0 << 8 | Int($1) } }
        var variations: [Int: CGFloat] = [axis("wght"): weight]
        variations[axis("opsz")] = min(max(size, 9), family == "Fraunces" ? 144 : 40)
        let descriptor = NSFontDescriptor(fontAttributes: [
            .family: family,
            NSFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): variations,
        ])
        return Font(NSFont(descriptor: descriptor, size: size) ?? .systemFont(ofSize: size, weight: .light))
    }
    static func display(_ size: CGFloat) -> Font { variable("Fraunces", size, 300) }
    static func body(_ size: CGFloat, bold: Bool = false) -> Font { variable("DM Sans", size, bold ? 600 : 400) }
}

enum Format {
    static func fan(_ rpm: Double) -> String {
        rpm < 1 ? "Ventilateur à l’arrêt" : "Ventilateur \(Int(rpm.rounded())) tr/min"
    }

    static func bytes(_ value: UInt64, base: Double = 1_073_741_824) -> String {
        let giga = Double(value) / base
        if giga >= 100 { return "\(Int(giga.rounded())) Go" }
        if giga >= 1 { return String(format: "%.1f Go", giga).replacingOccurrences(of: ".", with: ",") }
        return "\(Int((Double(value) / base * 1000).rounded())) Mo"
    }
}
