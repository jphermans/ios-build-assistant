import Foundation
import NaturalLanguage

enum AgentLessonScope: String, Codable, CaseIterable, Identifiable {
    case project
    case technology
    case global

    var id: String { rawValue }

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
    case distilled
    case manual

    var displayName: String {
        switch self {
        case .prompt: return "Task"
        case .convention: return "Convention"
        case .build: return "Build"
        case .fix: return "Fix"
        case .distilled: return "LLM"
        case .manual: return "Manual"
        }
    }
}

/// A structured local memory card learned from real AI sessions. Deterministic
/// capture (Phase 1) records conventions, tasks, builds and fixes; the LLM
/// distiller (Phase 2) adds higher-level lessons with confidence and
/// superseding; Phase 3 adds pinning, editing, hybrid semantic search and
/// export/import. Secrets are never stored.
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
    /// Pinned memories get a recall boost and are protected from superseding.
    var pinned: Bool? = nil
    /// Set on an older memory when a newer, more confident memory supersedes it.
    var supersededBy: UUID? = nil

    var isPinned: Bool { pinned == true }
    var isSuperseded: Bool { supersededBy != nil }
}

struct AgentLessonRecall {
    let lessons: [AgentLesson]
    let promptSection: String
    let logLine: String
}

/// SQLite-backed memory store (settings key `agent.sessionLessons.v1`). All
/// text is secret-redacted before saving; no API keys or token values live here.
enum AgentLessonStore {
    static let storageKey = "agent.sessionLessons.v1"
    static let enabledKey = "agent.sessionMemory.enabled.v1"
    static let distillerEnabledKey = "agent.sessionMemory.distiller.v1"
    static let maxLessons = 200
    static let maxTextChars = 500

    static var isEnabled: Bool {
        get { SettingsDatabase.bool(forKey: enabledKey, default: true) }
        set {
            SettingsDatabase.set(newValue, forKey: enabledKey)
            notifyChanged()
        }
    }

    /// Phase 2 LLM distillation toggle (deterministic capture always respects isEnabled).
    static var distillerEnabled: Bool {
        get { SettingsDatabase.bool(forKey: distillerEnabledKey, default: true) }
        set {
            SettingsDatabase.set(newValue, forKey: distillerEnabledKey)
            notifyChanged()
        }
    }

    private static func notifyChanged() {
        DispatchQueue.main.async { NotificationCenter.default.post(name: .agentLessonsChanged, object: nil) }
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
        notifyChanged()
    }

    static func reset() {
        SettingsDatabase.remove(forKey: storageKey)
        notifyChanged()
    }

    static func delete(id: UUID) {
        var items = load()
        items.removeAll { $0.id == id || $0.supersededBy == id }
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

    // MARK: - Helpers

    static func stableHash(_ value: String) -> String {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in value.lowercased().utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1_099_511_628_211
        }
        return String(hash, radix: 16)
    }

