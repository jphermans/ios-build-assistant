import SwiftUI
import AppKit

struct AgentLessonEditorTarget: Identifiable {
    let id = UUID()
    var lesson: AgentLesson?
}

/// Settings → Automation → Session memory: deterministic capture plus
/// optional end-of-run lesson distillation, pin/edit/delete, manual add,
/// hybrid local semantic search, export/import and learning toggles.
@MainActor
struct AgentMemoryCenterView: View {
    @Environment(\.appFontScale) private var appFontScale
    @Environment(\.appAccent) private var appAccent
    @Environment(\.appTheme) private var appTheme

    @State private var lessons: [AgentLesson] = []
    @State private var learnEnabled = AgentLessonStore.isEnabled
    @State private var distillerEnabled = AgentLessonStore.distillerEnabled
    @State private var searchText = ""
    @State private var scopeFilter: AgentLessonScope? = nil
    @State private var showSuperseded = false
    @State private var semanticSearch = true
    @State private var editorTarget: AgentLessonEditorTarget?
    @State private var notice: String?
    @State private var noticeIsError = false

    private var filteredLessons: [AgentLesson] {
        AgentLessonStore.search(query: searchText, scope: scopeFilter, showSuperseded: showSuperseded, semantic: semanticSearch)
    }

    private var visibleLessons: [AgentLesson] {
        Array(filteredLessons.prefix(30))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "brain.head.profile")
                    .foregroundStyle(.teal)
                    .font(.system(size: 20 * appFontScale, weight: .semibold))
                Text("Session memory")
                    .font(.system(size: 19 * appFontScale, weight: .bold))
                Text("Local")
                    .font(.system(size: 11 * appFontScale, weight: .bold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Color.primary.opacity(0.08), in: Capsule())
            }
            Text("The agent remembers durable local facts between sessions. It automatically captures project conventions, tasks, build results and compiler fixes; after successful AI runs an optional helper using the same provider and model can distill up to 5 higher-level lessons with confidence and replace older similar lower-confidence memories. This Memory Center adds pin/edit/add/delete, local keyword + semantic search, and JSON export/import. Relevant memories are injected into the next Create/Edit/Fix with AI run as a “LEARNED SESSION MEMORY” section and the live log shows “Recalled N session memories: …”. Project memories never leak to other projects; all text is secret-redacted; no API keys are stored.")
                .font(.system(size: 13 * appFontScale))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Toggle(isOn: $learnEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Learn and recall from AI sessions").font(.system(size: 15 * appFontScale, weight: .semibold))
                    Text("Master switch for automatic capture/recall and end-of-run lesson distillation. Off stops learning, distillation and prompt injection.")
                        .font(.system(size: 13 * appFontScale)).foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.switch)
            .onChange(of: learnEnabled) { _, value in
                AgentLessonStore.isEnabled = value
                notice = value ? "Session memory is on." : "Session memory is off — nothing is captured, distilled or recalled."
                noticeIsError = false
                reload()
            }

