import Foundation

struct AgentFile: Codable, Equatable {
    let path: String
    let contents: String

    private enum CodingKeys: String, CodingKey {
        case path, contents, content
    }

    init(path: String, contents: String) {
        self.path = path
        self.contents = contents
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        path = try container.decode(String.self, forKey: .path)
        if let value = try container.decodeIfPresent(String.self, forKey: .contents) {
            contents = value
        } else {
            contents = try container.decode(String.self, forKey: .content)
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(path, forKey: .path)
        try container.encode(contents, forKey: .contents)
    }
}

private struct AgentDraft: Codable {
    let files: [AgentFile]
}

enum CodingAgent {
    private static let maxFiles = 16
    private static let maxTotalBytes = 200_000

    static func generate(
        request: NewProjectRequest,
        prompt: String,
        settings: AISettings,
        token: String,
        onOutput: (@MainActor (String) -> Void)? = nil
    ) async throws -> [AgentFile] {
        let trimmedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedPrompt.count >= 6 else {
            throw AgentError.invalidPrompt("Describe the app you want in a sentence or two.")
        }
        await onOutput?("Provider: \(settings.provider.rawValue) · model: \(settings.trimmedModel)")
        await onOutput?("Endpoint: \(settings.trimmedBaseURL)")
        await onOutput?("Prompt: \(trimmedPrompt.count) characters — requesting a multi-file SwiftUI app…")
        let client = AgentClient()
        var messages: [AgentMessage] = [
            AgentMessage(role: .system, content: systemPrompt(for: request)),
            AgentMessage(role: .user, content: "App idea:\n\(trimmedPrompt)"),
        ]
        var lastFailure = ""
        for attempt in 0..<2 {
            if attempt > 0 {
                await onOutput?("Retrying with a correction prompt (attempt 2 of 2)…")
            }
            let started = Date()
            let raw = try await client.complete(messages: messages, settings: settings, token: token)
            let elapsed = Date().timeIntervalSince(started)
            let sizeKB = Double(raw.utf8.count) / 1024.0
            await onOutput?(String(format: "Model responded — %.1f KB in %.1fs. Parsing and validating files…", sizeKB, elapsed))
            do {
                let files = try parseFiles(raw, appName: request.name)
                await onOutput?("Validated \(files.count) Swift files using the scaffold folders:")
                for file in files {
                    let lines = file.contents.split(separator: "\n", omittingEmptySubsequences: false).count
                    await onOutput?("  • \(file.path) — \(lines) lines")
                }
                return files
            } catch {
                lastFailure = error.localizedDescription
                await onOutput?("Response rejected: \(lastFailure)")
                guard attempt == 0 else { break }
                messages.append(AgentMessage(role: .assistant, content: String(raw.prefix(60_000))))
                messages.append(AgentMessage(role: .user, content: "That response could not be used: \(lastFailure)\nReturn only a valid JSON object with a \"files\" array of {\"path\":\"...\",\"contents\":\"...\"} objects. Fix the issue and do not include Markdown fences or commentary."))
            }
        }
        throw AgentError.invalidResponse("The model did not return usable app files. \(lastFailure)")
    }

