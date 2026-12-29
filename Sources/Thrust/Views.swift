import SwiftUI
import ThrustCore

struct Backdrop: View {
    var body: some View {
        ZStack {
            Color.paper
            RadialGradient(colors: [.glow.opacity(0.85), .clear], center: .bottomTrailing, startRadius: 0, endRadius: 320)
            RadialGradient(colors: [.data[1].opacity(0.25), .clear], center: .topLeading, startRadius: 0, endRadius: 260)
        }
    }
}

struct Ring: View {
    let value: Double
    let label: String
    var size: CGFloat = 78

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                Circle().stroke(Color.ink.opacity(0.12), lineWidth: 6)
                Circle().trim(from: 0, to: min(max(value / 100, 0), 1))
                    .stroke(Color.accent, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(Int(value.rounded()))%").font(.display(size * 0.25))
            }
            .frame(width: size, height: size)
            Text(label).font(.body(11)).opacity(0.6)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) \(Int(value.rounded())) pour cent")
    }
}

struct Sphere: View {
    let color: Color
    let size: CGFloat
    var body: some View {
        Circle()
            .fill(RadialGradient(colors: [.white.opacity(0.75), color, color.opacity(0.95), .black.opacity(0.55)],
                                 center: UnitPoint(x: 0.34, y: 0.3), startRadius: 0, endRadius: size * 0.78))
            .frame(width: size, height: size)
            .shadow(color: .black.opacity(0.25), radius: size * 0.14, y: size * 0.1)
    }
}

extension SystemSnapshot {
    var memoryPercent: Double { Double(memory.used) / Double(max(memory.total, 1)) * 100 }
}

/// Panneau ouvert depuis la barre des menus.
struct PopoverView: View {
    @ObservedObject var model: AppModel
    var openWindow: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Thrust").font(.display(22))
                Spacer()
                Button("Ouvrir la fenêtre ↗", action: openWindow).buttonStyle(.plain).font(.body(12, bold: true))
            }
            if let s = model.snapshot {
                HStack {
                    Ring(value: s.cpu.total, label: "Processeur")
                    Spacer()
                    Ring(value: s.memoryPercent, label: "Mémoire")
                    Spacer()
                    Ring(value: s.disk.usedPercent, label: "Disque")
                }
                VStack(spacing: 0) {
                    ForEach(Array(model.apps.prefix(5).enumerated()), id: \.element.id) { index, app in
                        HStack(spacing: 10) {
                            Sphere(color: .data[index % Color.data.count], size: 18)
                            Text(app.name).lineLimit(1)
                            Spacer()
                            Text(Format.bytes(app.memory)).opacity(0.6).monospacedDigit()
                            if app.isProtected {
                                Image(systemName: "lock.fill").opacity(0.4).frame(width: 18)
                                    .help("Processus protégé")
                            } else {
                                Button { Actions.confirmQuit(app) } label: { Image(systemName: "xmark.circle") }
                                    .buttonStyle(.plain).frame(width: 18).help("Quitter \(app.name)")
                                    .accessibilityLabel("Quitter \(app.name)")
                            }
                        }
                        .font(.body(13)).padding(.vertical, 7)
                        Divider().opacity(0.4)
                    }
                }
                HStack {
                    Text("\(Format.bytes(s.disk.free, base: 1e9)) libres")
                    Spacer()
                    if let battery = s.battery { Text("Batterie \(battery.percent) %") }
                    Spacer()
                    Text("↓ \(String(format: "%.1f", s.network.inPerSecond / 1e6).replacingOccurrences(of: ".", with: ",")) Mo/s")
                }
                .font(.body(11)).opacity(0.65)
                if let sensors = s.sensors {
                    HStack {
                        if let t = sensors.cpu { Text("Processeur \(Int(t.rounded())) °C") }
                        Spacer()
                        if let fan = sensors.fans.first { Text(Format.fan(fan.rpm)) }
                        Spacer()
                        if let watts = sensors.systemPower { Text("\(Int(watts.rounded())) W") }
                    }
                    .font(.body(11)).opacity(0.65)
                }
                if case .manual(let rpm) = model.fan.state {
                    HStack {
                        Text("Ventilateur réglé à la main : \(Int(rpm)) tr/min")
                        Spacer()
                        Button("Auto") { model.fan.setAuto() }.buttonStyle(.plain).font(.body(11, bold: true))
                    }
                    .font(.body(11))
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 200)
            }
            HStack {
                Toggle("Panneau de bureau", isOn: $model.showPanel).toggleStyle(PillToggle())
                Spacer()
                Button("Quitter Thrust") { NSApp.terminate(nil) }.buttonStyle(.plain).opacity(0.6)
            }
            .font(.body(12))
        }
        .padding(18)
        .frame(width: 330)
        .foregroundStyle(Color.ink)
        .background(Backdrop().opacity(Glass.tintOpacity).clipShape(Glass.shape(Glass.menuRadius)))
        .tint(.accent)
    }
}

