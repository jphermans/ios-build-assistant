import Foundation

struct AgentSkill: Identifiable, Equatable, Codable {
    let id: String
    var name: String
    var description: String
    var instructions: String
    var enabled: Bool
    var builtIn: Bool
}

enum SkillsStoreError: LocalizedError {
    case invalidID(String)
    case invalidMarkdown(String)
    case unreadable(String)
    case storage(String)
    case protectedSkill(String)

    var errorDescription: String? {
        switch self {
        case .invalidID(let id):
            return "Invalid skill id: \(id). Use lowercase letters, numbers and hyphens."
        case .invalidMarkdown(let detail):
            return "The skill file could not be used: \(detail)"
        case .unreadable(let detail):
            return "The skill file could not be read: \(detail)"
        case .storage(let detail):
            return "The skill could not be saved in the settings database: \(detail)"
        case .protectedSkill(let name):
            return "\(name) is a protected built-in skill and can never be deleted. Disable or edit it instead."
        }
    }
}

/// Reusable Agent Skills stored in the `skills` table of the settings SQLite
/// database (`~/Library/Application Support/iOS Build Assistant/settings.sqlite3`).
/// Markdown with YAML frontmatter is still accepted for editing/importing, and
/// legacy `Skills/<id>/SKILL.md` files are imported into SQLite and removed.
/// Enabled skills (and skills invoked as `/skill-id` in the app prompt) are
/// injected into the coding agent's system prompt during Create with AI.
struct SkillsStore {
    static let outputDirectoryName = "iOS Build Assistant"
    static let skillsFolderName = "Skills"
    static let skillFileName = "SKILL.md"
    static let seededDefaultsKey = "skills.seededBuiltIns.v1"

    let directory: URL

    init(directory: URL = SkillsStore.defaultDirectory) {
        self.directory = directory.standardizedFileURL
    }

