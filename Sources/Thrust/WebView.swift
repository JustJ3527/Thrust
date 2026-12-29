import AppKit
import ThrustCore
import WebKit

/// Sert les fichiers embarqués. Rien d'autre ne peut être chargé : pas de réseau.
final class LocalFiles: NSObject, WKURLSchemeHandler {
    private let root = Resources.web.standardizedFileURL
    private static let types = ["html": "text/html", "css": "text/css", "js": "text/javascript", "ttf": "font/ttf"]
    private static let policy = "default-src 'none'; script-src 'self'; style-src 'self' 'unsafe-inline'; "
        + "font-src 'self'; img-src 'self' data:; connect-src 'none'; base-uri 'none'; form-action 'none'"

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        let file = root.appendingPathComponent(url.path).standardizedFileURL
        guard file.path.hasPrefix(root.path + "/"), let type = Self.types[file.pathExtension],
              let data = try? Data(contentsOf: file) else {
            task.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [
            "Content-Type": "\(type); charset=utf-8", "Content-Security-Policy": Self.policy,
            "Content-Length": "\(data.count)",
        ])!
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}

/// La fenêtre 3D et le dialogue avec la page.
final class WebController: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    let view: WKWebView
    private let model: AppModel
    private var ready = false

    init(model: AppModel) {
        self.model = model
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(LocalFiles(), forURLScheme: "thrust")
        configuration.websiteDataStore = .nonPersistent()
        let controller = WKUserContentController()
        configuration.userContentController = controller
        view = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        controller.add(Weak(self), name: "thrust")
        view.navigationDelegate = self
        view.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(layout),
                                               name: NSView.frameDidChangeNotification, object: view)
        view.setValue(false, forKey: "drawsBackground")
        view.load(URLRequest(url: URL(string: "thrust://app/index.html")!))
    }

    private final class Weak: NSObject, WKScriptMessageHandler {
        weak var target: WebController?
        init(_ target: WebController) { self.target = target }
        func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
            target?.userContentController(c, didReceive: message)
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.request.url?.scheme == "thrust" ? .allow : .cancel)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        switch type {
        case "ready":
            ready = true
            layout()
            push()
        case "quit":
            guard let id = body["id"] as? String, let group = model.apps.first(where: { $0.id == id }) else { return }
            call("window.thrust.toast(text)", ["text": AppControl.quit(group, force: body["force"] as? Bool ?? false)])
            model.refreshNow()
        case "quitApp": NSApp.terminate(nil)
        case "removeFanHelper": model.fan.uninstall()
        case "fan":
            if body["mode"] as? String == "manual", let rpm = (body["rpm"] as? NSNumber)?.doubleValue, rpm.isFinite {
                model.fan.setManual(rpm)
            } else {
                model.fan.setAuto()
            }
        case "scan": model.scanStorage(); push()
        case "stopScan": model.stopScan()
        case "reveal":
            // Seuls les dossiers trouvés par l'analyse peuvent être affichés.
            guard let path = body["path"] as? String,
                  model.report?.folders.contains(where: { $0.path == path }) == true else { return }
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        case "rule":
            guard let raw = body["kind"] as? String, let kind = AlertKind(rawValue: raw),
                  let enabled = body["enabled"] as? Bool,
                  let threshold = (body["threshold"] as? NSNumber)?.doubleValue else { return }
            model.setRule(kind, AlertRule(enabled: enabled, threshold: threshold))
        case "setting":
            switch body["key"] as? String {
            case "theme": if let value = body["value"] as? String { model.theme = value }
            case "showPanel": if let value = body["value"] as? Bool { model.showPanel = value }
            case "compactPanel": if let value = body["value"] as? Bool { model.compactPanel = value }
            case "launchAtLogin": if let value = body["value"] as? Bool { model.launchAtLogin = value }
            default: break
            }
            push()
        default: break
        }
    }

    func call(_ script: String, _ arguments: [String: Any]) {
        view.callAsyncJavaScript(script, arguments: arguments, in: nil, in: .page) { result in
            if case .failure(let error) = result { NSLog("Thrust : %@", "\(error)") }
        }
    }

    /// L'interface grandit avec la fenêtre (jusqu'à 135 %) grâce au zoom de page,
    /// qui redessine texte et 3D à la bonne résolution au lieu de les étirer.
    @objc func layout() {
        let size = view.bounds.size
        guard size.width > 0, size.height > 0 else { return }
        let zoom = min(max(min(size.width / 1280, size.height / 800), 0.75), 1.35)
        view.pageZoom = zoom
        guard ready else { return }
        call("window.thrust.scale(zoom, density)",
             ["zoom": Double(zoom), "density": Double(view.window?.backingScaleFactor ?? 2)])
    }

    func setVisible(_ visible: Bool) {
        guard ready else { return }
        call("window.thrust.visible(on)", ["on": visible])
    }

    func push() {
        guard ready, let snapshot = model.snapshot else { return }
        call("window.thrust.state(state)", ["state": state(snapshot)])
    }

    private func json<T: Encodable>(_ value: T) -> Any {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        guard let data = try? encoder.encode(value),
              let object = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)
        else { return NSNull() }
        return object
    }

    private func state(_ snapshot: SystemSnapshot) -> [String: Any] {
        let apps: [[String: Any]] = model.apps.prefix(60).map { group in
            [
                "id": group.id, "name": group.name, "memory": Double(group.memory), "cpu": group.cpu,
                "count": group.processes.count, "protected": group.isProtected, "start": Double(group.startTime),
                "processes": group.processes.prefix(3).map {
                    ["name": $0.name, "memory": Double($0.memory)] as [String: Any]
                },
            ]
        }
        return [
            "snapshot": json(snapshot),
            "apps": apps,
            "recent": [
                "cpu": model.recent.map(\.cpu), "memory": model.recent.map(\.memory),
                "net": model.recent.map(\.net), "gpu": model.recent.map(\.gpu),
                "heat": model.recent.compactMap(\.heat), "power": model.recent.compactMap(\.power),
            ],
            "day": json(model.history.points),
            "report": model.report.map { json($0) } ?? NSNull(),
            "scanning": model.scanning ?? NSNull(),
            "fanControl": model.fan.summary,
            "rules": Dictionary(uniqueKeysWithValues: AlertKind.allCases.map { kind in
                (kind.rawValue, [
                    "enabled": model.rule(kind).enabled, "threshold": model.rule(kind).threshold,
                    "min": kind.range.lowerBound, "max": kind.range.upperBound,
                ] as [String: Any])
            }),
            "alerts": json(model.recentAlerts),
            "settings": [
                "theme": model.theme, "showPanel": model.showPanel, "compactPanel": model.compactPanel,
                "launchAtLogin": model.launchAtLogin,
            ] as [String: Any],
        ]
    }
}
