import Foundation

struct AgentDistilledLesson: Equatable {
    let title: String
    let text: String
    let scope: AgentLessonScope
    let tags: [String]
    let confidence: Double
}

/// Phase 2: optional end-of-run LLM distillation. Uses the same provider/model
/// that just finished the AI run to turn the session into at most 5 durable
/// JSON lessons (project/technology/global) with confidence, then stores them
/// via `AgentLessonStore.upsertDistilled` so similar lower-confidence old
/// memories get superseded. It never blocks the AI run, never logs secrets and
/// silently skips on any failure.
enum AgentLessonDistiller {
    static let maxLessons = 5

    static func systemPrompt() -> String {
        """
        You maintain durable local memory for an iOS SwiftUI coding assistant. From the session data, return at most \(maxLessons) reusable lessons that will help future sessions on this project.
        Return ONLY valid JSON in exactly this shape, with no markdown fences or prose:
        {"lessons":[{"title":"short label","text":"one complete reusable fact or rule","scope":"project|technology|global","tags":["tag1","tag2"],"confidence":0.0}]}
        Rules:
        - Only durable, verified facts supported by this session: project conventions/architecture, explicit user preferences from the prompt, dependency/tooling setup, or the cause of a successful fix.
        - Do not record transient progress, file sizes, timestamps, provider rate limits, or generic advice.
        - scope "project" = this project only; "technology" = reusable iOS/SwiftUI/Xcode knowledge; "global" = stable user preference.
        - confidence is 0.0–1.0; use 0.9+ only for explicit user rules or verified fixes, 0.7–0.85 for observed conventions, lower for uncertain notes.
        - Never include API keys, tokens, passwords or any secret values.
        - If nothing durable was learned, return {"lessons":[]}.
        """
    }

    static func userPrompt(projectName: String, prompt: String, changedFiles: [String], fileSamples: [AgentFile], outcome: String) -> String {
        var lines: [String] = []
        lines.append("Project: \(projectName)")
        lines.append("Request: \(String(prompt.prefix(1800)))")
        if !changedFiles.isEmpty {
            lines.append("Changed files: \(changedFiles.prefix(24).joined(separator: ", "))")
        }
        if !outcome.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("Outcome: \(String(outcome.prefix(1200)))")
        }
        if !fileSamples.isEmpty {
            var samples = "Selected file excerpts (truncated):"
            var budget = 5000
            for file in fileSamples.prefix(6) {
                guard budget > 0 else { break }
                let excerpt = String(file.contents.prefix(min(1200, budget)))
                budget -= excerpt.count
                samples += "\n=== \(file.path) ===\n\(excerpt)\n=== END \(file.path) ==="
            }
            lines.append(samples)
        }
        return lines.joined(separator: "\n")
    }

    static func parseLessons(from raw: String) -> [AgentDistilledLesson] {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```") {
            let lines = text.components(separatedBy: .newlines)
            text = lines.dropFirst().joined(separator: "\n")
            if let fenceIndex = text.range(of: "```", options: .backwards) {
                text = String(text[..<fenceIndex.lowerBound])
            }
        }
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end else { return [] }
        let jsonText = String(text[start...end])
        guard let data = jsonText.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawLessons = object["lessons"] as? [[String: Any]] else { return [] }
        var result: [AgentDistilledLesson] = []
        for rawLesson in rawLessons.prefix(maxLessons) {
            let rawTitle = (rawLesson["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let rawText = (rawLesson["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rawTitle.isEmpty, !rawText.isEmpty else { continue }
            let scopeRaw = (rawLesson["scope"] as? String ?? "project").lowercased()
            let scope: AgentLessonScope = scopeRaw == "global" ? .global : (scopeRaw == "technology" || scopeRaw == "tech" ? .technology : .project)
            let tags = (rawLesson["tags"] as? [String] ?? []).map { $0.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            let confidenceRaw: Double = {
                if let number = rawLesson["confidence"] as? Double { return number }
                if let number = rawLesson["confidence"] as? Int { return Double(number) }
                if let string = rawLesson["confidence"] as? String, let number = Double(string) { return number }
                return 0.7
            }()
            let cleanedTitle = AgentLessonStore.clean(rawTitle, max: 140)
            let cleanedText = AgentLessonStore.clean(rawText, max: 420)
            guard !cleanedTitle.isEmpty, !cleanedText.isEmpty else { continue }
            result.append(AgentDistilledLesson(
                title: cleanedTitle,
                text: cleanedText,
                scope: scope,
                tags: Array(Set(tags)).sorted().prefix(8).map { $0 },
                confidence: max(0, min(1, confidenceRaw))
            ))
        }
        return result
    }

    @discardableResult
    static func apply(
        _ distilled: [AgentDistilledLesson],
        projectFolder: URL?,
        projectName: String
    ) -> [AgentLesson] {
        guard AgentLessonStore.isEnabled else { return [] }
        var stored: [AgentLesson] = []
        for item in distilled {
            if let lesson = AgentLessonStore.upsertDistilled(
                title: item.title,
                text: item.text,
                scope: item.scope,
                projectFolder: projectFolder,
                projectName: projectName,
                tags: item.tags,
                confidence: item.confidence
            ) {
                stored.append(lesson)
            }
        }
        return stored
    }

    /// Runs the end-of-run distillation with the same provider/model/token that
    /// performed the AI run. Returns stored lessons (for tests); app calls can
    /// fire it in an unstructured Task and ignore the result.
    @discardableResult
    static func distill(
        projectFolder: URL?,
        projectName: String,
        prompt: String,
        changedFiles: [String],
        fileSamples: [AgentFile] = [],
        outcome: String = "",
        settings: AISettings,
        token: String,
        profileName: String = "",
        session: URLSession? = nil
    ) async -> [AgentLesson] {
        guard AgentLessonStore.isEnabled, AgentLessonStore.distillerEnabled else { return [] }
        let trimmedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPrompt.isEmpty || !changedFiles.isEmpty || !outcome.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        let key = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if settings.validationError(token: key) != nil { return [] }
        let messages = [
            AgentMessage(role: .system, content: systemPrompt()),
            AgentMessage(role: .user, content: userPrompt(projectName: projectName, prompt: trimmedPrompt, changedFiles: changedFiles, fileSamples: fileSamples, outcome: outcome))
        ]
        let client = AgentClient(session: session, timeoutIntervalForRequest: 45, timeoutIntervalForResource: 60)
        do {
            let raw = try await client.complete(messages: messages, settings: settings, token: key, maxOutputTokens: 900)
            let lessons = parseLessons(from: raw)
            return apply(lessons, projectFolder: projectFolder, projectName: projectName)
        } catch {
            return []
        }
    }
}
