import Foundation

/// Generates the web + thin Swift bridge scaffold for framework plugins and
/// writes the extra Capacitor CLI layout files. Paths in `wwwStarterFiles` are
/// relative to the app source root (`<Project>/<AppName>/www/...`).
enum FrameworkScaffold {
    struct StarterFile {
        let path: String
        let contents: String
    }

    // MARK: Starter web files

    static func starterWebFiles(appName: String, frameworkID: String, iphoneDuo: Bool = false) -> [StarterFile] {
        if frameworkID == FrameworkSupport.godotID { return [] }
        let safeName = htmlEscaped(appName)
        let duoEnabled = iphoneDuo && frameworkID == FrameworkSupport.capacitorID
        let root = FrameworkSupport.webRoot(for: frameworkID)
        let duoHead = duoEnabled ? "\n  <link rel=\"stylesheet\" href=\"foldable.css\">" : ""
        let duoScript = duoEnabled ? "\n  <script src=\"foldable.js\" defer></script>" : ""
        let duoMainClass = duoEnabled ? "app duo-layout" : "app"
        let duoStatus = duoEnabled ? "\n              <p id=\"fold-status\" class=\"fold-status\" aria-live=\"polite\"></p>" : ""
        let badge = frameworkID == FrameworkSupport.capacitorID ? "Capacitor 9" : (frameworkID == FrameworkSupport.tauriID ? "Tauri v2" : "WKWebView")
        let html = """
        <!doctype html>
        <html lang="en">
        <head>
          <meta charset="utf-8">
          <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1, minimum-scale=1, user-scalable=no, viewport-fit=cover">
          <meta name="theme-color" content="#0f172a">
          <title>\(safeName)</title>
          <link rel="stylesheet" href="styles.css">\(duoHead)
        </head>
        <body>
          <main class="\(duoMainClass)">
            <header class="hero">
              <span class="badge">\(badge)</span>
              <h1 id="title">\(safeName)</h1>
              <p class="subtitle" id="subtitle">Your web app is running inside a native iOS shell.</p>
            </header>
            <section class="card" aria-labelledby="counter-heading">
              <h2 id="counter-heading">Quick check</h2>
              <p id="status">Ready.</p>
              <button id="counter" class="primary" type="button">Tapped <span id="count">0</span> times</button>
            </section>
            <footer class="foot">
              <p id="platform"></p>\(duoStatus)
            </footer>
          </main>
          <script src="app.js"></script>\(duoScript)
        </body>
        </html>
        """
        let css = """
        html, body {
          touch-action: manipulation;
          -webkit-text-size-adjust: 100%;
        }
        :root {
          color-scheme: light dark;
          --bg: #f3f6fb;
          --card: #ffffff;
          --text: #111827;
          --muted: #5b6474;
          --accent: #2563eb;
          --accent-text: #ffffff;
          --border: rgba(17, 24, 39, 0.10);
        }
        @media (prefers-color-scheme: dark) {
          :root {
            --bg: #11171f;
            --card: #1a2330;
            --text: #f3f6fb;
            --muted: #a8b3c5;
            --accent: #60a5fa;
            --accent-text: #0b1220;
            --border: rgba(255, 255, 255, 0.12);
          }
        }
        * { box-sizing: border-box; }
        html, body { margin: 0; padding: 0; min-height: 100%; }
        body {
          font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "Segoe UI", sans-serif;
          background: var(--bg);
          color: var(--text);
          -webkit-font-smoothing: antialiased;
        }
        .app {
          max-width: 560px;
          margin: 0 auto;
          padding: calc(env(safe-area-inset-top) + 28px) calc(env(safe-area-inset-right) + 20px) calc(env(safe-area-inset-bottom) + 28px) calc(env(safe-area-inset-left) + 20px);
          display: flex;
          flex-direction: column;
          gap: 20px;
        }
        .hero { display: flex; flex-direction: column; gap: 8px; }
        .badge {
          align-self: flex-start;
          font-size: 12px;
          font-weight: 600;
          letter-spacing: 0.04em;
          text-transform: uppercase;
          color: var(--accent);
          background: color-mix(in srgb, var(--accent) 14%, transparent);
          padding: 5px 10px;
          border-radius: 999px;
        }
        h1 { font-size: 34px; line-height: 1.1; margin: 6px 0 0; letter-spacing: -0.02em; }
        .subtitle { margin: 0; color: var(--muted); font-size: 16px; line-height: 1.45; }
        .card {
          background: var(--card);
          border: 1px solid var(--border);
          border-radius: 18px;
          padding: 20px;
          display: flex;
          flex-direction: column;
          gap: 12px;
          box-shadow: 0 8px 24px rgba(15, 23, 42, 0.06);
        }
        .card h2 { margin: 0; font-size: 18px; }
        #status { margin: 0; color: var(--muted); font-size: 15px; }
        button.primary {
          appearance: none;
          border: 0;
          border-radius: 12px;
          padding: 13px 16px;
          font: inherit;
          font-weight: 650;
          font-size: 16px;
          color: var(--accent-text);
          background: var(--accent);
          cursor: pointer;
          transition: transform 0.1s ease, opacity 0.15s ease;
        }
        button.primary:active { transform: scale(0.98); opacity: 0.9; }
        .foot { color: var(--muted); font-size: 12px; text-align: center; }
        .foot p { margin: 0; }
        """
        let js = """
        (function () {
          "use strict";
          var count = 0;
          var countNode = document.getElementById("count");
          var statusNode = document.getElementById("status");
          var platformNode = document.getElementById("platform");
          var button = document.getElementById("counter");

          function haptic() {
            try {
              if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.nativeBridge) {
                window.webkit.messageHandlers.nativeBridge.postMessage({ action: "haptics", style: "light" });
              } else if (window.Capacitor && Capacitor.Plugins && Capacitor.Plugins.Haptics) {
                Capacitor.Plugins.Haptics.impact({ style: "LIGHT" });
              }
            } catch (e) { /* optional enhancement */ }
          }

          button.addEventListener("click", function () {
            count += 1;
            countNode.textContent = String(count);
            statusNode.textContent = "Working — tap count persisted for this session.";
            haptic();
          });

          if (platformNode) {
            var shell = window.Capacitor && Capacitor.isNativePlatform && Capacitor.isNativePlatform()
              ? "Capacitor native shell"
              : (window.webkit && window.webkit.messageHandlers ? "WKWebView shell" : "Web preview");
            platformNode.textContent = "\(safeName) · " + shell;
          }
        }());
        """
        var files = [
            StarterFile(path: "\(root)/index.html", contents: html),
            StarterFile(path: "\(root)/styles.css", contents: css),
            StarterFile(path: "\(root)/app.js", contents: js)
        ]
        if duoEnabled {
            files.append(StarterFile(path: "\(root)/foldable.css", contents: iphoneDuoFoldableCSS()))
            files.append(StarterFile(path: "\(root)/foldable.js", contents: iphoneDuoFoldableJS()))
        }
        return files
    }

