import Foundation

enum AgentLessonScope: String, Codable, CaseIterable {
    case project
    case technology
    case global

    var displayName: String {
        switch self {
        case .project: return "Project"
        case .technology: return "Technology"
        case .global: return "Global"
        }
    }
}

enum AgentLessonSource: String, Codable {
    case prompt
    case convention
    case build
    case fix
    case manual

    var displayName: String {
        switch self {
        case .prompt: return "Task"
        case .convention: return "Convention"
        case .build: return "Build"
        case .fix: return "Fix"
        case .manual: return "Manual"
        }
    }
}

/// Deterministic Phase 1 memory card: a structured, local lesson captured from
/// a real AI session (checkpoint/apply), build result or compiler fix. Phase 1
/// does not call an LLM to summarize; facts are extracted from prompts, file
/// contents and build/fix outcomes, then recalled by project, tags and query.
struct AgentLesson: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var key: String
    var scope: AgentLessonScope
    var projectFolder: String
    var projectName: String
    var title: String
    var text: String
    var tags: [String]
    var source: AgentLessonSource
    var confidence: Double
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    var lastUsedAt: Date?
    var useCount: Int = 0
}

struct AgentLessonRecall {
    let lessons: [AgentLesson]
    let promptSection: String
    let logLine: String
}

/// SQLite-backed deterministic memory store (settings key
/// `agent.sessionLessons.v1`). All text is secret-redacted before saving; no
/// API keys or token values are stored here.
enum AgentLessonStore {
    static let storageKey = "agent.sessionLessons.v1"
    static let enabledKey = "agent.sessionMemory.enabled.v1"
    static let maxLessons = 200
    static let maxTextChars = 500

    static var isEnabled: Bool {
        get { SettingsDatabase.bool(forKey: enabledKey, default: true) }
        set {
            SettingsDatabase.set(newValue, forKey: enabledKey)
            DispatchQueue.main.async { NotificationCenter.default.post(name: .agentLessonsChanged, object: nil) }
        }
    }

    static func load() -> [AgentLesson] {
        guard let data = SettingsDatabase.data(forKey: storageKey) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return (try? decoder.decode([AgentLesson].self, from: data)) ?? []
    }

    static func save(_ lessons: [AgentLesson]) {
        var trimmed = lessons.sorted { $0.updatedAt > $1.updatedAt }
        if trimmed.count > maxLessons { trimmed = Array(trimmed.prefix(maxLessons)) }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        if let data = try? encoder.encode(trimmed) {
            SettingsDatabase.set(data, forKey: storageKey)
        }
        DispatchQueue.main.async { NotificationCenter.default.post(name: .agentLessonsChanged, object: nil) }
    }

    static func reset() {
        SettingsDatabase.remove(forKey: storageKey)
        DispatchQueue.main.async { NotificationCenter.default.post(name: .agentLessonsChanged, object: nil) }
    }

    static func delete(id: UUID) {
        var items = load()
        items.removeAll { $0.id == id }
        save(items)
    }

    static func clear(projectFolder: URL? = nil) {
        if let projectFolder {
            let path = projectFolder.standardizedFileURL.path
            save(load().filter { $0.projectFolder != path })
        } else {
            reset()
        }
    }