            Toggle(isOn: $distillerEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Distill higher-level lessons after AI runs").font(.system(size: 14 * appFontScale, weight: .semibold))
                    Text("Uses the same provider and model as the run to extract up to 5 higher-level lessons with confidence and superseding. Runs after Create/Edit/Fix without blocking; failures never affect the task.")
                        .font(.system(size: 12.5 * appFontScale)).foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.switch)
            .disabled(!learnEnabled)
            .onChange(of: distillerEnabled) { _, value in
                AgentLessonStore.distillerEnabled = value
                notice = value ? "Lesson distillation is on — the next AI run will also distill lessons." : "Lesson distillation is off — only automatic capture from edits, builds and fixes runs."
                noticeIsError = false
            }

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search title, text, tags or project…", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 13 * appFontScale))
                Picker("Scope", selection: $scopeFilter) {
                    Text("All scopes").tag(AgentLessonScope?.none)
                    ForEach(AgentLessonScope.allCases) { scope in
                        Text(scope.displayName).tag(AgentLessonScope?.some(scope))
                    }
                }
                .labelsHidden()
                .frame(width: 140)
                Toggle("Semantic", isOn: $semanticSearch)
                    .toggleStyle(.checkbox)
                    .help("Combine keyword matching with local NaturalLanguage sentence-embedding similarity; falls back to lexical when embeddings are unavailable")
                Toggle("Show superseded", isOn: $showSuperseded)
                    .toggleStyle(.checkbox)
                    .help("Include older memories that were superseded by a newer, more confident lesson")
            }

            HStack(spacing: 8) {
                Button {
                    editorTarget = AgentLessonEditorTarget(lesson: nil)
                } label: { Label("Add Memory", systemImage: "plus") }
                    .controlSize(.small)
                Button { exportMemory() } label: { Label("Export Memory…", systemImage: "square.and.arrow.up") }
                    .controlSize(.small)
                    .help("Save all learned memories to a JSON file (secrets already redacted)")
                Button { importMemory() } label: { Label("Import Memory…", systemImage: "square.and.arrow.down") }
                    .controlSize(.small)
                    .help("Merge a previously exported memory JSON file; newer entries update matching keys")
                Spacer()
                Text("\(lessons.count) stored · \(lessons.filter { $0.isPinned }.count) pinned · \(lessons.filter { $0.isSuperseded }.count) superseded")
                    .font(.system(size: 12 * appFontScale)).foregroundStyle(.secondary)
                Button("Clear All Memory") {
                    AgentLessonStore.clear()
                    notice = "Cleared all learned session memories."
                    noticeIsError = false
                    reload()
                }
                .controlSize(.small)
                .disabled(lessons.isEmpty)
            }

            if let notice {
                Label(notice, systemImage: noticeIsError ? "exclamationmark.triangle.fill" : "checkmark.circle")
                    .font(.system(size: 12.5 * appFontScale))
                    .foregroundStyle(noticeIsError ? .orange : .green)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if lessons.isEmpty {
                Text("No session memories yet. Apply an Edit with AI, create an app, finish a build or run Fix with AI to capture lessons automatically; lesson distillation adds higher-level lessons after AI applies.")
                    .font(.system(size: 13 * appFontScale)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if visibleLessons.isEmpty {
                Text("No memories match the current search/filter.")
                    .font(.system(size: 13 * appFontScale)).foregroundStyle(.secondary)
            } else {
                if filteredLessons.count > visibleLessons.count {
                    Text("Showing top \(visibleLessons.count) of \(filteredLessons.count) matching memories — refine the search to narrow further.")
                        .font(.system(size: 11.5 * appFontScale)).foregroundStyle(.secondary)
                }
                ForEach(visibleLessons) { lesson in
                    lessonRow(lesson)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.15)))
        .onAppear { reload() }
        .onReceive(NotificationCenter.default.publisher(for: .agentLessonsChanged)) { _ in reload() }
        .sheet(item: $editorTarget) { target in
            AgentLessonEditorSheet(original: target.lesson) {
                reload()
                notice = target.lesson == nil ? "Added a manual memory." : "Updated the memory."
                noticeIsError = false
            }
        }
    }

    private func lessonRow(_ lesson: AgentLesson) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Button {
                AgentLessonStore.togglePinned(id: lesson.id)
                reload()
            } label: {
                Image(systemName: lesson.isPinned ? "pin.fill" : "pin")
                    .foregroundStyle(lesson.isPinned ? .orange : .secondary)
            }
            .buttonStyle(.borderless)
            .help(lesson.isPinned ? "Unpin this memory (pinned memories get a recall boost and are protected from superseding)" : "Pin this memory (recall boost; protected from superseding)")

            Image(systemName: icon(for: lesson))
                .foregroundStyle(lesson.scope == .project ? appTheme.accentColor : .orange)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(lesson.title).font(.system(size: 13.5 * appFontScale, weight: .semibold)).lineLimit(1)
                    if lesson.isPinned { badge("PINNED", color: .orange) }
                    if lesson.isSuperseded { badge("SUPERSEDED", color: .secondary) }
                }
                Text(lesson.text)
                    .font(.system(size: 12 * appFontScale))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(lesson.scope.displayName)\(lesson.projectName.isEmpty ? "" : " · \(lesson.projectName)") · \(lesson.source.displayName) · \(Int(lesson.confidence * 100))% · used \(lesson.useCount)×" + (lesson.tags.isEmpty ? "" : " · \(lesson.tags.prefix(5).joined(separator: ", "))"))
                    .font(.system(size: 11 * appFontScale)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            Button("Edit") { editorTarget = AgentLessonEditorTarget(lesson: lesson) }
                .controlSize(.small)
            Button(role: .destructive) {
                AgentLessonStore.delete(id: lesson.id)
                notice = "Deleted “\(lesson.title)”."
                noticeIsError = false
                reload()
            } label: { Image(systemName: "trash") }
            .buttonStyle(.borderless)
            .help("Delete this memory (and any older memory superseded by it)")
        }
        .padding(8)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.primary.opacity(0.10)))
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 9.5 * appFontScale, weight: .bold))
            .foregroundStyle(color)
            .padding(.horizontal, 5).padding(.vertical, 1.5)
            .background(color.opacity(0.12), in: Capsule())
    }

    private func icon(for lesson: AgentLesson) -> String {
        switch lesson.source {
        case .build: return "hammer.fill"
        case .fix: return "wrench.and.screwdriver.fill"
        case .convention: return "text.book.closed.fill"
        case .distilled: return "sparkles"
        case .manual: return "hand.point.up.left.fill"
        case .prompt: return "text.bubble.fill"
        }
    }

    private func reload() {
        lessons = AgentLessonStore.load()
        learnEnabled = AgentLessonStore.isEnabled
        distillerEnabled = AgentLessonStore.distillerEnabled
    }

    private func exportMemory() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "ios-build-assistant-memory.json"
        panel.message = "Export learned session memories (secret-redacted JSON)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try AgentLessonStore.exportData()
            try data.write(to: url, options: .atomic)
            notice = "Exported \(lessons.count) memor\(lessons.count == 1 ? "y" : "ies") to \(url.lastPathComponent)."
            noticeIsError = false
        } catch {
            notice = "Export failed: \(error.localizedDescription)"
            noticeIsError = true
        }
    }

    private func importMemory() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "Import a JSON memory export and merge it with local memories"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            let result = AgentLessonStore.importData(data)
            notice = "Imported \(result.imported) new and updated \(result.updated) existing memories."
            noticeIsError = false
            reload()
        } catch {
            notice = "Import failed: \(error.localizedDescription)"
            noticeIsError = true
        }
    }
}

