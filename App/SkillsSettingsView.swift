import SwiftUI
import AppKit
import UniformTypeIdentifiers

extension Notification.Name {
    static let skillsChanged = Notification.Name("io.jphsystems.IOSBuildAssistant.skillsChanged")
}

/// Agent Skills settings tab: manage reusable SKILL.md instructions stored in
/// the skills table of the SQLite settings database.
@MainActor struct SkillsSettingsView: View {
    @Environment(\.appFontScale) private var appFontScale
    @Environment(\.appAccent) private var appAccent
    @State private var store = SkillsStore()
    @State private var skills: [AgentSkill] = []
    @State private var statusMessage: String?
    @State private var statusIsError = false
    @State private var showingEditor = false
    @State private var editingID: String?
    @State private var editorName = ""
    @State private var editorDescription = ""
    @State private var editorInstructions = ""
    @State private var editorEnabled = true
    @State private var editorBuiltIn = false
    @State private var editorError: String?
    @State private var showSkillsHelp = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                skillsPanel
                usagePanel
            }
            .padding(18)
            .frame(maxWidth: 1000, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .task { load() }
        .sheet(isPresented: $showingEditor) { editorSheet }
    }

    private func skillPill(icon: String, text: String) -> some View {
        Label(text, systemImage: icon)
            .appFont(.caption2, weight: .semibold)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.primary.opacity(0.05), in: Capsule())
    }

    private var skillsPanel: some View {
        panel("Agent Skills", icon: "book.closed.fill") {
            VStack(alignment: .leading, spacing: 11) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "book.closed.fill")
                        .foregroundStyle(appAccent)
                        .font(.system(size: 16 * appFontScale, weight: .semibold))
                        .frame(width: 28, height: 28)
                        .background(appAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Reusable instructions for your AI agent")
                            .appFont(.callout, weight: .semibold)
                        Text("Enable a skill to add its instructions to every Create with AI, Edit with AI and Fix with AI run. Type `/skill-id` in a prompt to use one for a single run, even when it is toggled off.")
                            .appFont(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 4)
                }
                HStack(spacing: 8) {
                    skillPill(icon: "checkmark.circle", text: "\(skills.filter(\.enabled).count) of \(skills.count) enabled")
                    skillPill(icon: "lock.fill", text: "\(skills.filter { SkillsStore.isProtectedBuiltIn(id: $0.id) }.count) protected")
                    skillPill(icon: "sparkles", text: "Applied automatically when enabled")
                    Spacer(minLength: 0)
                }
                DisclosureGroup(isExpanded: $showSkillsHelp) {
                    Text("Skills are reusable `SKILL.md` instructions stored in the SQLite settings database (skills table). Enabled skills are added to the coding agent's instructions during Create with AI; you can also invoke one with `/skill-name` in the app prompt (invocation works even when the toggle is off). Built-in starter skills are seeded automatically. iPhone Duo & Adaptive Layout, iPad Layout, Swift & SwiftUI Architecture and iOS Localization are protected built-ins: they can never be deleted (the trash button is hidden), are restored automatically if their rows are missing — including after a fresh install — and can be edited or disabled. The DeepSeek pack skills (DeepSeek Mode, DeepSeek Engineering Principles, DeepSeek Design Direction and DeepSeek Unslop) are standard deletable built-ins that are only injected when the selected provider/model is DeepSeek; they come back on a fresh first run after deletion. Reinstall Built-ins restores any deleted built-in skills without overwriting existing or edited rows. The other built-ins can be edited, disabled or deleted.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } label: {
                    Label("Built-in skills, protected rules and Reinstall", systemImage: "questionmark.circle")
                        .appFont(.caption, weight: .semibold)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 8) {
                    Button { startNewSkill() } label: {
                        Label("New Skill", systemImage: "plus")
                    }
                    .controlSize(.small)
                    Button { importSkill() } label: {
                        Label("Import…", systemImage: "square.and.arrow.down")
                    }
                    .controlSize(.small)
                    Button { reinstallBuiltIns() } label: {
                        Label("Reinstall Built-ins", systemImage: "arrow.clockwise")
                    }
                    .controlSize(.small)
                    .help("Reinstall deleted built-in skills (iPhone Duo & Adaptive Layout, Accessibility & VoiceOver, SwiftData Persistence, iPad Layout, Swift & SwiftUI Architecture, iOS Localization and the DeepSeek pack). Existing edited, disabled or enabled skills are kept.")
                    Spacer(minLength: 6)
                    Text("\(skills.filter(\.enabled).count) of \(skills.count) enabled")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                }

                if skills.isEmpty {
                    ContentUnavailableViewCompat(title: "No skills yet", systemImage: "book.closed", detail: "Create a skill or import a SKILL.md file.")
                } else {
                    ForEach(skills) { skill in
                        skillRow(skill)
                        if skill.id != skills.last?.id { Divider().opacity(0.6) }
                    }
                }
                if let statusMessage {
                    Label(statusMessage, systemImage: statusIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .appFont(.caption)
                        .foregroundStyle(statusIsError ? Color.orange : Color.green)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func skillRow(_ skill: AgentSkill) -> some View {
        let enabledBinding = Binding<Bool>(
            get: { skills.first(where: { $0.id == skill.id })?.enabled ?? skill.enabled },
            set: { newValue in setEnabled(newValue, skill) }
        )
        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 8) {
                Toggle("Enable \(skill.name)", isOn: enabledBinding)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .padding(.top, 2)
                    .accessibilityLabel("Enable \(skill.name)")
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(skill.name).appFont(.callout, weight: .semibold)
                        if skill.builtIn {
                            Text(SkillsStore.isProtectedBuiltIn(id: skill.id) ? "Built-in · Protected" : "Built-in")
                                .appFont(.caption2, weight: .semibold)
                                .foregroundStyle(appAccent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(appAccent.opacity(0.12), in: Capsule())
                        }
                        if SkillsStore.isDeepSeekOnlySkill(id: skill.id) {
                            Text("DeepSeek only")
                                .appFont(.caption2, weight: .semibold)
                                .foregroundStyle(.purple)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.purple.opacity(0.12), in: Capsule())
                                .help("Only injected when the selected provider or model is DeepSeek; skipped and logged for other models.")
                        }
                    }
                    Text("/\(skill.id)")
                        .font(.system(size: 10.5 * appFontScale, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    if !skill.description.isEmpty {
                        Text(skill.description)
                            .appFont(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text(skill.instructions)
                        .font(.system(size: 10.5 * appFontScale, design: .monospaced))
                        .foregroundStyle(.primary.opacity(0.65))
                        .lineLimit(2)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 4)
                Button("Edit") { startEditing(skill) }
                    .controlSize(.small)
                    .help("Edit \(skill.name)")
                if SkillsStore.isProtectedBuiltIn(id: skill.id) {
                    Image(systemName: "lock.fill")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .controlSize(.small)
                        .help("\(skill.name) is a protected built-in skill: it can never be deleted and is restored automatically if missing, including after a fresh install. You can edit or disable it.")
                        .accessibilityLabel("\(skill.name) is protected and cannot be deleted")
                } else {
                    Button(role: .destructive) { deleteSkill(skill) } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .help("Delete \(skill.name)")
                    .accessibilityLabel("Delete \(skill.name)")
                }
            }
        }
    }

    private var usagePanel: some View {
        panel("Using skills", icon: "sparkles") {
            VStack(alignment: .leading, spacing: 6) {
                Text("• Toggle a skill on to inject its instructions automatically into every Create with AI request.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                Text("• Type `/swiftdata-persistence` (or any skill id shown above) in the New Project prompt to apply that skill for one generation, even if it is toggled off.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                Text("• Agent output logs the active skills for every generation. The iPhone Duo adaptive-layout rules are also always part of the base system prompt. iPhone Duo & Adaptive Layout, iPad Layout, Swift & SwiftUI Architecture and iOS Localization are protected built-in skills: they cannot be deleted, are restored automatically when missing and ship enabled on fresh installs. The DeepSeek pack skills (ds-mode, ds-principles, ds-design and ds-unslop) are only applied when the selected provider/model is DeepSeek and are skipped for other models. Use Reinstall Built-ins to restore any deleted built-in skills.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var editorSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "book.closed.fill").foregroundStyle(appAccent)
                Text(editingID == nil ? "New Skill" : "Edit Skill").appFont(.title3, weight: .bold)
                if editorBuiltIn {
                    Text("Built-in")
                        .appFont(.caption2, weight: .semibold)
                        .foregroundStyle(appAccent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(appAccent.opacity(0.12), in: Capsule())
                }
                Spacer()
            }
            Text("SKILL.md frontmatter (name — description) followed by the instructions the agent receives.")
                .appFont(.caption)
                .foregroundStyle(.secondary)
            Text("Name").appFont(.caption, weight: .semibold).foregroundStyle(.secondary)
            TextField("Skill name", text: $editorName)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Skill name")
            Text("Description").appFont(.caption, weight: .semibold).foregroundStyle(.secondary)
            TextField("Short description", text: $editorDescription)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Skill description")
            Text("Instructions").appFont(.caption, weight: .semibold).foregroundStyle(.secondary)
            TextEditor(text: $editorInstructions)
                .appFont(.callout)
                .font(.system(size: 12 * appFontScale, design: .monospaced))
                .frame(minHeight: 260)
                .padding(4)
                .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.primary.opacity(0.12)))
                .accessibilityLabel("Skill instructions")
            Toggle("Enabled for Create with AI", isOn: $editorEnabled)
                .toggleStyle(.switch)
                .controlSize(.small)
            if let editorError {
                Label(editorError, systemImage: "exclamationmark.triangle.fill")
                    .appFont(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Spacer()
                Button("Cancel") { showingEditor = false }
                    .keyboardShortcut(.cancelAction)
                Button("Save Skill") { saveEditor() }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.accentColor)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 620)
    }

    private func execute(_ work: () throws -> String) {
        do {
            let message = try work()
            load()
            statusMessage = message
            statusIsError = false
            NotificationCenter.default.post(name: .skillsChanged, object: nil)
        } catch {
            statusMessage = error.localizedDescription
            statusIsError = true
        }
    }

    private func load() {
        skills = store.load()
    }

    private func setEnabled(_ enabled: Bool, _ skill: AgentSkill) {
        execute {
            try store.setEnabled(enabled, id: skill.id)
            return enabled ? "\(skill.name) enabled for Create with AI." : "\(skill.name) disabled."
        }
    }

    private func deleteSkill(_ skill: AgentSkill) {
        execute {
            try store.delete(id: skill.id)
            return "Deleted \(skill.name)."
        }
    }

    private func reinstallBuiltIns() {
        execute {
            let restored = store.restoreMissingBuiltIns()
            if restored == 0 {
                return "All built-in skills are already installed."
            }
            return "Reinstalled \(restored) built-in skill\(restored == 1 ? "" : "s")."
        }
    }

    private func startNewSkill() {
        editingID = nil
        editorName = ""
        editorDescription = ""
        editorInstructions = ""
        editorEnabled = true
        editorBuiltIn = false
        editorError = nil
        showingEditor = true
    }

    private func startEditing(_ skill: AgentSkill) {
        editingID = skill.id
        editorName = skill.name
        editorDescription = skill.description
        editorInstructions = skill.instructions
        editorEnabled = skill.enabled
        editorBuiltIn = skill.builtIn
        editorError = nil
        showingEditor = true
    }

    private func saveEditor() {
        editorError = nil
        do {
            if let editingID {
                let existing = store.skill(id: editingID)
                let updated = AgentSkill(id: editingID, name: editorName, description: editorDescription, instructions: editorInstructions, enabled: editorEnabled, builtIn: existing?.builtIn ?? editorBuiltIn)
                try store.save(updated)
                statusMessage = "Saved \(updated.name)."
            } else {
                let created = try store.create(name: editorName, description: editorDescription, instructions: editorInstructions, enabled: editorEnabled)
                statusMessage = "Created \(created.name) (/\(created.id))."
            }
            showingEditor = false
            load()
            statusIsError = false
            NotificationCenter.default.post(name: .skillsChanged, object: nil)
        } catch {
            editorError = error.localizedDescription
        }
    }

    private func importSkill() {
        let panel = NSOpenPanel()
        panel.message = "Choose a SKILL.md skill file"
        panel.prompt = "Import"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText, .plainText]
        if panel.runModal() == .OK, let url = panel.url {
            execute {
                let imported = try store.importSkill(from: url)
                return "Imported \(imported.name) (/\(imported.id))."
            }
        }
    }

    private func panel<Content: View>(_ title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Label(title, systemImage: icon).appFont(.headline)
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.042), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.09)))
    }
}

/// Small fallback empty state that avoids API availability issues.
private struct ContentUnavailableViewCompat: View {
    let title: String
    let systemImage: String
    let detail: String

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.system(size: 24))
                .foregroundStyle(.secondary)
            Text(title).appFont(.callout, weight: .semibold)
            Text(detail).appFont(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(18)
    }
}