    static var defaultDirectory: URL {
        if let override = ProcessInfo.processInfo.environment["IOSBA_SKILLS_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        // Command-line tests use a throwaway legacy folder and never touch the
        // user's Application Support.
        if Bundle.main.bundleIdentifier == nil {
            return FileManager.default.temporaryDirectory.appendingPathComponent("iosba-skills-tests-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent(outputDirectoryName, isDirectory: true)
            .appendingPathComponent(skillsFolderName, isDirectory: true)
    }

    // MARK: - Built-in starter skills

    struct BuiltInSkill {
        let id: String
        let name: String
        let description: String
        let instructions: String
        let enabled: Bool
        /// Protected built-ins can never be deleted and are restored
        /// automatically whenever their row is missing.
        let protected: Bool
    }

    static let builtIns: [BuiltInSkill] = [
        BuiltInSkill(
            id: "iphone-duo-adaptive-layout",
            name: "iPhone Duo & Adaptive Layout",
            description: "Foldable, resizable and Split View safe SwiftUI layouts for iPhone Duo.",
            instructions: """
            - Design every screen for iPhone Duo (Apple's foldable iPhone) and all adaptive sizes: compact outer display (~466×678 pt) and large inner display (~669×951 pt), plus iPad Split View and rotation.
            - Never use hard-coded screen widths or heights, UIScreen.main.bounds or fixed frames that assume one device size. Let views fill the available space with flexible VStack/HStack/ZStack/Grid/LazyVGrid layouts.
            - Use @Environment(\\.horizontalSizeClass), GeometryReader/onGeometryChange, containerRelativeFrame, ViewThatFits and size-class-driven layout to switch between a compact single column and a regular multi-column arrangement. Do not simply stretch a phone layout.
            - Respect safe areas, the keyboard and reserved hinge/crease regions: keep controls out of the fold and under system bars; use safeAreaInset(edge:) for custom bars and only ignore safe areas for backgrounds.
            - Keep state in @State, @Binding or @Observable above the layout and use stable identifiers so folding, unfolding, resizing, tabletop/flex poses, Split View and rotation preserve continuity and do not reset user input or navigation.
            - Use adaptive navigation: NavigationStack on compact widths and NavigationSplitView with a real detail/sidebar layout on regular widths. Make tap targets at least 44 pt and ensure Dynamic Type text never clips.
            """,
            enabled: true,
            protected: false
        ),
        BuiltInSkill(
            id: "accessibility-voiceover",
            name: "Accessibility & VoiceOver",
            description: "VoiceOver labels, Dynamic Type, contrast and Reduce Motion for every control.",
            instructions: """
            - Give every interactive control (buttons, toggles, pickers, sliders, custom cards) a clear accessibilityLabel and, where useful, an accessibilityHint or accessibilityValue. Combine decorative subviews with .accessibilityElement(children: .combine) and hide purely decorative images with .accessibilityHidden(true).
            - Never rely on colour alone to convey state: pair colours with text, SF Symbols, shapes or values. Keep text contrast high in both light and dark mode.
            - Support Dynamic Type with semantic fonts (.body, .headline, .title) and never truncate essential text at large sizes; use multiline text and flexible layouts. Keep tap targets at least 44×44 pt.
            - Respect accessibilityReduceMotion: guard rotation, pulsing or other continuous animations with @Environment(\\.accessibilityReduceMotion). Avoid flashing content and auto-advancing carousels.
            - Make forms and lists navigable in a logical VoiceOver order; use .accessibilityAction and accessibilitySortPriority where a custom control needs them. Provide ContentUnavailableView readable empty states and announce important state changes with AccessibilityNotification.Announcement.
            """,
            enabled: true,
            protected: false
        ),
        BuiltInSkill(
            id: "swiftdata-persistence",
            name: "SwiftData Persistence",
            description: "Local SwiftData models, queries and containers for iOS 18 SwiftUI.",
            instructions: """
            - Use SwiftData for local persistence: define @Model final classes in Models/ with stored properties and relationships; keep models lightweight and value types (enums/structs) Codable or raw-representable.
            - Attach the container at the root view with .modelContainer(for: [YourModel.self]) on ContentView (the app entry point cannot be edited). Use @Environment(\\.modelContext), @Query with sort/filter descriptors and modelContext.insert/delete/save appropriately.
            - Always autosave or save after mutations; handle empty, loading and error states. Use try? only where failure is harmless; surface save failures in the UI rather than crashing.
            - Use @Query results directly in views and small helper methods on models or an @Observable coordinator; preview with an in-memory ModelConfiguration(isStoredInMemoryOnly: true). Keep #Preview working and avoid crashes when the container has no data yet.
            """,
            enabled: false,
            protected: false
        ),
        BuiltInSkill(
            id: "ipad-layout",
            name: "iPad Layout",
            description: "Design and implement responsive, native-feeling iPad layouts. Use for multi-column navigation, Split View/Slide Over/Stage Manager adaptation, safe areas, trackpad/pointer hover states, and hardware keyboard shortcuts.",
            instructions: """
            # iPad Layout Guidelines

            Build iPad interfaces as purpose-built canvases, not stretched iPhone screens.

            ## 1. Adaptive Layout & Size Classes
            - Respond to horizontal size classes (`regular` vs. `compact`) instead of hardcoding pixel dimensions.
            - Use multi-column layouts in `regular` width (two-column sidebar + detail, or three-column sidebar + list + detail) and collapse cleanly into stacked/compact flows in `compact` width.
            - Support all iPad screen sizes (Mini, 11", 13") and both orientations by redistributing density rather than scaling.

            ## 2. Multitasking & Windowing
            - Verify usability across Split View ratios (1/3, 1/2, 2/3), Slide Over overlays, and Stage Manager resizable windows.
            - Preserve scroll position, drafts, and selection state when window bounds change.

            ## 3. Safe Areas, Bars & Spacing
            - Respect safe areas dynamically (including landscape/portrait inset shifts and models without a home indicator); never hardcode notch/indicator padding.
            - Keep primary actions reachable with touch while avoiding cramped edge clusters near system gestures.

            ## 4. Pointer, Trackpad & Keyboard Ergonomics
            - Provide subtle hover feedback and clear focus rings for pointer/trackpad users.
            - Wire common `Cmd` shortcuts and drag-and-drop targets across panes where appropriate.

            ## 5. Verification Checklist
            - [ ] Tested in both portrait and landscape
            - [ ] Tested at narrow (`compact`) and wide (`regular`) widths
            - [ ] No clipped controls, overlapping bars, or single-column "stretched phone" walls on 13" screens
            """,
            enabled: true,
            protected: true
        )
    ]

    /// Built-in skills that can never be deleted. Their SQLite row is recreated
    /// automatically whenever it is missing, so they are always present after a
    /// fresh install and after upgrading an existing installation.
    static func isProtectedBuiltIn(id: String) -> Bool {
        builtIns.contains { $0.id == id && $0.protected }
    }

    static var protectedBuiltIns: [BuiltInSkill] {
        builtIns.filter(\.protected)
    }

    // MARK: - Reading and writing skills (SQLite skills table)

    /// Imports any legacy Skills/<id>/SKILL.md files into the SQLite skills
    /// table and removes the old folder after every valid file is stored.
    private func migrateLegacySkillsIfNeeded() {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]), !entries.isEmpty else { return }
        var allImported = true
        for entry in entries {
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: entry.path, isDirectory: &isDirectory), isDirectory.boolValue else { continue }
            let id = entry.lastPathComponent
            let url = entry.appendingPathComponent(Self.skillFileName)
            guard let markdown = try? String(contentsOf: url, encoding: .utf8),
                  let skill = try? Self.parseSkillMarkdown(markdown, id: id),
                  Self.isValidID(skill.id) else {
                allImported = false
                continue
            }
            let saved = SettingsDatabase.saveSkill(id: skill.id, name: skill.name, description: skill.description, instructions: skill.instructions, enabled: skill.enabled, builtIn: skill.builtIn || Self.isProtectedBuiltIn(id: skill.id))
            if !saved { allImported = false }
        }
        if allImported {
            try? fm.removeItem(at: directory)
        }
    }