@MainActor
struct AgentLessonEditorSheet: View {
    let original: AgentLesson?
    var onSaved: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @Environment(\.appFontScale) private var appFontScale
    @State private var title: String
    @State private var text: String
    @State private var scope: AgentLessonScope
    @State private var tagsText: String
    @State private var confidence: Double
    @State private var pinned: Bool
    @State private var projectName: String
    @State private var projectFolder: String
    @State private var errorMessage: String?

    init(original: AgentLesson?, onSaved: @escaping () -> Void = {}) {
        self.original = original
        self.onSaved = onSaved
        _title = State(initialValue: original?.title ?? "")
        _text = State(initialValue: original?.text ?? "")
        _scope = State(initialValue: original?.scope ?? .global)
        _tagsText = State(initialValue: original?.tags.joined(separator: ", ") ?? "")
        _confidence = State(initialValue: original?.confidence ?? 0.85)
        _pinned = State(initialValue: original?.isPinned ?? true)
        _projectName = State(initialValue: original?.projectName ?? "")
        _projectFolder = State(initialValue: original?.projectFolder ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(original == nil ? "Add Memory" : "Edit Memory")
                .appFont(.title3, weight: .bold)
            Text("Memories are local, secret-redacted facts injected into future AI runs for matching projects/tags. Current request always wins.")
                .appFont(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            TextField("Title", text: $title)
                .textFieldStyle(.roundedBorder)
            Text("Fact or rule").font(.system(size: 12 * appFontScale, weight: .semibold)).foregroundStyle(.secondary)
            TextEditor(text: $text)
                .font(.system(size: 13 * appFontScale))
                .frame(minHeight: 110, maxHeight: 180)
                .padding(3)
                .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
            HStack(spacing: 10) {
                Picker("Scope", selection: $scope) {
                    ForEach(AgentLessonScope.allCases) { item in Text(item.displayName).tag(item) }
                }
                .frame(maxWidth: 190)
                Toggle("Pinned", isOn: $pinned)
                    .toggleStyle(.checkbox)
                Spacer()
                Text("Confidence \(Int(confidence * 100))%").font(.system(size: 12 * appFontScale)).foregroundStyle(.secondary)
                Slider(value: $confidence, in: 0...1).frame(width: 130)
            }
            TextField("Tags (comma separated: swiftui, build, tests)", text: $tagsText)
                .textFieldStyle(.roundedBorder)
            if scope == .project {
                HStack(spacing: 8) {
                    TextField("Project name", text: $projectName).textFieldStyle(.roundedBorder)
                    TextField("Project folder path (optional)", text: $projectFolder).textFieldStyle(.roundedBorder)
                        .font(.system(size: 12 * appFontScale, design: .monospaced))
                }
            }
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .appFont(.caption).foregroundStyle(.orange)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(original == nil ? "Add Memory" : "Save Changes") { save() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 620)
    }

    private func save() {
        let cleanedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedTitle.isEmpty, !cleanedText.isEmpty else {
            errorMessage = "Enter both a title and the fact/rule text."
            return
        }
        let tags = tagsText.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if var existing = original {
            existing.title = cleanedTitle
            existing.text = cleanedText
            existing.scope = scope
            existing.tags = tags
            existing.confidence = confidence
            existing.pinned = pinned
            existing.projectName = projectName.trimmingCharacters(in: .whitespacesAndNewlines)
            existing.projectFolder = projectFolder.trimmingCharacters(in: .whitespacesAndNewlines)
            guard AgentLessonStore.update(existing) != nil else {
                errorMessage = "Could not update this memory."
                return
            }
        } else {
            let folder = projectFolder.trimmingCharacters(in: .whitespacesAndNewlines)
            let url = folder.isEmpty ? nil : URL(fileURLWithPath: folder)
            guard AgentLessonStore.addManual(
                title: cleanedTitle,
                text: cleanedText,
                scope: scope,
                projectFolder: url,
                projectName: projectName.trimmingCharacters(in: .whitespacesAndNewlines),
                tags: tags,
                confidence: confidence,
                pinned: pinned
            ) != nil else {
                errorMessage = "Could not add this memory."
                return
            }
        }
        onSaved()
        dismiss()
    }
}