    // MARK: Starter Swift bridge files

    static func starterSwiftFiles(request: NewProjectRequest, frameworkID: String, devicePluginIDs: [String], iphoneDuo: Bool = false) -> [StarterFile] {
        switch frameworkID {
        case FrameworkSupport.webviewID:
            return [
                StarterFile(path: "App/\(request.name)App.swift", contents: webviewAppSource(request: request)),
                StarterFile(path: "App/ContentView.swift", contents: webviewContentViewSource()),
                StarterFile(path: "App/WebViewBridge.swift", contents: webViewBridgeSource(devicePluginIDs: devicePluginIDs))
            ]
        case FrameworkSupport.capacitorID:
            return [
                StarterFile(path: "App/\(request.name)App.swift", contents: capacitorAppSource(request: request)),
                StarterFile(path: "App/ContentView.swift", contents: capacitorContentViewSource()),
                StarterFile(path: "App/CapacitorBridgeView.swift", contents: capacitorBridgeViewSource(iphoneDuo: iphoneDuo && frameworkID == FrameworkSupport.capacitorID))
            ]
        case FrameworkSupport.tauriID:
            return [
                StarterFile(path: "App/\(request.name)App.swift", contents: tauriAppSource(request: request)),
                StarterFile(path: "App/ContentView.swift", contents: tauriContentViewSource()),
                StarterFile(path: "App/TauriBridgeView.swift", contents: tauriBridgeViewSource())
            ]
        case FrameworkSupport.godotID:
            // Godot exports its own Xcode project into ios-export/; the root
            // SwiftUI files are only a placeholder so the library project.yml
            // stays valid (the AI never edits them for a Godot project).
            return [
                StarterFile(path: "App/\(request.name)App.swift", contents: godotPlaceholderAppSource(request: request)),
                StarterFile(path: "App/ContentView.swift", contents: godotPlaceholderContentViewSource())
            ]
        default:
            return []
        }
    }

    private static func webviewAppSource(request: NewProjectRequest) -> String {
        """
        import SwiftUI

        @main
        struct \(request.name)App: App {
            var body: some Scene {
                WindowGroup {
                    ContentView()
                }
            }
        }
        """
        + "\n"
    }

    private static func webviewContentViewSource() -> String {
        """
        import SwiftUI

        struct ContentView: View {
            var body: some View {
                WebViewBridge()
                    .ignoresSafeArea()
            }
        }
        """
        + "\n"
    }

    private static func webViewBridgeSource(devicePluginIDs: [String]) -> String {
        let selected = FrameworkSupport.normalizedDevicePluginIDs(devicePluginIDs, frameworkID: FrameworkSupport.webviewID)
        let list = selected.map { "\"\($0)\"" }.joined(separator: ", ")
        let hasPlugins = !selected.isEmpty
        let registerHandler = hasPlugins
            ? "        configuration.userContentController.add(context.coordinator, name: \"nativeBridge\")"
            : "        // No native device plugins selected — no script message handler is registered."
        var cases: [String] = []
        if selected.contains("haptics") {
            cases.append("""
                    case "haptics":
                        let style = (body["style"] as? String ?? "light").lowercased()
                        DispatchQueue.main.async {
                            switch style {
                            case "success": UINotificationFeedbackGenerator().notificationOccurred(.success)
                            case "warning": UINotificationFeedbackGenerator().notificationOccurred(.warning)
                            case "error": UINotificationFeedbackGenerator().notificationOccurred(.error)
                            case "heavy": UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                            case "medium": UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            case "soft": UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                            case "rigid": UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
                            default: UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            }
                        }
            """)
        }
        if selected.contains("share") {
            cases.append("""
                    case "share":
                        var items: [Any] = []
                        if let text = body["text"] as? String, !text.isEmpty { items.append(text) }
                        if let urlString = body["url"] as? String, let url = URL(string: urlString) { items.append(url) }
                        DispatchQueue.main.async {
                            guard !items.isEmpty, let root = Self.topViewController() else { return }
                            let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
                            if let popover = controller.popoverPresentationController {
                                popover.sourceView = root.view
                                popover.sourceRect = CGRect(x: root.view.bounds.midX, y: root.view.bounds.midY, width: 1, height: 1)
                                popover.permittedArrowDirections = []
                            }
                            root.present(controller, animated: true)
                        }
            """)
        }
        if selected.contains("device-info") {
            cases.append("""
                    case "deviceInfo":
                        let payload: [String: Any] = [
                            "name": UIDevice.current.name,
                            "model": UIDevice.current.model,
                            "systemName": UIDevice.current.systemName,
                            "systemVersion": UIDevice.current.systemVersion,
                            "identifier": Self.deviceIdentifier()
                        ]
                        sendCallback(body: body, payload: payload)
            """)
        }
        if selected.contains("clipboard") {
            cases.append("""
                    case "clipboard":
                        let operation = (body["operation"] as? String ?? "read").lowercased()
                        if operation == "write" {
                            DispatchQueue.main.async { UIPasteboard.general.string = body["text"] as? String ?? "" }
                        } else {
                            let text = UIPasteboard.general.string ?? ""
                            sendCallback(body: body, payload: ["text": text])
                        }
            """)
        }
        let switchBody = cases.isEmpty ? "" : cases.joined(separator: "\n")
        return """
        import SwiftUI
        import WebKit
        import UIKit

        /// Thin WKWebView host for the bundled www/ folder. Only the native
        /// device plugins selected for this app are compiled into the bridge.
        struct WebViewBridge: UIViewRepresentable {
            private let enabledDevicePlugins: Set<String> = [\(list)]

            private static let noZoomScript = [
                "(function () {",
                "  try {",
                "    var meta = document.querySelector('meta[name=viewport]');",
                "    if (!meta) { meta = document.createElement('meta'); meta.setAttribute('name', 'viewport'); (document.head || document.documentElement).appendChild(meta); }",
                "    meta.setAttribute('content', 'width=device-width, initial-scale=1, maximum-scale=1, minimum-scale=1, user-scalable=no, viewport-fit=cover');",
                "    var style = document.createElement('style');",
                "    style.textContent = 'html, body { touch-action: manipulation !important; -webkit-text-size-adjust: 100% !important; }';",
                "    (document.head || document.documentElement).appendChild(style);",
                "    document.addEventListener('gesturestart', function (event) { event.preventDefault(); }, { passive: false });",
                "    document.addEventListener('gesturechange', function (event) { event.preventDefault(); }, { passive: false });",
                "    document.addEventListener('dblclick', function (event) { event.preventDefault(); }, { passive: false });",
                "  } catch (error) {}",
                "})();"
            ].joined(separator: "\\n")

            func makeCoordinator() -> Coordinator {
                Coordinator(enabled: enabledDevicePlugins)
            }

            func makeUIView(context: Context) -> WKWebView {
                let configuration = WKWebViewConfiguration()
                configuration.allowsInlineMediaPlayback = true
                configuration.mediaTypesRequiringUserActionForPlayback = []
                configuration.userContentController.addUserScript(WKUserScript(source: Self.noZoomScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        \(registerHandler)
                let webView = WKWebView(frame: .zero, configuration: configuration)
                webView.isOpaque = false
                webView.backgroundColor = .clear
                webView.scrollView.backgroundColor = .clear
                webView.scrollView.minimumZoomScale = 1
                webView.scrollView.maximumZoomScale = 1
                webView.scrollView.bouncesZoom = false
                webView.scrollView.pinchGestureRecognizer?.isEnabled = false
                context.coordinator.webView = webView
                if let url = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "www") {
                    webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
                } else {
                    webView.loadHTMLString("<!doctype html><html><body><h1>www/index.html is missing from the app bundle.</h1></body></html>", baseURL: nil)
                }
                return webView
            }

            func updateUIView(_ uiView: WKWebView, context: Context) {}

            final class Coordinator: NSObject, WKScriptMessageHandler {
                let enabled: Set<String>
                weak var webView: WKWebView?

                init(enabled: Set<String>) {
                    self.enabled = enabled
                }

                func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
                    guard message.name == "nativeBridge",
                          let body = message.body as? [String: Any],
                          let action = body["action"] as? String else { return }
                    switch action {
        \(switchBody)
                    default:
                        break
                    }
                }

                func sendCallback(body: [String: Any], payload: Any) {
                    guard let requestID = body["requestId"] as? String,
                          let data = try? JSONSerialization.data(withJSONObject: payload),
                          let json = String(data: data, encoding: .utf8) else { return }
                    let idData = (try? JSONEncoder().encode(requestID)) ?? Data("\\"\\"".utf8)
                    let idJSON = String(data: idData, encoding: .utf8) ?? "\\"\\""
                    let script = "window.__nativeBridgeCallback && window.__nativeBridgeCallback(\\(idJSON), \\(json));"
                    DispatchQueue.main.async { [weak self] in
                        self?.webView?.evaluateJavaScript(script, completionHandler: nil)
                    }
                }

                static func topViewController() -> UIViewController? {
                    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                    let window = scenes.flatMap(\\.windows).first(where: \\.isKeyWindow) ?? scenes.first?.windows.first
                    var controller = window?.rootViewController
                    while let presented = controller?.presentedViewController { controller = presented }
                    return controller
                }

                static func deviceIdentifier() -> String {
                    let key = "iosba.webview.deviceIdentifier"
                    if let existing = UserDefaults.standard.string(forKey: key) { return existing }
                    let created = UUID().uuidString
                    UserDefaults.standard.set(created, forKey: key)
                    return created
                }
            }
        }
        """
        + "\n"
    }