    /// Ensures every protected built-in skill exists in SQLite. Called on every
    /// load/seed (regardless of the one-time seeding marker), so the skill is
    /// present after a fresh install, after upgrading an existing installation
    /// and if its row was ever removed from the database.
    private func ensureProtectedBuiltInsIfMissing() {
        for builtIn in Self.builtIns where builtIn.protected && !SettingsDatabase.skillExists(id: builtIn.id) {
            _ = SettingsDatabase.saveSkill(
                id: builtIn.id,
                name: builtIn.name,
                description: builtIn.description,
                instructions: builtIn.instructions,
                enabled: builtIn.enabled,
                builtIn: true
            )
        }
    }

    /// Ensures the built-in starter skills exist on first launch and that
    /// protected built-ins (iPad Layout) are always present. The seeding
    /// marker means deleting or editing a non-protected built-in skill is
    /// remembered; protected built-ins can never be deleted and are recreated
    /// whenever missing.
    func seedBuiltInsIfNeeded() {
        migrateLegacySkillsIfNeeded()
        ensureProtectedBuiltInsIfMissing()
        guard !SettingsDatabase.bool(forKey: Self.seededDefaultsKey) else { return }
        SettingsDatabase.set(true, forKey: Self.seededDefaultsKey)
        for builtIn in Self.builtIns where !SettingsDatabase.skillExists(id: builtIn.id) {
            _ = SettingsDatabase.saveSkill(id: builtIn.id, name: builtIn.name, description: builtIn.description, instructions: builtIn.instructions, enabled: builtIn.enabled, builtIn: true)
        }
    }

    func load(seedDefaultsIfNeeded: Bool = true) -> [AgentSkill] {
        if seedDefaultsIfNeeded {
            seedBuiltInsIfNeeded()
        }
        return allSkills()
    }

    /// Reads every valid skill from the SQLite skills table without seeding.
    func allSkills() -> [AgentSkill] {
        migrateLegacySkillsIfNeeded()
        ensureProtectedBuiltInsIfMissing()
        return SettingsDatabase.allSkills().map { row in
            AgentSkill(id: row.id, name: row.name, description: row.description, instructions: row.instructions, enabled: row.enabled, builtIn: row.builtIn || Self.isProtectedBuiltIn(id: row.id))
        }
    }

    func skill(id: String) -> AgentSkill? {
        allSkills().first(where: { $0.id == id })
    }

    /// Legacy on-disk location (kept only for migrating old SKILL.md folders).
    func fileURL(for id: String) -> URL {
        directory.appendingPathComponent(id, isDirectory: true).appendingPathComponent(Self.skillFileName)
    }

    @discardableResult
    func save(_ skill: AgentSkill) throws -> AgentSkill {
        var prepared = skill
        prepared.name = skill.name.trimmingCharacters(in: .whitespacesAndNewlines)
        prepared.description = skill.description.trimmingCharacters(in: .whitespacesAndNewlines)
        prepared.instructions = skill.instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidID(prepared.id) else { throw SkillsStoreError.invalidID(prepared.id) }
        guard !prepared.name.isEmpty else { throw SkillsStoreError.invalidMarkdown("add a skill name.") }
        guard !prepared.instructions.isEmpty else { throw SkillsStoreError.invalidMarkdown("add instructions for the agent.") }
        if Self.isProtectedBuiltIn(id: prepared.id) {
            prepared.builtIn = true
        }
        guard SettingsDatabase.saveSkill(id: prepared.id, name: prepared.name, description: prepared.description, instructions: prepared.instructions, enabled: prepared.enabled, builtIn: prepared.builtIn) else {
            throw SkillsStoreError.storage("SQLite write failed")
        }
        return prepared
    }