/// Élément de design posé sur le fond d'écran.
struct DesktopPanelView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Group {
            if let s = model.snapshot {
                if model.compactPanel { compact(s) } else { large(s) }
            } else {
                ProgressView()
            }
        }
        .frame(width: model.compactPanel ? 300 : 560, height: model.compactPanel ? 140 : 270)
        .foregroundStyle(Color.ink)
        .background(Backdrop().opacity(Glass.tintOpacity).clipShape(Glass.shape(Glass.panelRadius)))
        .contextMenu {
            Button(model.compactPanel ? "Grand format" : "Format compact") { model.compactPanel.toggle() }
            Button("Masquer le panneau") { model.showPanel = false }
        }
    }

    private func compact(_ s: SystemSnapshot) -> some View {
        HStack(spacing: 18) {
            Ring(value: s.cpu.total, label: "Processeur", size: 70)
            Ring(value: s.memoryPercent, label: "Mémoire", size: 70)
            Ring(value: s.disk.usedPercent, label: "Disque", size: 70)
        }
    }

    private func large(_ s: SystemSnapshot) -> some View {
        HStack(spacing: 26) {
            orrery.frame(width: 250, height: 220)
            VStack(alignment: .leading, spacing: 18) {
                Text("Orbite").font(.display(24))
                meter("Processeur", "\(Int(s.cpu.total.rounded())) %" + (s.sensors?.cpu.map { " · \(Int($0.rounded())) °C" } ?? ""), s.cpu.total)
                meter("Mémoire", Format.bytes(s.memory.used), s.memoryPercent)
                meter("Stockage", "\(Format.bytes(s.disk.free, base: 1e9)) libres", s.disk.usedPercent)
            }
        }
        .padding(24)
    }

    private func meter(_ title: String, _ value: String, _ percent: Double) -> some View {
        VStack(spacing: 7) {
            HStack {
                Text(title).opacity(0.6)
                Spacer()
                Text(value).monospacedDigit()
            }
            .font(.body(13))
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.ink.opacity(0.12))
                    Capsule().fill(Color.accent).frame(width: proxy.size.width * min(max(percent / 100, 0), 1))
                }
            }
            .frame(height: 6)
        }
        .accessibilityElement(children: .combine)
    }

    /// Les apps en orbite, dessinées sans animation pour ne rien consommer.
    private var orrery: some View {
        let apps = Array(model.apps.prefix(5))
        let largest = Double(apps.first?.memory ?? 1)
        let angles: [Double] = [3.0, 0.35, 1.3, 4.2, 5.4]
        return ZStack {
            ForEach(0..<3, id: \.self) { index in
                Ellipse().stroke(Color.accent.opacity(0.25))
                    .frame(width: 130 + CGFloat(index) * 55, height: 70 + CGFloat(index) * 38)
            }
            Sphere(color: .data[5], size: 72)
            ForEach(Array(apps.enumerated()), id: \.element.id) { index, app in
                let radius = 0.62 + Double(index % 3) * 0.2
                Sphere(color: .data[index % Color.data.count],
                       size: 16 + 30 * sqrt(Double(app.memory) / max(largest, 1)))
                    .offset(x: cos(angles[index]) * 118 * radius, y: sin(angles[index]) * 90 * radius)
                    .help("\(app.name) · \(Format.bytes(app.memory))")
            }
        }
    }
}
