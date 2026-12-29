import SwiftUI

/// Framework-aware text and layout for the New Project / Edit with AI preview,
/// header, file tree, review step and AI hints. Keeps SwiftUI, Vanilla WebView,
/// Capacitor 9, Tauri v2 and Godot 4 consistent instead of showing SwiftUI-only
/// wording when a framework plugin is selected.
struct FrameworkPreviewSummary {
    let frameworkID: String?
    let plugin: FrameworkPlugin?
    let appName: String
    let usingAI: Bool

    init(frameworkID: String?, appName: String, usingAI: Bool) {
        self.frameworkID = FrameworkCatalog.plugin(id: frameworkID)?.id
        self.plugin = FrameworkCatalog.plugin(id: frameworkID)
        self.appName = appName
        self.usingAI = usingAI
    }

    /// "SwiftUI" for native projects or the plugin's compact badge title.
    var shortName: String { plugin?.badgeTitle ?? "SwiftUI" }

    var iconName: String { plugin?.iconName ?? "swift" }

    var isGodot: Bool { plugin.map { FrameworkSupport.isGodot($0.id) } ?? false }

    var isWebFramework: Bool { plugin?.isWebFramework ?? false }

    /// Human description of what kind of project is created.
    var appKind: String {
        guard let plugin else { return "SwiftUI app" }
        if FrameworkSupport.isGodot(plugin.id) { return "Godot 4 game" }
        return "\(plugin.badgeTitle) app"
    }

    var headerSubtitle: String {
        "Create a \(appKind) and an Xcode project without opening Xcode."
    }

    var starterBadge: String { "\(shortName) starter" }

    var builtWith: String { "Built with \(shortName)" }

    var previewFactText: String {
        if usingAI {
            if isGodot { return "AI multi-file Godot 4 game" }
            if isWebFramework { return "AI multi-file \(shortName) app" }
            return "AI multi-file SwiftUI app"
        }
        return starterBadge
    }

    /// Web content root (www/ for WebView/Capacitor, dist/ for Tauri, godot/ for Godot).
    var contentRoot: String { FrameworkSupport.webRoot(for: frameworkID) }

    /// One-line description under the prompt and in the AI provider detail.
    var aiDetail: String {
        if plugin == nil {
            return "The agent will write App/ContentView plus separate Models, Views, Components and Store files using modern iOS 18 SwiftUI."
        }
        if isGodot {
            return "The agent will write GDScript 2.0 scripts (.gd), scenes (.tscn), resources (.tres) and assets inside godot/; the thin Swift host files stay unchanged."
        }
        return "The agent will write the app in \(contentRoot)/ (HTML, CSS and JavaScript) and use only the checked native device plugins."
    }

    /// Prompt field placeholder.
    var promptPlaceholder: String {
        "Describe the app you want. The coding agent creates a multi-file \(appKind) from this prompt; leave empty for a plain starter."
    }

    /// Hint shown below the Files to create tree when AI is used (or for a framework starter).
    var agentOutputNote: String {
        if plugin == nil {
            return "The agent will replace App/ContentView.swift and write more Swift files into Models/, Views/, Components/ and Store/."
        }
        if isGodot {
            return "The agent will write GDScript 2.0 (.gd), scenes (.tscn), resources (.tres) and assets inside godot/; the thin Swift host files stay unchanged."
        }
        return "The agent will write the app in \(contentRoot)/ (index.html, styles.css, app.js and more) and use only the checked native device plugins."
    }

    /// What a plain (no-AI) starter contains — used in the preview note and review step.
    var starterSummary: String {
        guard let plugin else {
            return "A clean SwiftUI starter is created with App, Models, Views, Components, Store and Resources folders."
        }
        if FrameworkSupport.isGodot(plugin.id) {
            return "A clean Godot 4 starter is created with godot/project.godot, godot/export_presets.cfg, godot/scenes/Main.tscn and godot/scripts/Main.gd."
        }
        return "A clean \(plugin.badgeTitle) starter is created with a thin Swift bridge and \(contentRoot)/ (index.html, styles.css, app.js)."
    }

    /// Review step 1 (usingAI aware).
    func reviewNextStepDetail(providerName: String, modelName: String) -> String {
        if usingAI {
            return "\(providerName) · \(modelName) creates the \(shortName) files from your prompt. Files are validated before saving."
        }
        return starterSummary
    }

    var reviewAIValue: String {
        usingAI ? "" : "\(shortName) starter (no AI prompt)"
    }

    var creationFooter: String {
        let action = usingAI ? "Create with AI" : "Create Project"
        return "Press \(action) to create the folder, write the \(shortName) files and generate \(appName).xcodeproj. Use Back to change anything."
    }

    var createButtonHelp: String {
        if usingAI {
            return "Ask the coding agent to create the app, validate the \(shortName) files and generate the Xcode project"
        }
        return "Create the \(shortName) starter and generate the Xcode project"
    }

    var adaptAIWriterNote: String {
        plugin == nil ? "Only the new or changed Swift files are returned and written; the existing app concept and features stay intact." : "Only the new or changed \(shortName) files are returned and written; the existing app concept and features stay intact."
    }