    static func parseFiles(_ raw: String, appName: String) throws -> [AgentFile] {
        let cleaned = stripFences(raw)
        guard let start = cleaned.firstIndex(of: "{"), let end = cleaned.lastIndex(of: "}"), start < end else {
            throw AgentError.invalidResponse("The response did not contain a JSON object.")
        }
        let data = Data(cleaned[start...end].utf8)
        let draft: AgentDraft
        do {
            draft = try JSONDecoder().decode(AgentDraft.self, from: data)
        } catch {
            throw AgentError.invalidResponse("The response was not valid JSON in the expected shape.")
        }
        guard !draft.files.isEmpty else {
            throw AgentError.invalidResponse("The model returned no files.")
        }
        guard draft.files.count <= maxFiles else {
            throw AgentError.invalidResponse("The model returned more than \(maxFiles) files.")
        }
        guard draft.files.count >= 4 else {
            throw AgentError.invalidResponse("The model returned only \(draft.files.count) file(s); a real app needs App/ContentView plus separate model, view, component and/or store files.")
        }
        let folderPrefixes = ["Models/", "Views/", "Components/", "Store/"]
        var seen = Set<String>()
        var files: [AgentFile] = []
        var totalBytes = 0
        for file in draft.files {
            let path = file.path.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !path.isEmpty, !path.hasPrefix("/"), !path.hasPrefix("~"), !path.contains("\\") else {
                throw AgentError.invalidResponse("The model returned an unsafe file path: \(path).")
            }
            let components = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            guard components.count <= 4, components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
                throw AgentError.invalidResponse("The model returned an unsafe file path: \(path).")
            }
            guard path.hasSuffix(".swift") else {
                throw AgentError.invalidResponse("The model returned a non-Swift file: \(path).")
            }
            guard path != "App/\(appName)App.swift" else {
                throw AgentError.invalidResponse("The model must not replace App/\(appName)App.swift.")
            }
            guard seen.insert(path).inserted else {
                throw AgentError.invalidResponse("The model returned a duplicate file: \(path).")
            }
            let contents = file.contents
            guard !contents.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw AgentError.invalidResponse("The model returned an empty file: \(path).")
            }
            guard contents.range(of: #"@main\b"#, options: .regularExpression) == nil else {
                throw AgentError.invalidResponse("The model included a second @main entry point in \(path).")
            }
            totalBytes += contents.utf8.count
            guard totalBytes <= maxTotalBytes else {
                throw AgentError.invalidResponse("The generated source is too large.")
            }
            files.append(AgentFile(path: path, contents: contents))
        }
        guard let contentView = files.first(where: { $0.path == "App/ContentView.swift" }) else {
            throw AgentError.invalidResponse("The model did not return App/ContentView.swift.")
        }
        guard contentView.contents.range(of: #"\bstruct\s+ContentView\s*:\s*View\b"#, options: .regularExpression) != nil else {
            throw AgentError.invalidResponse("App/ContentView.swift must define struct ContentView: View.")
        }
        guard files.contains(where: { file in folderPrefixes.contains(where: { file.path.hasPrefix($0) }) }) else {
            throw AgentError.invalidResponse("The model did not use the scaffold folders (Models/, Views/, Components/, Store/).")
        }
        return files
    }

    private static func stripFences(_ raw: String) -> String {
        let lines = raw.components(separatedBy: .newlines)
        if let open = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("```") }),
           let close = lines[(open + 1)...].firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("```") }) {
            let block = lines[(open + 1)..<close].joined(separator: "\n")
            if block.contains("{") { return block }
        }
        return raw
    }

    private static func systemPrompt(for request: NewProjectRequest) -> String {
        """
        You are an expert SwiftUI engineer building a complete, modern iOS 18 app. Return only source files for the app; the app shell and Xcode project are supplied separately.

        Project:
        - App name: \(request.name)
        - Bundle ID: \(request.bundleID)
        - Minimum iOS: \(request.minimum)
        - Device support: \(request.devices.rawValue)

        Return ONLY one valid JSON object, with no Markdown fences and no commentary, in this exact shape:
        {"files":[{"path":"App/ContentView.swift","contents":"import SwiftUI\\n..."}]}

        The generated project already has this exact scaffold:
        <AppName>/
          App/<AppName>App.swift      (entry point — already provided, DO NOT include it)
          App/ContentView.swift       (root view — you replace this file)
          Models/                     (data types, enums, sample/empty-state data)
          Views/                      (one screen per file)
          Components/                 (reusable subviews, rows, cards, chips)
          Store/                      (an @Observable state holder if useful)
          Resources/Assets.xcassets/  (already provided; do not include assets)

        Structure — make this a real multi-file app that uses the scaffold folders, NOT one big ContentView:
        - App/ContentView.swift is required and must define `struct ContentView: View` with a `var body: some View`. Keep it as the root/navigation coordinator and compose the other files.
        - Return at least 5 Swift files (up to 12), using the scaffold folders as appropriate. For a typical app: App/ContentView.swift, Models/<Domain>.swift, Store/<Domain>Store.swift, Views/<Feature>View.swift, Components/<Thing>Row.swift — split into more files when the feature set is larger.
        - Put model types in Models/, screens in Views/, reusable subviews in Components/, and @Observable state holders in Store/. You may add a clearly named subfolder inside Views/ or Components/ for larger features (e.g. Views/Settings/PreferencesView.swift).
        - Split large views into small subviews in separate files so no single file holds the whole app.
        - Do NOT include `App/\(request.name)App.swift` and do NOT include any `@main` entry point; the app supplies the entry point.
        - Use paths relative to the app source root (the folder containing App/, Models/, Views/, Components/, Store/), no `..`, and only `.swift` files.

        Use the latest, clean code for iOS 18 and Swift 5 language mode:
        - Prefer modern SwiftUI: `@Observable` (with `import Observation`) for shared state, `@State` to own it and `@Bindable` for bindings, `NavigationStack` / `NavigationDestination` / `.sheet(item:)`, `.task`, `ContentUnavailableView`, `LazyVStack` / `LazyVGrid`, `Form` / `Section`, `LabeledContent`, `Chart` only if it clearly improves the app. Avoid deprecated `ObservableObject` / `@Published` (use `@Observable`), `NavigationView`, and legacy APIs where a modern equivalent exists.
        - Use `foregroundStyle`, `clipShape`, `containerRelativeFrame` or `GeometryReader` appropriately, and keep layout safe for small and large iPhone/iPad screens.
        - Use SwiftUI and Foundation (+ Observation) only. Do not use third-party packages, network requests, external assets, images or database files; use SF Symbols for icons.
        - Keep the app local and offline. Do not use permissions or services such as camera, photos, location, notifications, contacts, microphone, health, or Bluetooth.
        - Avoid unavailable APIs, placeholder TODOs, force unwraps and runtime crashes. Handle empty states and user input carefully.
        - Make the UI polished and genuinely useful: clear hierarchy, generous spacing, system colours/materials, rounded cards, accessible labels and sensible state.
        - Properly escape newlines and quotes so the entire response is valid JSON.
        """
    }
}