    private static func capacitorAppSource(request: NewProjectRequest) -> String {
        """
        import SwiftUI
        import UIKit
        import Capacitor

        @main
        struct \(request.name)App: App {
            @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

            var body: some Scene {
                WindowGroup {
                    ContentView()
                        .ignoresSafeArea()
                }
            }
        }

        final class AppDelegate: NSObject, UIApplicationDelegate {
            func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
                true
            }

            func application(
                _ application: UIApplication,
                configurationForConnecting connectingSceneSession: UISceneSession,
                options: UIScene.ConnectionOptions
            ) -> UISceneConfiguration {
                let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
                configuration.delegateClass = SceneDelegate.self
                return configuration
            }

            func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
                ApplicationDelegateProxy.shared.application(application, supportedInterfaceOrientationsFor: window)
            }
        }

        final class SceneDelegate: UIResponder, UIWindowSceneDelegate {}
        """
        + "\n"
    }

    private static func capacitorContentViewSource() -> String {
        """
        import SwiftUI

        struct ContentView: View {
            var body: some View {
                CapacitorBridgeView()
                    .ignoresSafeArea()
            }
        }
        """
        + "\n"
    }

    static func capacitorBridgeViewSource(iphoneDuo: Bool) -> String {
        if iphoneDuo {
            return """
            import SwiftUI
            import Capacitor
            import FoldablePlugin

            /// Thin SwiftUI wrapper around Ionic Capacitor's foldable-aware bridge controller.
            /// FoldableBridgeViewController is supplied by @erkamyaman/capacitor-foldable and lets
            /// the app adapt to iPhone Duo fold state, reserved regions and vertical bars.
            struct CapacitorBridgeView: UIViewControllerRepresentable {
                func makeUIViewController(context: Context) -> CAPBridgeViewController {
                    FoldableBridgeViewController()
                }

                func updateUIViewController(_ uiViewController: CAPBridgeViewController, context: Context) {}
            }
            """
            + "\n"
        }
        return """
        import SwiftUI
        import Capacitor

        /// Thin SwiftUI wrapper around Ionic Capacitor's CAPBridgeViewController.
        struct CapacitorBridgeView: UIViewControllerRepresentable {
            func makeUIViewController(context: Context) -> CAPBridgeViewController {
                CAPBridgeViewController()
            }

            func updateUIViewController(_ uiViewController: CAPBridgeViewController, context: Context) {}
        }
        """
        + "\n"
    }

    // MARK: Tauri v2 project files

    /// SwiftUI entry point of a Tauri v2 project. The Tauri runtime itself
    /// lives in the Rust core; the Swift shell only hosts the WebView.
    private static func tauriAppSource(request: NewProjectRequest) -> String {
        """
        import SwiftUI

        @main
        struct \(request.name)App: App {
            var body: some Scene {
                WindowGroup {
                    ContentView()
                        .ignoresSafeArea()
                }
            }
        }
        """
        + "\n"
    }

    private static func tauriContentViewSource() -> String {
        """
        import SwiftUI

        struct ContentView: View {
            var body: some View {
                TauriBridgeView()
                    .ignoresSafeArea()
            }
        }
        """
        + "\n"
    }