    var adaptSafetyNote: String {
        if plugin == nil {
            return "Only new or changed Swift files are written. Overwritten files and the old icon are backed up under .iosbuildassistant-backups/<timestamp>/; XcodeGen refreshes the project or the change is rolled back."
        }
        return "Only new or changed \(shortName) files are written. Overwritten files and the old icon are backed up under .iosbuildassistant-backups/<timestamp>/; XcodeGen refreshes the project or the change is rolled back."
    }

    func adaptedFileCountLabel(_ count: Int) -> String {
        "\(count) \(shortName) file\(count == 1 ? "" : "s")"
    }

    /// Files the scaffold writes for this framework, for the Files to create tree.
    var fileTree: String {
        let name = appName
        guard let plugin else {
            return """
            \(name)/
            ├── project.yml
            ├── .gitignore
            └── \(name)/
                ├── App/
                │   ├── \(name)App.swift
                │   └── ContentView.swift
                ├── Models/
                ├── Views/
                ├── Components/
                ├── Store/
                └── Resources/
                    └── Assets.xcassets/
            """
        }
        switch plugin.id {
        case FrameworkSupport.webviewID:
            return """
            \(name)/
            ├── project.yml
            ├── .gitignore
            └── \(name)/
                ├── App/
                │   ├── \(name)App.swift
                │   ├── ContentView.swift
                │   └── WebViewBridge.swift
                ├── www/
                │   ├── index.html
                │   ├── styles.css
                │   └── app.js
                └── Resources/
                    └── Assets.xcassets/
            """
        case FrameworkSupport.capacitorID:
            return """
            \(name)/
            ├── project.yml
            ├── .gitignore
            ├── package.json
            ├── capacitor.config.json
            ├── ios/App/App/capacitor.config.json
            └── \(name)/
                ├── App/
                │   ├── \(name)App.swift
                │   ├── ContentView.swift
                │   └── CapacitorBridgeView.swift
                ├── www/
                │   ├── index.html
                │   ├── styles.css
                │   └── app.js
                └── Resources/
                    └── Assets.xcassets/
            """
        case FrameworkSupport.tauriID:
            return """
            \(name)/
            ├── project.yml
            ├── .gitignore
            └── \(name)/
                ├── App/
                │   ├── \(name)App.swift
                │   ├── ContentView.swift
                │   └── TauriBridgeView.swift
                ├── dist/
                │   ├── index.html
                │   ├── styles.css
                │   └── app.js
                ├── src-tauri/
                │   ├── Cargo.toml
                │   ├── build.rs
                │   ├── tauri.conf.json
                │   ├── capabilities/default.json
                │   └── src/lib.rs
                └── Resources/
                    └── Assets.xcassets/
            """
        case FrameworkSupport.godotID:
            return """
            \(name)/
            ├── project.yml
            ├── .gitignore
            └── \(name)/
                ├── App/
                │   ├── \(name)App.swift
                │   └── ContentView.swift
                ├── godot/
                │   ├── project.godot
                │   ├── export_presets.cfg
                │   ├── icon.svg
                │   ├── scenes/
                │   │   └── Main.tscn
                │   └── scripts/
                │       └── Main.gd
                └── Resources/
                    └── Assets.xcassets/
            """
        default:
            return """
            \(name)/
            ├── project.yml
            ├── .gitignore
            └── \(name)/
                ├── App/
                │   ├── \(name)App.swift
                │   └── ContentView.swift
                ├── \(FrameworkSupport.webRoot(for: plugin.id))/
                └── Resources/
                    └── Assets.xcassets/
            """
        }
    }

    /// SF Symbol for a source file row in the preview.
    static func fileIconName(forPath path: String) -> String {
        switch (path as NSString).pathExtension.lowercased() {
        case "swift": return "swift"
        case "gd": return "gamecontroller.fill"
        case "tscn", "tres": return "square.stack.3d.up"
        case "godot", "cfg": return "gearshape"
        case "html": return "globe"
        case "css": return "paintbrush"
        case "js", "json": return "curlybraces"
        case "rs", "toml": return "shippingbox"
        case "svg", "png", "jpg": return "photo"
        default: return "doc.text"
        }
    }

    /// Adapts a SwiftUI quick-start idea for the selected framework so chips
    /// stay meaningful for WebView, Capacitor, Tauri and Godot projects.
    static func adaptedStarterPrompt(_ idea: String, frameworkID: String?) -> String {
        guard let plugin = FrameworkCatalog.plugin(id: frameworkID) else { return idea }
        if FrameworkSupport.isGodot(plugin.id) { return GodotExample.prompt }
        let root = FrameworkSupport.webRoot(for: plugin.id)
        var text = idea
            .replacingOccurrences(of: "modern SwiftUI design", with: "modern web design")
            .replacingOccurrences(of: "SwiftUI design", with: "web design")
            .replacingOccurrences(of: "SwiftUI", with: "responsive web UI")
        if plugin.id == FrameworkSupport.tauriID {
            text += " Build the UI in dist/ with HTML, CSS and JavaScript and use Rust in src-tauri/ only for the checked native device plugins."
        } else {
            text += " Build the UI in \(root)/ with HTML, CSS and JavaScript and use only the checked native device plugins."
        }
        return text
    }
}