    static func clean(_ text: String, max: Int = maxTextChars) -> String {
        let collapsed = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0.isWhitespace || $0.isNewline })
            .joined(separator: " ")
        let redacted = SecretRedactor.redactAppText(collapsed)
        return redacted.count > max ? String(redacted.prefix(max)) + "…" : redacted
    }

    private static let lessonStopWords: Set<String> = [
        "the", "and", "for", "that", "this", "with", "from", "into", "your", "you", "are", "was", "were", "have", "has",
        "please", "make", "add", "new", "update", "change", "using", "use", "app", "project", "file", "files", "code",
        "should", "when", "then", "also", "but", "not", "can", "will", "its", "all", "any", "how", "what", "why", "where",
        "use", "used", "uses", "must", "does", "did", "done", "only", "more", "most", "their", "there", "they", "them"
    ]

    static func normalizedTokens(_ text: String) -> Set<String> {
        let words = text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        return Set(words.filter { $0.count >= 3 && !lessonStopWords.contains(String($0)) }.map(String.init))
    }

    static func similarity(_ a: String, _ b: String) -> Double {
        let setA = normalizedTokens(a)
        let setB = normalizedTokens(b)
        guard !setA.isEmpty, !setB.isEmpty else { return 0 }
        let intersection = setA.intersection(setB).count
        let union = setA.union(setB).count
        return union == 0 ? 0 : Double(intersection) / Double(union)
    }

    // MARK: - CRUD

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
        if let index = items.firstIndex(where: { $0.key == key && !$0.isSuperseded }) {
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

    /// Adds or updates a lesson edited by the user. Manual edits preserve the
    /// id and usage counters and mark the source as manual.
    @discardableResult
    static func update(_ lesson: AgentLesson) -> AgentLesson? {
        let title = clean(lesson.title, max: 160)
        let text = clean(lesson.text)
        guard !title.isEmpty, !text.isEmpty else { return nil }
        var items = load()
        guard let index = items.firstIndex(where: { $0.id == lesson.id }) else { return nil }
        items[index].title = title
        items[index].text = text
        items[index].scope = lesson.scope
        items[index].projectFolder = lesson.scope == .project ? lesson.projectFolder : ""
        items[index].projectName = lesson.projectName
        items[index].tags = Array(Set(lesson.tags.map { $0.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })).sorted()
        items[index].confidence = max(0, min(1, lesson.confidence))
        items[index].pinned = lesson.pinned
        items[index].source = .manual
        items[index].updatedAt = Date()
        let updated = items[index]
        save(items)
        return updated
    }

    @discardableResult
    static func addManual(
        title: String,
        text: String,
        scope: AgentLessonScope,
        projectFolder: URL?,
        projectName: String,
        tags: [String],
        confidence: Double = 0.85,
        pinned: Bool = true
    ) -> AgentLesson? {
        let cleanedTitle = clean(title, max: 160)
        let cleanedText = clean(text)
        guard !cleanedTitle.isEmpty, !cleanedText.isEmpty else { return nil }
        let folder = scope == .project ? (projectFolder?.standardizedFileURL.path ?? "") : ""
        let lesson = AgentLesson(
            key: "manual|" + UUID().uuidString.lowercased(),
            scope: scope,
            projectFolder: folder,
            projectName: projectName,
            title: cleanedTitle,
            text: cleanedText,
            tags: Array(Set(tags.map { $0.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })).sorted(),
            source: .manual,
            confidence: max(0, min(1, confidence)),
            pinned: pinned
        )
        var items = load()
        items.append(lesson)
        save(items)
        return lesson
    }

    static func togglePinned(id: UUID) {
        var items = load()
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].pinned = !items[index].isPinned
        items[index].updatedAt = Date()
        save(items)
    }

    static func setPinned(id: UUID, pinned: Bool) {
        var items = load()
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].pinned = pinned
        items[index].updatedAt = Date()
        save(items)
    }

    /// Phase 2: inserts a distilled lesson and supersedes a similar older,
    /// less-confident memory (unless the old memory is pinned). If the new
    /// lesson has lower confidence than an existing similar memory, it is
    /// rejected so low-confidence guesses do not overwrite good knowledge.
    @discardableResult
    static func upsertDistilled(
        title: String,
        text: String,
        scope: AgentLessonScope,
        projectFolder: URL?,
        projectName: String,
        tags: [String],
        confidence: Double
    ) -> AgentLesson? {
        let cleanedTitle = clean(title, max: 160)
        let cleanedText = clean(text)
        guard !cleanedTitle.isEmpty, !cleanedText.isEmpty else { return nil }
        let folder = scope == .project ? (projectFolder?.standardizedFileURL.path ?? "") : ""
        let cleanTags = Array(Set(tags.map { $0.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })).sorted()
        let cleanConfidence = max(0, min(1, confidence))
        let key = "distill|\(folder)|\(stableHash(cleanedTitle + "|" + cleanedText))"
        var items = load()
        let now = Date()
        if let exact = items.firstIndex(where: { $0.key == key && !$0.isSuperseded }) {
            items[exact].title = cleanedTitle
            items[exact].text = cleanedText
            items[exact].tags = cleanTags
            items[exact].confidence = min(1, max(items[exact].confidence, cleanConfidence) + 0.02)
            items[exact].updatedAt = now
            let updated = items[exact]
            save(items)
            return updated
        }
        let candidateText = cleanedTitle + " " + cleanedText
        if let similarIndex = items.indices.first(where: { index in
            let existing = items[index]
            guard !existing.isSuperseded else { return false }
            guard existing.scope == scope else { return false }
            if scope == .project && existing.projectFolder != folder { return false }
            return similarity(existing.title + " " + existing.text, candidateText) >= 0.58
        }) {
            let existing = items[similarIndex]
            if existing.isPinned {
                if cleanConfidence > existing.confidence {
                    items[similarIndex].confidence = min(1, cleanConfidence)
                    items[similarIndex].updatedAt = now
                    save(items)
                }
                return items[similarIndex]
            }
            if cleanConfidence + 0.10 < existing.confidence {
                return nil
            }
            let replacement = AgentLesson(
                key: key,
                scope: scope,
                projectFolder: folder,
                projectName: projectName,
                title: cleanedTitle,
                text: cleanedText,
                tags: cleanTags,
                source: .distilled,
                confidence: cleanConfidence,
                createdAt: now,
                updatedAt: now
            )
            items[similarIndex].supersededBy = replacement.id
            items[similarIndex].updatedAt = now
            items.append(replacement)
            save(items)
            return replacement
        }
        let lesson = AgentLesson(
            key: key,
            scope: scope,
            projectFolder: folder,
            projectName: projectName,
            title: cleanedTitle,
            text: cleanedText,
            tags: cleanTags,
            source: .distilled,
            confidence: cleanConfidence,
            createdAt: now,
            updatedAt: now
        )
        items.append(lesson)
        save(items)
        return lesson
    }

    // MARK: - Deterministic capture (Phase 1)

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

    // MARK: - Semantic embeddings (Phase 3, local NaturalLanguage; lexical fallback)

    enum LocalEmbedding {
        private static let lock = NSLock()
        private static let sentenceEmbedding: NLEmbedding? = NLEmbedding.sentenceEmbedding(for: .english)
        private static let wordEmbedding: NLEmbedding? = NLEmbedding.wordEmbedding(for: .english)
        private static var cache: [String: [Double]] = [:]

        static func vector(for text: String) -> [Double]? {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            let cacheKey = stableHash(trimmed)
            lock.lock()
            if let cached = cache[cacheKey] { lock.unlock(); return cached }
            lock.unlock()
            var result: [Double]? = sentenceEmbedding?.vector(for: trimmed)?.map { Double($0) }
            if result == nil, let wordEmbedding {
                var sum: [Double] = []
                var count = 0
                for token in normalizedTokens(trimmed) {
                    guard let vector = wordEmbedding.vector(for: token)?.map({ Double($0) }) else { continue }
                    if sum.isEmpty { sum = Array(repeating: 0, count: vector.count) }
                    guard vector.count == sum.count else { continue }
                    for index in vector.indices { sum[index] += vector[index] }
                    count += 1
                }
                if count > 0 {
                    result = sum.map { $0 / Double(count) }
                }
            }
            if let result {
                lock.lock()
                if cache.count > 600 { cache.removeAll() }
                cache[cacheKey] = result
                lock.unlock()
            }
            return result
        }

        static func cosine(_ a: [Double], _ b: [Double]) -> Double {
            guard !a.isEmpty, a.count == b.count else { return 0 }
            var dot = 0.0, normA = 0.0, normB = 0.0
            for index in a.indices {
                dot += a[index] * b[index]
                normA += a[index] * a[index]
                normB += b[index] * b[index]
            }
            guard normA > 0, normB > 0 else { return 0 }
            return dot / (normA.squareRoot() * normB.squareRoot())
        }

        static func similarity(_ a: String, _ b: String) -> Double? {
            guard let va = vector(for: a), let vb = vector(for: b) else { return nil }
            return cosine(va, vb)
        }

        static func resetCache() {
            lock.lock()
            cache.removeAll()
            lock.unlock()
        }
    }

    // MARK: - Recall (Phase 1-3 hybrid)

    private static let stopWords = lessonStopWords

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
    /// Project memories from other projects are never returned. Superseded
    /// memories are excluded; pinned memories receive a boost.
    static func recall(
        projectFolder: URL?,
        query: String,
        filePaths: [String] = [],
        limit: Int = 6,
        maxChars: Int = 1600
    ) -> AgentLessonRecall {
        guard isEnabled else { return AgentLessonRecall(lessons: [], promptSection: "", logLine: "") }
        let folderPath = projectFolder?.standardizedFileURL.path ?? ""
        let fullQuery = query + " " + filePaths.joined(separator: " ")
        let tokens = queryTokens(fullQuery)
        let now = Date()
        let candidates = load().filter { lesson in
            guard !lesson.isSuperseded else { return false }
            return lesson.scope != .project || (!folderPath.isEmpty && lesson.projectFolder == folderPath)
        }
        struct Scored { let lesson: AgentLesson; let score: Double }
        var scored: [Scored] = []
        for lesson in candidates {
            var score = 0.0
            if lesson.scope == .project { score += 6.0 } else if lesson.scope == .technology { score += 1.2 } else { score += 1.0 }
            if lesson.isPinned { score += 2.0 }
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
            let semantic = LocalEmbedding.similarity(fullQuery, lesson.title + " " + lesson.text + " " + lesson.tags.joined(separator: " ")) ?? 0
            score += max(0, semantic) * 3.5
            if lesson.scope != .project && tokenHits == 0 && semantic < 0.42 { continue }
            if score <= 0 { continue }
            if lesson.source == .fix, tokens.contains("fix") || tokens.contains("compiler-error") || tokens.contains("build-error") { score += 1.5 }
            if lesson.source == .build, tokens.contains("build") { score += 1.0 }
            score += min(max(lesson.confidence, 0), 1) * 0.5
            if now.timeIntervalSince(lesson.updatedAt) < 7 * 86_400 { score += 0.4 }
            if lesson.useCount > 0 { score += 0.1 }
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
            let pinPart = item.lesson.isPinned ? " [pinned]" : ""
            let line = "- [\(item.lesson.scope.displayName)]\(projectPart) \(item.lesson.title)\(pinPart) — " + String(item.lesson.text.prefix(320)) + tagPart + "\n"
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

    /// Phase 3 search for the Memory Center UI: lexical plus optional local
    /// sentence-embedding similarity, pinned lessons first, superseded hidden
    /// unless requested.
    static func search(
        query: String,
        scope: AgentLessonScope? = nil,
        showSuperseded: Bool = false,
        semantic: Bool = true
    ) -> [AgentLesson] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let items = load().filter { lesson in
            if !showSuperseded && lesson.isSuperseded { return false }
            if let scope, lesson.scope != scope { return false }
            return true
        }
        guard !trimmed.isEmpty else {
            return items.sorted { lhs, rhs in
                if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
                return lhs.updatedAt > rhs.updatedAt
            }
        }
        let tokens = queryTokens(trimmed)
        let now = Date()
        var scored: [(lesson: AgentLesson, score: Double)] = []
        for lesson in items {
            var score = 0.0
            if lesson.isPinned { score += 1.5 }
            let title = lesson.title.lowercased()
            let text = lesson.text.lowercased()
            let tagSet = Set(lesson.tags.map { $0.lowercased() })
            var hits = 0
            for token in tokens {
                if title.contains(token) || text.contains(token) {
                    hits += 1
                    if hits <= 5 { score += 1.0 }
                }
                if tagSet.contains(token) { score += 1.5 }
            }
            if semantic {
                let similarity = LocalEmbedding.similarity(trimmed, lesson.title + " " + lesson.text + " " + lesson.tags.joined(separator: " ")) ?? 0
                score += max(0, similarity) * 4.0
            }
            guard score > 0 else { continue }
            score += min(max(lesson.confidence, 0), 1) * 0.4
            if now.timeIntervalSince(lesson.updatedAt) < 7 * 86_400 { score += 0.3 }
            scored.append((lesson, score))
        }
        return scored.sorted { lhs, rhs in
            if abs(lhs.score - rhs.score) > 0.001 { return lhs.score > rhs.score }
            return lhs.lesson.updatedAt > rhs.lesson.updatedAt
        }.map(\.lesson)
    }

    // MARK: - Export / import (Phase 3)

    struct ExportEnvelope: Codable {
        var version: Int = 1
        var exportedAt: Date = Date()
        var lessons: [AgentLesson]
    }

    static func exportData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .millisecondsSince1970
        return try encoder.encode(ExportEnvelope(lessons: load()))
    }

    static func exportString() throws -> String {
        String(decoding: try exportData(), as: UTF8.self)
    }

    /// Merges an exported memory file. Existing entries with the same key keep
    /// the newer of the two versions; imported text is re-redacted and
    /// clamped. Returns imported/updated counts.
    @discardableResult
    static func importData(_ data: Data) -> (imported: Int, updated: Int) {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        var incoming: [AgentLesson] = []
        if let envelope = try? decoder.decode(ExportEnvelope.self, from: data) {
            incoming = envelope.lessons
        } else if let array = try? decoder.decode([AgentLesson].self, from: data) {
            incoming = array
        }
        guard !incoming.isEmpty else { return (0, 0) }
        var items = load()
        var imported = 0
        var updated = 0
        for raw in incoming {
            var lesson = raw
            lesson.title = clean(lesson.title, max: 160)
            lesson.text = clean(lesson.text)
            guard !lesson.title.isEmpty, !lesson.text.isEmpty else { continue }
            lesson.tags = Array(Set(lesson.tags.map { $0.lowercased() }.filter { !$0.isEmpty })).sorted()
            lesson.confidence = max(0, min(1, lesson.confidence))
            if let index = items.firstIndex(where: { $0.key == lesson.key }) {
                if lesson.updatedAt > items[index].updatedAt {
                    lesson.id = items[index].id
                    lesson.pinned = lesson.pinned ?? items[index].pinned
                    items[index] = lesson
                    updated += 1
                }
            } else {
                items.append(lesson)
                imported += 1
            }
        }
        save(items)
        return (imported, updated)
    }
}

extension Notification.Name {
    static let agentLessonsChanged = Notification.Name("io.jphsystems.IOSBuildAssistant.agentLessonsChanged")
}