    private static func stableHash(_ value: String) -> String {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in value.lowercased().utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1_099_511_628_211
        }
        return String(hash, radix: 16)
    }

    private static func clean(_ text: String, max: Int = maxTextChars) -> String {
        let collapsed = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0.isWhitespace || $0.isNewline })
            .joined(separator: " ")
        let redacted = SecretRedactor.redactAppText(collapsed)
        return redacted.count > max ? String(redacted.prefix(max)) + "…" : redacted
    }

    @discardableResult
    static func upsert(
        key: String,
        scope: AgentLessonScope,
        projectFolder: URL?,
        projectName: String,
        title: String,
        text: String,
        tags: [String],
        source: AgentLessonSource,
        confidence: Double
    ) -> AgentLesson? {
        let cleanedTitle = clean(title, max: 160)
        let cleanedText = clean(text)
        guard !cleanedTitle.isEmpty, !cleanedText.isEmpty else { return nil }
        let folder = projectFolder?.standardizedFileURL.path ?? ""
        let cleanTags = Array(Set(tags.map { $0.lowercased() }.filter { !$0.isEmpty })).sorted()
        var items = load()
        let now = Date()
        if let index = items.firstIndex(where: { $0.key == key }) {
            items[index].scope = scope
            items[index].projectFolder = folder
            items[index].projectName = projectName
            items[index].title = cleanedTitle
            items[index].text = cleanedText
            items[index].tags = cleanTags
            items[index].source = source
            items[index].confidence = min(1.0, max(items[index].confidence, confidence) + 0.02)
            items[index].updatedAt = now
            let updated = items[index]
            save(items)
            return updated
        }
        let lesson = AgentLesson(
            key: key,
            scope: scope,
            projectFolder: folder,
            projectName: projectName,
            title: cleanedTitle,
            text: cleanedText,
            tags: cleanTags,
            source: source,
            confidence: max(0, min(1, confidence)),
            createdAt: now,
            updatedAt: now
        )
        items.append(lesson)
        save(items)
        return lesson
    }

    // MARK: - Deterministic capture

    private static func projectKey(_ folder: URL, _ suffix: String) -> String {
        "\(folder.standardizedFileURL.path)|\(suffix)"
    }

    private static func tags(forPrompt prompt: String, files: [String]) -> [String] {
        let lower = prompt.lowercased()
        var tags: [String] = []
        if lower.contains("test") || files.contains(where: { $0.contains("Tests/") }) { tags += ["tests", "swift-testing"] }
        if lower.contains("build") || lower.contains("error") || lower.contains("fix") { tags += ["build", "fix"] }
        if lower.contains("lottie") || files.contains(where: { $0.lowercased().contains("lottie") }) { tags += ["lottie"] }
        if lower.contains("translat") || lower.contains("localiz") || lower.contains("rtl") || lower.contains("language") { tags += ["localization", "ui"] }
        if lower.contains("theme") || lower.contains("dark") || lower.contains("ui") || lower.contains("design") { tags += ["swiftui", "ui", "theme"] }
        if lower.contains("icon") { tags += ["icon"] }
        if lower.contains("store") || lower.contains("model") || lower.contains("state") || lower.contains("database") { tags += ["architecture", "state"] }
        return tags
    }

    private static func detectConventions(projectFolder folder: URL, projectName: String, files: [AgentFile]) -> [(suffix: String, title: String, text: String, tags: [String])] {
        let contents = files.map(\.contents).joined(separator: "\n")
        let paths = files.map(\.path)
        var found: [(String, String, String, [String])] = []
        if contents.contains("@Observable") {
            found.append(("observable", "State uses @Observable", "This project uses @Observable classes for shared state instead of ObservableObject.", ["architecture", "swiftui", "observable"]))
        }
        if contents.contains("NavigationStack") {
            found.append(("navigationstack", "Screens use NavigationStack", "SwiftUI navigation in this project uses NavigationStack.", ["swiftui", "navigation"]))
        }
        if contents.contains("SwiftData") || contents.contains("@Model") {
            found.append(("swiftdata", "Persistence uses SwiftData", "This project persists models with SwiftData (@Model / ModelContainer).", ["swiftdata", "persistence", "architecture"]))
        }
        if contents.contains("import Testing") {
            found.append(("swifttesting", "Tests use Swift Testing", "Unit tests in this project use Swift Testing (import Testing, @Test, #expect), not XCTest.", ["tests", "swift-testing"]))
        }
        if paths.contains(where: { $0.lowercased().hasSuffix("localizable.xcstrings") }) || contents.contains("String(localized:") {
            found.append(("localization", "Localization uses Localizable.xcstrings", "User-facing strings live in Localizable.xcstrings / String(localized:) and must be localized across all project languages.", ["localization", "ui"]))
        }
        if paths.contains(where: { $0.hasPrefix("App/") }) {
            found.append(("appfolder", "Swift sources live under App/", "Main SwiftUI sources are under App/ (with Resources/ inside the app source folder).", ["structure"]))
        }
        if paths.contains(where: { $0.lowercased().contains("apptheme") || $0.lowercased().contains("theme.swift") }) {
            found.append(("apptheme", "Project has an AppTheme", "UI colors use the project's AppTheme/appearance helpers; preserve light and dark appearance.", ["swiftui", "ui", "theme"]))
        }
        return found
    }

    /// Captures deterministic facts after an AI apply/create: detected project
    /// conventions plus a compact record of the task and files it touched.
    static func captureFromApply(
        projectFolder: URL,
        projectName: String,
        prompt: String,
        files: [AgentFile],
        changedFiles: [String],
        profileName: String = ""
    ) {
        guard isEnabled else { return }
        let folder = projectFolder.standardizedFileURL
        let name = projectName.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let changed = Array(Set(changedFiles.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })).sorted()
        for convention in detectConventions(projectFolder: folder, projectName: name, files: files) {
            _ = upsert(
                key: projectKey(folder, "convention|\(convention.suffix)"),
                scope: .project,
                projectFolder: folder,
                projectName: name,
                title: convention.title,
                text: convention.text,
                tags: convention.tags,
                source: .convention,
                confidence: 0.86
            )
        }
        guard !cleanPrompt.isEmpty || !changed.isEmpty else { return }
        let normalizedPrompt = cleanPrompt.lowercased().split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        let keySuffix = "task|" + stableHash(normalizedPrompt + "|" + changed.joined(separator: ","))
        let title = cleanPrompt.isEmpty ? "Changed \(changed.count) file\(changed.count == 1 ? "" : "s")" : "Task: \(cleanPrompt.prefix(90))"
        var textParts: [String] = []
        if !cleanPrompt.isEmpty { textParts.append("Earlier request: \(cleanPrompt.prefix(420))") }
        if !changed.isEmpty { textParts.append("Files touched: \(changed.prefix(14).joined(separator: ", "))") }
        if !profileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { textParts.append("Model: \(profileName)") }
        _ = upsert(
            key: projectKey(folder, keySuffix),
            scope: .project,
            projectFolder: folder,
            projectName: name,
            title: title,
            text: textParts.joined(separator: " · "),
            tags: Array(Set(["prompt", "task"] + tags(forPrompt: cleanPrompt, files: changed))),
            source: .prompt,
            confidence: 0.6
        )
    }

    static func captureBuild(
        projectFolder: URL,
        projectName: String,
        scheme: String,
        configuration: String,
        target: String,
        success: Bool,
        errorSummary: String = "",
        errorCount: Int = 0
    ) {
        guard isEnabled else { return }
        let folder = projectFolder.standardizedFileURL
        let cleanScheme = scheme.isEmpty ? "default scheme" : scheme
        let cleanConfig = configuration.isEmpty ? "Debug" : configuration
        let cleanTarget = target.isEmpty ? "simulator" : target
        var text = "Last build for this project: scheme \(cleanScheme), configuration \(cleanConfig), target \(cleanTarget) \(success ? "succeeded" : "failed")."
        if !success {
            if errorCount > 0 { text += " \(errorCount) Swift compiler error\(errorCount == 1 ? "" : "s") reported." }
            let cleanSummary = errorSummary.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleanSummary.isEmpty { text += " Summary: \(cleanSummary.prefix(220))" }
        }
        _ = upsert(
            key: projectKey(folder, "build|\(cleanScheme.lowercased())|\(cleanConfig.lowercased())|\(cleanTarget.lowercased())"),
            scope: .project,
            projectFolder: folder,
            projectName: projectName,
            title: success ? "Build succeeds: \(cleanScheme) · \(cleanConfig) · \(cleanTarget)" : "Build failed: \(cleanScheme) · \(cleanConfig) · \(cleanTarget)",
            text: text,
            tags: ["build", success ? "build-success" : "build-error", cleanConfig.lowercased(), cleanTarget.lowercased()],
            source: .build,
            confidence: success ? 0.82 : 0.75
        )
    }

    static func captureFix(
        projectFolder: URL,
        projectName: String,
        errors: [BuildCompilerError],
        changedFiles: [String],
        profileName: String = "",
        summary: String = "",
        failureExcerpt: String = ""
    ) {
        guard isEnabled else { return }
        let folder = projectFolder.standardizedFileURL
        var signatures: [String] = []
        for error in errors {
            let sig = clean(error.message, max: 120)
            if !sig.isEmpty && !signatures.contains(sig) { signatures.append(sig) }
            if signatures.count >= 5 { break }
        }
        if signatures.isEmpty {
            let lines = failureExcerpt.split(whereSeparator: { $0.isNewline }).map { clean(String($0), max: 140) }.filter { !$0.isEmpty }
            signatures = Array(lines.prefix(3))
        }
        let changed = Array(Set(changedFiles.filter { !$0.isEmpty })).sorted()
        guard !signatures.isEmpty || !changed.isEmpty else { return }
        let keySuffix = "fix|" + stableHash(signatures.joined(separator: " || ") + "|" + changed.joined(separator: ","))
        var parts: [String] = []
        if !signatures.isEmpty { parts.append("Fixed: " + signatures.joined(separator: " | ")) }
        if errors.count > 0 { parts.append("\(errors.count) compiler error\(errors.count == 1 ? "" : "s") resolved") }
        if !changed.isEmpty { parts.append("Changed: " + changed.prefix(12).joined(separator: ", ")) }
        if !summary.isEmpty { parts.append("Result: \(summary.prefix(200))") }
        if !profileName.isEmpty { parts.append("Model: \(profileName)") }
        _ = upsert(
            key: projectKey(folder, keySuffix),
            scope: .project,
            projectFolder: folder,
            projectName: projectName,
            title: errors.isEmpty ? "Fix for build failure" : "Fix for \(errors.count) Swift compiler error\(errors.count == 1 ? "" : "s")",
            text: parts.joined(separator: " · "),
            tags: ["fix", "compiler-error", "build-error"],
            source: .fix,
            confidence: 0.9
        )
    }

    // MARK: - Recall

    private static let stopWords: Set<String> = [
        "the", "and", "for", "that", "this", "with", "from", "into", "your", "you", "are", "was", "were", "have", "has",
        "please", "make", "add", "new", "update", "change", "using", "use", "app", "project", "file", "files", "code",
        "should", "when", "then", "also", "but", "not", "can", "will", "its", "all", "any", "how", "what", "why", "where"
    ]

    private static func queryTokens(_ query: String) -> Set<String> {
        let lower = query.lowercased()
        var tokens = Set<String>()
        let words = lower.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        for word in words where word.count >= 3 && !stopWords.contains(String(word)) {
            tokens.insert(String(word))
        }
        func addIf(_ markers: [String], _ tags: [String]) {
            if markers.contains(where: { lower.contains($0) }) { tokens.formUnion(tags) }
        }
        addIf(["test", "expect", "#expect"], ["tests", "swift-testing"])
        addIf(["build", "compile", "compiler", "xcodebuild", "error", "fix", "fail"], ["build", "build-error", "compiler-error", "fix"])
        addIf(["localiz", "translat", "rtl", "language"], ["localization"])
        addIf(["lottie", "animation"], ["lottie"])
        addIf(["theme", "dark", "light", "color", "ui", "screen", "view"], ["swiftui", "ui", "theme"])
        addIf(["store", "state", "model", "observable", "data", "database"], ["architecture", "state", "observable", "swiftdata"])
        addIf(["navigat", "screen", "tab"], ["navigation", "swiftui"])
        return tokens
    }

    /// Scores and returns the most relevant local memories for the next run.
    /// Project memories from other projects are never returned.
    static func recall(
        projectFolder: URL?,
        query: String,
        filePaths: [String] = [],
        limit: Int = 6,
        maxChars: Int = 1600
    ) -> AgentLessonRecall {
        guard isEnabled else { return AgentLessonRecall(lessons: [], promptSection: "", logLine: "") }
        let folderPath = projectFolder?.standardizedFileURL.path ?? ""
        let tokens = queryTokens(query + " " + filePaths.joined(separator: " "))
        let now = Date()
        let candidates = load().filter { lesson in
            lesson.scope != .project || (!folderPath.isEmpty && lesson.projectFolder == folderPath)
        }
        struct Scored { let lesson: AgentLesson; let score: Double }
        var scored: [Scored] = []
        for lesson in candidates {
            var score = 0.0
            if lesson.scope == .project { score += 6.0 } else if lesson.scope == .technology { score += 1.2 } else { score += 1.0 }
            let title = lesson.title.lowercased()
            let text = lesson.text.lowercased()
            let tagSet = Set(lesson.tags.map { $0.lowercased() })
            var tokenHits = 0
            for token in tokens {
                if title.contains(token) || text.contains(token) {
                    tokenHits += 1
                    if tokenHits <= 4 { score += 1.0 }
                }
                if tagSet.contains(token) { score += 1.5 }
            }
            guard score > 0 else { continue }
            if lesson.source == .fix, tokens.contains("fix") || tokens.contains("compiler-error") || tokens.contains("build-error") { score += 1.5 }
            if lesson.source == .build, tokens.contains("build") { score += 1.0 }
            score += min(max(lesson.confidence, 0), 1) * 0.5
            if now.timeIntervalSince(lesson.updatedAt) < 7 * 86_400 { score += 0.4 }
            if lesson.useCount > 0 { score += 0.1 }
            if lesson.scope != .project && tokenHits == 0 { continue }
            scored.append(Scored(lesson: lesson, score: score))
        }
        scored.sort { lhs, rhs in
            if abs(lhs.score - rhs.score) > 0.001 { return lhs.score > rhs.score }
            return lhs.lesson.updatedAt > rhs.lesson.updatedAt
        }
        var selected: [AgentLesson] = []
        var section = ""
        var usedChars = 0
        let header = "=== LEARNED SESSION MEMORY (local, from earlier sessions; current request wins) ===\n"
        for item in scored {
            if selected.count >= limit { break }
            let projectPart = item.lesson.projectName.isEmpty ? "" : " \(item.lesson.projectName):"
            let tagPart = item.lesson.tags.isEmpty ? "" : " (tags: " + item.lesson.tags.prefix(6).joined(separator: ", ") + ")"
            let line = "- [\(item.lesson.scope.displayName)]\(projectPart) \(item.lesson.title) — " + String(item.lesson.text.prefix(320)) + tagPart + "\n"
            let candidateChars = usedChars + line.count
            if !selected.isEmpty && candidateChars + header.count > maxChars { break }
            selected.append(item.lesson)
            section += line
            usedChars = candidateChars
        }
        guard !selected.isEmpty else { return AgentLessonRecall(lessons: [], promptSection: "", logLine: "") }
        let sectionText = header + section
        let noun = selected.count == 1 ? "memory" : "memories"
        let titles = selected.map { "“" + $0.title + "”" }.joined(separator: ", ")
        let logLine = "Recalled \(selected.count) session \(noun): " + titles
        let usedIDs = Set(selected.map(\.id))
        var items = load()
        var changed = false
        for index in items.indices where usedIDs.contains(items[index].id) {
            items[index].lastUsedAt = now
            items[index].useCount += 1
            changed = true
        }
        if changed { save(items) }
        return AgentLessonRecall(lessons: selected, promptSection: sectionText, logLine: logLine)
    }

    static func promptSection(projectFolder: URL?, query: String, filePaths: [String] = []) -> AgentLessonRecall {
        recall(projectFolder: projectFolder, query: query, filePaths: filePaths)
    }
}

extension Notification.Name {
    static let agentLessonsChanged = Notification.Name("io.jphsystems.IOSBuildAssistant.agentLessonsChanged")
}