    /// Thin WKWebView host for the bundled `dist/` frontend. The Rust core in
    /// `src-tauri/` is compiled by Cargo and linked into the app; the bridge
    /// only loads the frontend and forwards the Tauri IPC calls.
    static func tauriBridgeViewSource() -> String {
        """
        import SwiftUI
        import WebKit

        /// Thin WKWebView host for the Tauri v2 frontend in `dist/`.
        /// The Rust core (src-tauri/) is compiled by Cargo and linked into the
        /// app target; this bridge loads the bundled frontend and exposes the
        /// Tauri IPC channel to it.
        struct TauriBridgeView: UIViewRepresentable {
            private static let noZoomScript = [
                "(function () {",
                "  try {",
                "    var meta = document.querySelector('meta[name=viewport]');",
                "    if (!meta) { meta = document.createElement('meta'); meta.setAttribute('name', 'viewport'); (document.head || document.documentElement).appendChild(meta); }",
                "    meta.setAttribute('content', 'width=device-width, initial-scale=1, maximum-scale=1, minimum-scale=1, user-scalable=no, viewport-fit=cover');",
                "    var style = document.createElement('style');",
                "    style.textContent = 'html, body { touch-action: manipulation !important; -webkit-text-size-adjust: 100% !important; }';",
                "    (document.head || document.documentElement).appendChild(style);",
                "    document.addEventListener('gesturestart', function (event) { event.preventDefault(); }, { passive: false });",
                "    document.addEventListener('gesturechange', function (event) { event.preventDefault(); }, { passive: false });",
                "    document.addEventListener('dblclick', function (event) { event.preventDefault(); }, { passive: false });",
                "  } catch (error) {}",
                "})();"
            ].joined(separator: "\\n")

            func makeUIView(context: Context) -> WKWebView {
                let configuration = WKWebViewConfiguration()
                configuration.allowsInlineMediaPlayback = true
                configuration.mediaTypesRequiringUserActionForPlayback = []
                configuration.userContentController.addUserScript(WKUserScript(source: Self.noZoomScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
                let webView = WKWebView(frame: .zero, configuration: configuration)
                webView.isOpaque = false
                webView.backgroundColor = .clear
                webView.scrollView.backgroundColor = .clear
                webView.scrollView.minimumZoomScale = 1
                webView.scrollView.maximumZoomScale = 1
                webView.scrollView.bouncesZoom = false
                webView.scrollView.pinchGestureRecognizer?.isEnabled = false
                if let url = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "dist") {
                    webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
                } else {
                    webView.loadHTMLString("<!doctype html><html><body><h1>dist/index.html is missing from the app bundle.</h1></body></html>", baseURL: nil)
                }
                return webView
            }

            func updateUIView(_ uiView: WKWebView, context: Context) {}
        }
        """
        + "\n"
    }

    private static func godotPlaceholderAppSource(request: NewProjectRequest) -> String {
        """
        import SwiftUI

        @main
        struct \(request.name)App: App {
            var body: some Scene {
                WindowGroup {
                    ContentView()
                }
            }
        }
        """
    }

    private static func godotPlaceholderContentViewSource() -> String {
        """
        import SwiftUI

        /// Placeholder host view. The real app is the Godot 4 project in
        /// godot/ and builds from ios-export/<AppName>.xcodeproj after
        /// `godot --headless --export-release "iOS"`.
        struct ContentView: View {
            var body: some View {
                VStack(spacing: 12) {
                    Image(systemName: "gamecontroller.fill")
                        .font(.system(size: 44))
                    Text("Godot 4 project")
                        .font(.headline)
                    Text("Edit the Godot project in godot/ (scenes/Main.tscn, scripts/Main.gd). Builds export it with Godot before xcodebuild runs.")
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 24)
                }
                .padding()
            }
        }
        """
    }