    @discardableResult
    func create(name: String, description: String, instructions: String, enabled: Bool = true) throws -> AgentSkill {
        migrateLegacySkillsIfNeeded()
        let cleanedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let id = uniqueID(from: Self.slug(for: cleanedName.isEmpty ? "custom-skill" : cleanedName))
        let skill = AgentSkill(
            id: id,
            name: cleanedName.isEmpty ? "Custom Skill" : cleanedName,
            description: description.trimmingCharacters(in: .whitespacesAndNewlines),
            instructions: instructions.trimmingCharacters(in: .whitespacesAndNewlines),
            enabled: enabled,
            builtIn: false
        )
        return try save(skill)
    }

    func setEnabled(_ enabled: Bool, id: String) throws {
        guard var skill = skill(id: id) else { throw SkillsStoreError.invalidID(id) }
        skill.enabled = enabled
        try save(skill)
    }

    func delete(id: String) throws {
        guard Self.isValidID(id) else { throw SkillsStoreError.invalidID(id) }
        if Self.isProtectedBuiltIn(id: id) {
            let name = Self.builtIns.first(where: { $0.id == id })?.name ?? id
            throw SkillsStoreError.protectedSkill(name)
        }
        SettingsDatabase.deleteSkill(id: id)
    }

    /// Imports a Markdown `SKILL.md` from disk into the SQLite skills table.
    /// Frontmatter `builtIn` is ignored; imported skills are always user skills.
    @discardableResult
    func importSkill(from url: URL) throws -> AgentSkill {
        migrateLegacySkillsIfNeeded()
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw SkillsStoreError.unreadable(error.localizedDescription)
        }
        guard let markdown = String(data: data, encoding: .utf8) else {
            throw SkillsStoreError.invalidMarkdown("the file is not UTF-8 Markdown text.")
        }
        let parsed = try Self.parseSkillMarkdown(markdown, id: "imported")
        let base = Self.slug(for: parsed.name.isEmpty ? url.deletingPathExtension().lastPathComponent : parsed.name)
        let id = uniqueID(from: base.isEmpty ? "skill" : base)
        let skill = AgentSkill(id: id, name: parsed.name.isEmpty ? id : parsed.name, description: parsed.description, instructions: parsed.instructions, enabled: true, builtIn: false)
        return try save(skill)
    }

    // MARK: - Parsing and serialization

    static func isValidID(_ id: String) -> Bool {
        id.range(of: #"^[a-z0-9][a-z0-9-]{0,63}$"#, options: .regularExpression) != nil
    }

    static func slug(for value: String) -> String {
        let lowered = value.lowercased()
        var result = ""
        var lastWasHyphen = false
        for scalar in lowered.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar), scalar.isASCII {
                result.unicodeScalars.append(scalar)
                lastWasHyphen = false
            } else if !lastWasHyphen, !result.isEmpty {
                result.append("-")
                lastWasHyphen = true
            }
        }
        while result.hasSuffix("-") { result.removeLast() }
        while result.hasPrefix("-") { result.removeFirst() }
        return String(result.prefix(48))
    }

    private func uniqueID(from base: String) -> String {
        let cleaned = base.isEmpty ? "skill" : base
        var candidate = cleaned
        var counter = 2
        while SettingsDatabase.skillExists(id: candidate) {
            candidate = "\(cleaned)-\(counter)"
            counter += 1
        }
        return candidate
    }

    /// Parses a SKILL.md file with simple YAML frontmatter (`---` fences,
    /// `key: value` lines) followed by the Markdown instructions body.
    static func parseSkillMarkdown(_ markdown: String, id: String) throws -> AgentSkill {
        guard isValidID(id) else { throw SkillsStoreError.invalidID(id) }
        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        guard let firstLineIndex = lines.firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else {
            throw SkillsStoreError.invalidMarkdown("the file is empty.")
        }
        guard lines[firstLineIndex].trimmingCharacters(in: .whitespaces) == "---" else {
            throw SkillsStoreError.invalidMarkdown("missing YAML frontmatter (start the file with ---).")
        }
        guard let closingIndex = lines[(firstLineIndex + 1)...].firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) else {
            throw SkillsStoreError.invalidMarkdown("frontmatter is not closed with ---.")
        }
        var fields: [String: String] = [:]
        for line in lines[(firstLineIndex + 1)..<closingIndex] {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            guard let colon = trimmed.firstIndex(of: ":") else { continue }
            let key = trimmed[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            var value = trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") {
                value = String(value.dropFirst().dropLast()).replacingOccurrences(of: "\\\"", with: "\"")
            } else if value.count >= 2, value.hasPrefix("'"), value.hasSuffix("'") {
                value = String(value.dropFirst().dropLast())
            }
            fields[key] = value
        }
        let body = lines[(closingIndex + 1)...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else {
            throw SkillsStoreError.invalidMarkdown("the skill has no instructions below the frontmatter.")
        }
        func boolValue(_ key: String, default defaultValue: Bool) -> Bool {
            guard let raw = fields[key]?.lowercased(), !raw.isEmpty else { return defaultValue }
            switch raw {
            case "true", "yes", "1", "on": return true
            case "false", "no", "0", "off": return false
            default: return defaultValue
            }
        }
        let name = (fields["name"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let description = (fields["description"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            throw SkillsStoreError.invalidMarkdown("frontmatter needs a non-empty name.")
        }
        return AgentSkill(
            id: id,
            name: name,
            description: description,
            instructions: body,
            enabled: boolValue("enabled", default: true),
            builtIn: boolValue("builtin", default: false)
        )
    }
    // MARK: - Prompt invocation and injection

    /// Slash tokens such as `/swiftdata-persistence` in the prompt. Matching is
    /// case-insensitive and accepts either the skill id or its slugified name.
    static func invocationTokens(in prompt: String) -> [String] {
        var tokens: [String] = []
        for raw in prompt.split(whereSeparator: { $0.isWhitespace }) {
            let cleaned = raw.trimmingCharacters(in: CharacterSet(charactersIn: ",.;:!?()[]{}\"'"))
            guard let first = cleaned.first, first == "/" || first == "@" else { continue }
            let lowered = cleaned.dropFirst().lowercased()
            // `@mcp:<server-id>` mentions are handled separately by MCPStore.
            guard !lowered.hasPrefix("mcp:"), lowered.count > 1 else { continue }
            let token = String(lowered)
            if token.range(of: #"^[a-z0-9][a-z0-9-]*$"#, options: .regularExpression) != nil, isValidID(token) {
                tokens.append(token)
            }
        }
        return tokens
    }

    static func matchesInvocation(_ skill: AgentSkill, token: String) -> Bool {
        token == skill.id || token == slug(for: skill.name)
    }

    /// Enabled skills plus any skill explicitly invoked with `/skill-id` or
    /// `@skill-id` in the prompt (invocation works even if the skill's toggle is off).
    func activeSkills(forPrompt prompt: String, from all: [AgentSkill]? = nil) -> [AgentSkill] {
        let skills = all ?? load()
        let tokens = Self.invocationTokens(in: prompt)
        let invoked = skills.filter { skill in tokens.contains(where: { Self.matchesInvocation(skill, token: $0) }) }
        let enabled = skills.filter(\.enabled)
        var seen = Set<String>()
        return (enabled + invoked).filter { seen.insert($0.id).inserted }
    }

    /// Removes `/skill-id` invocation tokens that refer to known skills while
    /// leaving the rest of the app idea untouched.
    func promptByStrippingInvocations(from prompt: String, skills: [AgentSkill]) -> String {
        let tokens = Self.invocationTokens(in: prompt)
        guard !tokens.isEmpty else { return prompt }
        let matched = Set(tokens.filter { token in
            skills.contains(where: { Self.matchesInvocation($0, token: token) })
        })
        guard !matched.isEmpty else { return prompt }
        var parts: [String] = []
        for raw in prompt.split(whereSeparator: { $0.isWhitespace }) {
            let cleaned = raw.trimmingCharacters(in: CharacterSet(charactersIn: ",.;:!?()[]{}\"'"))
            guard let first = cleaned.first, first == "/" || first == "@" else {
                parts.append(String(raw))
                continue
            }
            let lowered = cleaned.dropFirst().lowercased()
            if !lowered.hasPrefix("mcp:"), matched.contains(String(lowered)) {
                continue
            }
            parts.append(String(raw))
        }
        return parts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Formats active skills for the agent system prompt. Empty when none.
    static func promptSection(for skills: [AgentSkill]) -> String {
        guard !skills.isEmpty else { return "" }
        var lines = [
            "Agent Skills — user-enabled instructions for this app. Apply them to every file you return (the user's explicit app idea still wins if it conflicts with a skill):"
        ]
        for skill in skills {
            lines.append("")
            lines.append("### Skill: \(skill.name) (/\(skill.id))")
            if !skill.description.isEmpty { lines.append(skill.description) }
            lines.append(skill.instructions.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return lines.joined(separator: "\n")
    }
}