    /// Writes the Godot 4 project layout inside `<AppName>/godot/`:
    /// project.godot (mobile renderer, portrait 393×852, touch emulation),
    /// export_presets.cfg with the "iOS" preset pointing at
    /// `../ios-export/<AppName>.xcodeproj`, starter scenes/Main.tscn and
    /// scripts/Main.gd plus icon.svg. Selected device plugins add their
    /// privacy usage descriptions and export flags automatically.
    static func writeGodotProjectFiles(appFolder: URL, request: NewProjectRequest, devicePluginIDs: [String], log: (String) -> Void = { _ in }) throws {
        let fm = FileManager.default
        func write(_ text: String, to url: URL) throws {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        let godotDir = appFolder.appendingPathComponent(FrameworkSupport.godotRoot, isDirectory: true)
        try write(GodotProjectFiles.projectGodot(appName: request.name, devicePluginIDs: devicePluginIDs, version: request.version), to: godotDir.appendingPathComponent("project.godot"))
        try write(GodotProjectFiles.exportPresetsCFG(appName: request.name, bundleID: request.bundleID, version: request.version, buildNumber: "1", minimumIOS: request.minimum, devicePluginIDs: devicePluginIDs), to: godotDir.appendingPathComponent("export_presets.cfg"))
        try write(GodotProjectFiles.mainScene(appName: request.name), to: godotDir.appendingPathComponent("scenes/Main.tscn"))
        try write(GodotProjectFiles.mainScript(appName: request.name), to: godotDir.appendingPathComponent("scripts/Main.gd"))
        try write(GodotProjectFiles.iconSVG(), to: godotDir.appendingPathComponent("icon.svg"))
        // Keep the export folder out of the library Xcode target and ready.
        let exportDir = FrameworkSupport.godotExportDir(appFolder: appFolder)
        try fm.createDirectory(at: exportDir, withIntermediateDirectories: true)
        let selected = FrameworkSupport.normalizedDevicePluginIDs(devicePluginIDs, frameworkID: FrameworkSupport.godotID)
        log("Godot 4: wrote godot/ (project.godot, export_presets.cfg iOS preset → ../ios-export/\(request.name).xcodeproj, scenes/Main.tscn, scripts/Main.gd) and ios-export/\(selected.isEmpty ? "" : " with device plugins: \(selected.joined(separator: ", "))").\n")
    }

    /// Writes the Tauri v2 project layout: the Rust core in `src-tauri/`
    /// (Cargo.toml, build.rs, tauri.conf.json, the capability file and the
    /// Rust sources) plus the `dist/` frontend. Both live inside the app
    /// source folder, next to `App/`, exactly like `www/` does for the
    /// other web frameworks.
    ///
    /// Tauri's build embeds an app icon, so the app's 1024×1024 icon is
    /// written to `src-tauri/icons/icon.png` as well.
    static func writeTauriProjectFiles(appFolder: URL, request: NewProjectRequest, devicePluginIDs: [String], webFiles: [StarterFile], iconPNG: Data? = nil, log: (String) -> Void = { _ in }) throws {
        let fm = FileManager.default
        func write(_ text: String, to url: URL) throws {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        let tauriDir = appFolder.appendingPathComponent("src-tauri", isDirectory: true)
        try write(TauriProjectFiles.cargoTOML(appName: request.name, devicePluginIDs: devicePluginIDs, version: request.version), to: tauriDir.appendingPathComponent("Cargo.toml"))
        try write(TauriProjectFiles.buildRS(), to: tauriDir.appendingPathComponent("build.rs"))
        try write(TauriProjectFiles.tauriConfJSON(appName: request.name, bundleID: request.bundleID, version: request.version), to: tauriDir.appendingPathComponent("tauri.conf.json"))
        try write(TauriProjectFiles.capabilityJSON(devicePluginIDs: devicePluginIDs), to: tauriDir.appendingPathComponent("capabilities/default.json"))
        try write(TauriProjectFiles.libRS(appName: request.name, devicePluginIDs: devicePluginIDs), to: tauriDir.appendingPathComponent("src/lib.rs"))
        // Only the selected plugins get a Rust module in src/plugins/.
        for (path, contents) in TauriProjectFiles.pluginFiles(devicePluginIDs: devicePluginIDs) {
            try write(contents, to: tauriDir.appendingPathComponent(path))
        }
        try write("/target\n", to: tauriDir.appendingPathComponent(".gitignore"))
        // Tauri's build embeds an app icon; reuse the app's own 1024×1024 icon
        // converted to RGBA, which is what Tauri's bundler requires.
        if let iconPNG, !iconPNG.isEmpty, let rgba = AppIconGenerator.rgbaPNG(from: iconPNG) {
            let iconURL = tauriDir.appendingPathComponent("icons/icon.png")
            try fm.createDirectory(at: iconURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try rgba.write(to: iconURL, options: .atomic)
        }
        let distDir = appFolder.appendingPathComponent("dist", isDirectory: true)
        for file in webFiles {
            let relative = file.path.hasPrefix("dist/") ? String(file.path.dropFirst("dist/".count)) : file.path
            try write(file.contents, to: distDir.appendingPathComponent(relative))
        }
        log("Tauri: wrote src-tauri/ (Cargo.toml, build.rs, tauri.conf.json, capabilities, Rust core) and dist/ frontend.\n")
    }

    /// Frontend folder reference for the generated Xcode project.
    static func tauriResourceSourceLines(appName: String, baseIndent: String) -> [String] {
        [
            "\(baseIndent)- path: \(appName)/dist",
            "\(baseIndent)  type: folder",
            "\(baseIndent)  buildPhase: resources"
        ]
    }

    // MARK: Capacitor project files
    static func packageJSON(request: NewProjectRequest, devicePluginIDs: [String], iphoneDuo: Bool = false) -> String {
        let selected = FrameworkSupport.normalizedDevicePluginIDs(devicePluginIDs, frameworkID: FrameworkSupport.capacitorID)
        var deps: [(String, String)] = [
            ("@capacitor/core", FrameworkSupport.capacitorCoreVersion),
            ("@capacitor/ios", FrameworkSupport.capacitorCoreVersion)
        ]
        for id in selected {
            guard let p = FrameworkCatalog.devicePlugin(frameworkID: FrameworkSupport.capacitorID, devicePluginID: id),
                  let npm = p.npmPackage else { continue }
            deps.append((npm, FrameworkSupport.capacitorPluginVersion))
        }
        if iphoneDuo {
            deps.append((FrameworkSupport.capacitorFoldablePackage, FrameworkSupport.capacitorFoldableVersion))
        }
        deps.sort { $0.0 < $1.0 }
        let depLines = deps.map { "    \"\($0.0)\": \"\($0.1)\"" }.joined(separator: ",\n")
        let packageName = request.name.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "-" }
        return """
        {
          "name": "\(packageName.isEmpty ? "ios-app" : packageName)",
          "private": true,
          "version": "\(request.version)",
          "scripts": {
            "sync": "cap sync ios"
          },
          "dependencies": {
        \(depLines)
          },
          "devDependencies": {
            "@capacitor/cli": "\(FrameworkSupport.capacitorCLIVersion)"
          }
        }
        """
        + "\n"
    }

    static func capacitorConfigJSON(request: NewProjectRequest) -> String {
        """
        {
          "appId": "\(request.bundleID)",
          "appName": "\(jsonEscaped(request.name))",
          "webDir": "\(request.name)/www",
          "zoomEnabled": false,
          "ios": {
            "contentInset": "never",
            "zoomEnabled": false
          }
        }
        """
        + "\n"
    }

    static func capacitorPackageSwift(request: NewProjectRequest, devicePluginIDs: [String]) -> String {
        let iosMajor = 16
        return """
        // swift-tools-version: 5.9
        import PackageDescription

        // Managed by `npx cap sync ios`; this initial manifest is replaced during the
        // first framework preparation. Do not edit by hand.
        let package = Package(
            name: "CapApp-SPM",
            platforms: [.iOS(.v\(iosMajor))],
            products: [
                .library(
                    name: "CapApp-SPM",
                    targets: ["CapApp-SPM"])
            ],
            dependencies: [
                .package(name: "capacitor-ios", path: "symlinks/capacitor-ios")
            ],
            targets: [
                .target(
                    name: "CapApp-SPM",
                    dependencies: [
                        .product(name: "Capacitor", package: "capacitor-ios")
                    ])
            ]
        )
        """
        + "\n"
    }

    static func capacitorLaunchStoryboard() -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <document type="com.apple.InterfaceBuilder3.CocoaTouch.Storyboard.XIB" version="3.0" toolsVersion="22505" targetRuntime="iOS.CocoaTouch" propertyAccessControl="none" useAutolayout="YES" launchScreen="YES" useTraitCollections="YES" useSafeAreas="YES" colorMatched="YES" initialViewController="01J-lp-oVM">
            <device id="retina6_12" orientation="portrait" appearance="light"/>
            <dependencies>
                <deployment identifier="iOS"/>
                <plugIn identifier="com.apple.InterfaceBuilder.IBCocoaTouchPlugin" version="22504"/>
                <capability name="Safe area layout guides" minToolsVersion="9.0"/>
                <capability name="documents saved in the Xcode 8 format" minToolsVersion="8.0"/>
            </dependencies>
            <scenes>
                <scene sceneID="EHf-IW-A2E">
                    <objects>
                        <viewController id="01J-lp-oVM" sceneMemberID="viewController">
                            <view key="view" contentMode="scaleToFill" id="Ze5-6b-2t3">
                                <rect key="frame" x="0.0" y="0.0" width="393" height="852"/>
                                <autoresizingMask key="autoresizingMask" widthSizable="YES" heightSizable="YES"/>
                                <viewLayoutGuide key="safeArea" id="6Tk-OE-BBY"/>
                                <color key="backgroundColor" systemColor="systemBackgroundColor"/>
                            </view>
                        </viewController>
                        <placeholder placeholderIdentifier="IBFirstResponder" id="iYj-Kq-Ea1" userLabel="First Responder" sceneMemberID="firstResponder"/>
                    </objects>
                    <point key="canvasLocation" x="53" y="375"/>
                </scene>
            </scenes>
        </document>
        """
        + "\n"
    }

    static func capacitorConfigXML() -> String {
        """
        <?xml version='1.0' encoding='utf-8'?>
        <widget version="1.0.0" xmlns="http://www.w3.org/ns/widgets" xmlns:cdv="http://cordova.apache.org/ns/1.0">
        </widget>
        """
        + "\n"
    }

    static func capacitorPBXStub(minimum: String) -> String {
        _ = minimum
        return """
        // !$*UTF8*$!
        // Minimal marker read by `npx cap sync ios` to determine the Swift package platform.
        // Keep 16.0 so its generated Package.swift uses .iOS(.v16), valid with swift-tools-version 5.9.
        // The real Xcode project is generated by XcodeGen at the project root.
        {
            objects = {};
            buildSettings = {
                IPHONEOS_DEPLOYMENT_TARGET = 16.0;
            };
        }
        """
        + "\n"
    }

    /// Writes package.json, capacitor.config.json, the `ios/App` layout expected
    /// by `npx cap sync ios`, the stub project marker and initial CapApp-SPM
    /// package. The real web assets are copied to ios/App/App/public here so
    /// XcodeGen can reference them immediately, then refreshed by cap sync.
    static func writeCapacitorProjectFiles(folder: URL, request: NewProjectRequest, devicePluginIDs: [String], iphoneDuo: Bool = false, webFiles: [StarterFile], log: (String) -> Void = { _ in }) throws {
        let fm = FileManager.default
        func write(_ text: String, to url: URL) throws {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        try write(packageJSON(request: request, devicePluginIDs: devicePluginIDs, iphoneDuo: iphoneDuo), to: folder.appendingPathComponent("package.json"))
        let config = capacitorConfigJSON(request: request)
        try write(config, to: folder.appendingPathComponent("capacitor.config.json"))
        let iosApp = folder.appendingPathComponent("ios/App", isDirectory: true)
        let appDir = iosApp.appendingPathComponent("App", isDirectory: true)
        let publicDir = appDir.appendingPathComponent("public", isDirectory: true)
        try write(config, to: appDir.appendingPathComponent("capacitor.config.json"))
        try write(capacitorConfigXML(), to: appDir.appendingPathComponent("config.xml"))
        try write(capacitorLaunchStoryboard(), to: appDir.appendingPathComponent("Base.lproj/LaunchScreen.storyboard"))
        try write("""
        {
          "info" : {
            "author" : "xcode",
            "version" : 1
          }
        }
        """, to: appDir.appendingPathComponent("Assets.xcassets/Contents.json"))
        for file in webFiles {
            let relative = file.path.hasPrefix("www/") ? String(file.path.dropFirst("www/".count)) : file.path
            try write(file.contents, to: publicDir.appendingPathComponent(relative))
        }
        // Asset catalog placeholder referenced by the Capacitor app target (generated by cap sync/materialized empty).
        try write(capacitorPBXStub(minimum: request.minimum), to: iosApp.appendingPathComponent("App.xcodeproj/project.pbxproj"))
        let spmDir = iosApp.appendingPathComponent("CapApp-SPM", isDirectory: true)
        try write(capacitorPackageSwift(request: request, devicePluginIDs: devicePluginIDs), to: spmDir.appendingPathComponent("Package.swift"))
        try write("public enum CapAppSPM {}\n", to: spmDir.appendingPathComponent("Sources/CapApp-SPM/CapApp-SPM.swift"))
        try write("# CapApp-SPM\n\nManaged by `npx cap sync ios`. Do not edit Package.swift by hand.\n", to: spmDir.appendingPathComponent("README.md"))
        try write("/Package.resolved\n.swiftpm/\n", to: spmDir.appendingPathComponent(".gitignore"))
        log("Capacitor: wrote package.json, capacitor.config.json, www/ and ios/App Capacitor layout.\n")
    }

    // MARK: Project.yml helpers

    static func capacitorPackagesBlock(existing: [String]) -> [String] {
        let entry = ["  CapApp-SPM:", "    path: ios/App/CapApp-SPM"]
        if existing.isEmpty { return ["packages:"] + entry }
        var lines = existing
        if let index = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "packages:" }) {
            lines.insert(contentsOf: entry, at: index + 1)
            return lines
        }
        return lines + ["packages:"] + entry
    }

    static func capacitorDependencyLines() -> [String] {
        ["      - package: CapApp-SPM", "        product: CapApp-SPM"]
    }

    static func webviewResourceSourceLines(appName: String, baseIndent: String) -> [String] {
        [
            "\(baseIndent)- path: \(appName)/www",
            "\(baseIndent)  type: folder",
            "\(baseIndent)  buildPhase: resources"
        ]
    }

    static func capacitorResourceSourceLines(baseIndent: String) -> [String] {
        [
            "\(baseIndent)- path: ios/App/App/public",
            "\(baseIndent)  type: folder",
            "\(baseIndent)  buildPhase: resources",
            "\(baseIndent)- path: ios/App/App/Assets.xcassets",
            "\(baseIndent)- path: ios/App/App/Base.lproj/LaunchScreen.storyboard",
            "\(baseIndent)- path: ios/App/App/capacitor.config.json",
            "\(baseIndent)- path: ios/App/App/config.xml"
        ]
    }

    // MARK: iPhone Duo foldable support (capacitor-foldable)

    /// CSS for iPhone Duo / foldable layouts driven by @erkamyaman/capacitor-foldable.
    /// `www/foldable.js` sets the fold classes and CSS variables; the flat layout
    /// stays first and these rules refine it only while a fold is reported.
    static func iphoneDuoFoldableCSS() -> String {
        #"""
        /* iPhone Duo foldable layout support (generated by iOS Build Assistant).
           @erkamyaman/capacitor-foldable reports the fold as classes and variables on <html>:
           .fold-vertical / .fold-horizontal, --fold-left, --fold-top, --fold-width,
           --fold-height, --fold-margin-*, .vertical-bars-leading / -trailing, .folding.
           Write the flat layout first; these rules refine it only when a fold is reported. */
        html.fold-aware {
          --duo-gutter: max(12px, var(--fold-width, 0px));
          --duo-safe-top: env(safe-area-inset-top);
          --duo-safe-right: env(safe-area-inset-right);
          --duo-safe-bottom: env(safe-area-inset-bottom);
          --duo-safe-left: env(safe-area-inset-left);
          -webkit-text-size-adjust: 100%;
          text-size-adjust: 100%;
        }

        .fold-aware .duo-layout > * {
          min-width: 0;
        }

        /* Vertical crease (landscape on iPhone Duo): split exactly on --fold-left,
           never on 50%, and keep the system keep-clear band as the middle track. */
        .fold-aware.fold-vertical body {
          overflow: hidden;
        }
        .fold-aware.fold-vertical .duo-layout {
          position: fixed;
          inset: 0;
          display: grid;
          grid-template-columns: var(--fold-left) max(12px, var(--fold-width, 0px)) minmax(0, 1fr);
          column-gap: 0;
          row-gap: 0;
          align-items: stretch;
          max-width: none;
          margin: 0;
          padding: 0;
          overflow: auto;
        }
        .fold-aware.fold-vertical .duo-layout > * {
          margin: 0;
          padding: calc(var(--duo-safe-top) + 16px) 16px calc(var(--duo-safe-bottom) + 16px);
          overflow-y: auto;
          min-height: 0;
          box-sizing: border-box;
          border: 0;
        }
        .fold-aware.fold-vertical .duo-layout > :nth-child(odd) {
          grid-column: 1;
          padding-left: calc(var(--duo-safe-left) + 16px);
        }
        .fold-aware.fold-vertical .duo-layout > :nth-child(even) {
          grid-column: 3;
          padding-right: calc(var(--duo-safe-right) + 16px);
        }
        .fold-aware.fold-vertical .duo-layout > .foot {
          display: none;
        }

        /* Horizontal crease (upright): keep content above and below the band. */
        .fold-aware.fold-horizontal body {
          overflow: hidden;
        }
        .fold-aware.fold-horizontal .duo-layout {
          position: fixed;
          inset: 0;
          display: grid;
          grid-template-rows: var(--fold-top) max(12px, var(--fold-height, 0px)) minmax(0, 1fr);
          row-gap: 0;
          max-width: none;
          margin: 0;
          padding: 0;
          overflow: auto;
        }
        .fold-aware.fold-horizontal .duo-layout > * {
          margin: 0;
          padding: calc(var(--duo-safe-top) + 16px) calc(var(--duo-safe-right) + 16px) calc(var(--duo-safe-bottom) + 16px) calc(var(--duo-safe-left) + 16px);
          overflow-y: auto;
          min-height: 0;
          box-sizing: border-box;
        }
        .fold-aware.fold-horizontal .duo-layout > :first-child { grid-row: 1; }
        .fold-aware.fold-horizontal .duo-layout > :nth-child(2) { grid-row: 3; }
        .fold-aware.fold-horizontal .duo-layout > .foot { display: none; }

        /* Where the system put native bars: keep app controls reachable beside them. */
        .fold-aware.vertical-bars-leading body { padding-left: env(safe-area-inset-left); }
        .fold-aware.vertical-bars-trailing body { padding-right: env(safe-area-inset-right); }
        .fold-aware .vertical-bar-safe {
          padding-inline-start: env(safe-area-inset-left);
          padding-inline-end: env(safe-area-inset-right);
        }

        /* Posture classes set by www/foldable.js from getFoldState().posture. */
        .fold-aware.tabletop .duo-layout { align-content: start; }
        .fold-aware.book .duo-layout { align-items: stretch; }

        /* Pause CSS animations while the hinge is moving. */
        .fold-aware.folding * {
          animation-play-state: paused !important;
        }

        /* Keep touch targets comfortable beside the crease (44 pt minimum). */
        .fold-aware button,
        .fold-aware [role="button"],
        .fold-aware a.primary,
        .fold-aware input,
        .fold-aware select {
          min-height: 44px;
        }

        .fold-status {
          margin: 4px 0 0;
          font-size: 0.75rem;
          opacity: 0.75;
          font-variant-numeric: tabular-nums;
        }

        @media (prefers-reduced-motion: reduce) {
          .fold-aware * { animation: none !important; transition: none !important; }
        }

        /* RTL: mirror the physical left/right fold panes. */
        [dir="rtl"] .fold-aware.fold-vertical .duo-layout > :nth-child(odd) { grid-column: 3; }
        [dir="rtl"] .fold-aware.fold-vertical .duo-layout > :nth-child(even) { grid-column: 1; }
        """#
    }

    /// JavaScript bridge to @erkamyaman/capacitor-foldable for the bundled www/
    /// app (no bundler required). It calls Capacitor.Plugins.Foldable and sets the
    /// CSS variables/classes used by foldable.css following the plugin's hard
    /// rules: split on --fold-left/--fold-top, never 50%; treat --fold-width as
    /// the keep-clear band; handle both orientations; do not poll on a timer.
    static func iphoneDuoFoldableJS() -> String {
        #"""
        /* iPhone Duo foldable support (generated by iOS Build Assistant).
           Uses @erkamyaman/capacitor-foldable via Capacitor.Plugins.Foldable. */
        (function () {
          "use strict";
          var root = document.documentElement;
          var statusEl = document.getElementById("fold-status");
          var plugin = null;
          var lastFold = null;
          var lastPlacement = null;
          var lastAngle = null;
          var refreshScheduled = 0;

          function findPlugin() {
            if (plugin) return plugin;
            var cap = window.Capacitor;
            if (cap && cap.Plugins && cap.Plugins.Foldable) {
              plugin = cap.Plugins.Foldable;
              return plugin;
            }
            return null;
          }

          function px(value) {
            var number = Number(value);
            return Number.isFinite(number) ? Math.round(number) + "px" : "0px";
          }

          function removeFoldVariables() {
            ["--fold-left", "--fold-top", "--fold-width", "--fold-height",
             "--fold-margin-top", "--fold-margin-right", "--fold-margin-bottom", "--fold-margin-left",
             "--vertical-tab-bar-bottom"].forEach(function (name) {
              root.style.removeProperty(name);
            });
          }

          function setStatus(text) {
            if (statusEl) statusEl.textContent = text;
          }

          function clipRect(rect, viewportWidth, viewportHeight) {
            var left = Math.min(Math.max(Number(rect.x) || 0, 0), viewportWidth);
            var top = Math.min(Math.max(Number(rect.y) || 0, 0), viewportHeight);
            var right = Math.max(Math.min((Number(rect.x) || 0) + (Number(rect.width) || 0), viewportWidth), left);
            var bottom = Math.max(Math.min((Number(rect.y) || 0) + (Number(rect.height) || 0), viewportHeight), top);
            return { x: left, y: top, width: right - left, height: bottom - top };
          }

          function applyFold(state) {
            lastFold = state || null;
            removeFoldVariables();
            root.classList.remove("fold-vertical", "fold-horizontal", "tabletop", "book", "flat");
            var posture = (state && state.posture) ? state.posture : "flat";
            root.dataset.posture = posture;
            if (posture === "tabletop") root.classList.add("tabletop");
            else if (posture === "book") root.classList.add("book");
            else root.classList.add("flat");

            var bounds = state && state.hingeBounds;
            var outer = state && state.activeDisplay === "outer";
            if (bounds && !outer) {
              var rect = clipRect(bounds, window.innerWidth, window.innerHeight);
              if (rect.width > 0 && rect.height > 0) {
                var vertical = state.hingeOrientation !== "horizontal";
                root.classList.add(vertical ? "fold-vertical" : "fold-horizontal");
                root.style.setProperty("--fold-left", px(rect.x));
                root.style.setProperty("--fold-top", px(rect.y));
                root.style.setProperty("--fold-width", px(rect.width));
                root.style.setProperty("--fold-height", px(rect.height));
                var margins = state.hingeMargins || {};
                root.style.setProperty("--fold-margin-top", px(margins.top));
                root.style.setProperty("--fold-margin-right", px(margins.right));
                root.style.setProperty("--fold-margin-bottom", px(margins.bottom));
                root.style.setProperty("--fold-margin-left", px(margins.left));
              }
            }
            updateStatus();
          }

          function applyBars(placement) {
            lastPlacement = placement || null;
            root.classList.remove("vertical-bars-leading", "vertical-bars-trailing");
            var edge = placement && placement.verticalBarEdge;
            if (edge === "leading") root.classList.add("vertical-bars-leading");
            if (edge === "trailing") root.classList.add("vertical-bars-trailing");
            var inset = placement && Number(placement.inset) > 0 ? Number(placement.inset) : 0;
            if (inset > 0) root.style.setProperty("--vertical-tab-bar-bottom", px(inset));
            else root.style.removeProperty("--vertical-tab-bar-bottom");
            updateStatus();
          }

          function applySize(size) {
            if (!size) return;
            root.dataset.sizeHorizontal = size.horizontal || "";
            root.dataset.sizeVertical = size.vertical || "";
            root.dataset.widthClass = size.widthClass || "";
            root.dataset.heightClass = size.heightClass || "";
          }

          function updateStatus() {
            if (!statusEl) return;
            if (!findPlugin()) {
              setStatus("Foldable plugin not available in this preview.");
              return;
            }
            var parts = [];
            if (lastFold) {
              var posture = lastFold.posture || "flat";
              parts.push("Fold: " + posture);
              if (lastFold.activeDisplay) parts.push(lastFold.activeDisplay + " display");
            }
            if (lastAngle !== null && typeof lastAngle === "number") parts.push(Math.round(lastAngle) + "°");
            if (lastPlacement && lastPlacement.verticalBarEdge) parts.push("bars " + lastPlacement.verticalBarEdge);
            setStatus(parts.length ? parts.join(" · ") : "Foldable ready — open on iPhone Duo.");
          }

          function refresh() {
            var foldable = findPlugin();
            if (!foldable) {
              updateStatus();
              return;
            }
            var calls = [];
            if (foldable.getFoldState) calls.push(Promise.resolve(foldable.getFoldState()).then(applyFold).catch(function () {}));
            if (foldable.getBarPlacement) calls.push(Promise.resolve(foldable.getBarPlacement()).then(applyBars).catch(function () {}));
            if (foldable.getHingeAngle) calls.push(Promise.resolve(foldable.getHingeAngle()).then(function (result) {
              lastAngle = result && typeof result.angle === "number" ? result.angle : null;
              updateStatus();
            }).catch(function () {}));
            if (foldable.getSizeClass) calls.push(Promise.resolve(foldable.getSizeClass()).then(applySize).catch(function () {}));
            if (!calls.length) updateStatus();
          }

          function scheduleRefresh() {
            if (refreshScheduled) return;
            refreshScheduled = window.setTimeout(function () {
              refreshScheduled = 0;
              refresh();
            }, 60);
          }

          function registerListeners(foldable) {
            if (!foldable || !foldable.addListener) return;
            function listen(event, handler) {
              try {
                var handle = foldable.addListener(event, handler);
                if (handle && handle.catch) handle.catch(function () {});
              } catch (error) { /* listener unavailable */ }
            }
            listen("foldStateChange", function (state) {
              applyFold(state);
              window.setTimeout(refresh, 120);
            });
            listen("layoutChange", function () { scheduleRefresh(); });
            listen("barPlacementChange", function (placement) { applyBars(placement); });
            listen("hingeAngleChange", function (result) {
              lastAngle = result && typeof result.angle === "number" ? result.angle : null;
              updateStatus();
            });
            listen("sizeClassChange", function (size) { applySize(size); });
            listen("foldingChange", function (result) {
              root.classList.toggle("folding", Boolean(result && (result.folding || result.isFolding)));
            });
          }

          function start() {
            root.classList.add("fold-aware");
            var attempts = 0;
            function waitForPlugin() {
              var foldable = findPlugin();
              if (foldable || attempts >= 40) {
                if (foldable) {
                  registerListeners(foldable);
                  refresh();
                  window.setTimeout(refresh, 320);
                  window.setTimeout(refresh, 1200);
                } else {
                  updateStatus();
                }
                return;
              }
              attempts += 1;
              window.setTimeout(waitForPlugin, 50);
            }
            waitForPlugin();
          }

          window.addEventListener("resize", scheduleRefresh);
          window.addEventListener("orientationchange", scheduleRefresh);
          window.addEventListener("pageshow", function () { window.setTimeout(refresh, 200); });
          document.addEventListener("visibilitychange", function () {
            if (document.visibilityState === "visible") window.setTimeout(refresh, 200);
          });
          if (window.visualViewport && window.visualViewport.addEventListener) {
            window.visualViewport.addEventListener("resize", scheduleRefresh);
          }
          document.addEventListener("deviceready", scheduleRefresh);
          window.iPhoneDuo = {
            get foldable() { return findPlugin(); },
            refresh: refresh
          };
          start();
        })();
        """#
    }

    /// Rewrites the thin Capacitor bridge view when iPhone Duo support is toggled
    /// for an existing project.
    @discardableResult
    static func updateCapacitorBridgeForIPhoneDuo(in folder: URL, appName: String, iphoneDuo: Bool) -> Bool {
        let candidates = [
            folder.appendingPathComponent("\(appName)/App/CapacitorBridgeView.swift"),
            folder.appendingPathComponent("App/CapacitorBridgeView.swift")
        ]
        guard let target = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }) else { return false }
        do {
            try capacitorBridgeViewSource(iphoneDuo: iphoneDuo).write(to: target, atomically: true, encoding: .utf8)
            return true
        } catch { return false }
    }

    private static func htmlEscaped(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func jsonEscaped(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }
}
