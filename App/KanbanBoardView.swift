import SwiftUI
import UniformTypeIdentifiers

/// Drag payload for Kanban cards. Stays in-process (custom exported UTType) so
/// Finder text drops never land on the board.
struct KanbanTaskTransfer: Codable, Transferable {
    let taskID: String
    let columnRaw: String

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .iosbaKanbanTask)
    }
}

extension UTType {
    static let iosbaKanbanTask = UTType(exportedAs: "io.jphsystems.IOSBuildAssistant.kanban-task")
}

/// Per-project Kanban board with the Autonomous AI Queue — Advanced mode only.
/// Four compact columns fit inside the single 1400pt window without horizontal
/// scrolling. Drag cards between columns / reorder within a column (disabled
/// while the queue runs), run one card with Run Now, revert a card's snapshot,
/// or run every Ready for AI card in board order with Run Queue.
@MainActor struct KanbanBoardView: View {
    @Environment(\.colorScheme) private var appearance
    @Environment(\.appTheme) private var appTheme
    @Environment(\.appAccent) private var appAccent
    @Environment(\.appFontScale) private var appFontScale

    let project: URL
    let onClose: () -> Void

    @StateObject private var store: KanbanStore
    @StateObject private var runner: KanbanQueueRunner

    @State private var editingTask: KanbanTask?
    @State private var showingNewTask = false
    @State private var newTaskColumn: KanbanColumn = .backlog
    @State private var dropTargetColumn: KanbanColumn?
    @State private var notice: String?
    @State private var showingWIP = false
    @State private var showingClearDone = false
    @State private var clearDoneCount = 0
    @State private var wipLimits: [KanbanColumn: Int] = [:]

    init(project: URL, onClose: @escaping () -> Void) {
        self.project = project
        self.onClose = onClose
        let folder = project.deletingLastPathComponent()
        let projectID = KanbanStore.projectID(for: folder)
        let store = KanbanStore(projectId: projectID)
        _store = StateObject(wrappedValue: store)
        _runner = StateObject(wrappedValue: KanbanQueueRunner(store: store, projectFolder: folder))
    }

    var projectFolder: URL { project.deletingLastPathComponent() }

    var projectName: String {
        let yml = (try? String(contentsOf: projectFolder.appendingPathComponent("project.yml"), encoding: .utf8)) ?? ""
        return UnitTestSupport.projectName(inProjectYML: yml) ?? projectFolder.lastPathComponent
    }

    var lastPlanText: String {
        let plan = AgentPlanStore.load(folder: projectFolder)
        guard !plan.isEmpty else { return "" }
        return plan.map { "- [ ] \($0)" }.joined(separator: "\n")
    }

    var canvas: Color { appTheme.canvas(for: appearance) }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            controls
            Divider()
            board
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(canvas)
        .sheet(item: $editingTask) { task in
            KanbanTaskEditorView(existing: task, defaultColumn: task.column) { title, prompt, column, priority, modelOverride in
                var updated = task
                updated.title = title
                updated.prompt = prompt
                let columnChanged = updated.column != column
                updated.column = column
                updated.priority = priority
                updated.modelOverride = modelOverride
                if columnChanged {
                    updated.sortOrder = (store.tasks(in: column).map(\.sortOrder).max() ?? -1) + 1
                }
                _ = store.update(updated)
            }
        }
        .sheet(isPresented: $showingNewTask) {
            KanbanTaskEditorView(existing: nil, defaultColumn: newTaskColumn) { title, prompt, column, priority, modelOverride in
                if var created = store.add(title: title, prompt: prompt, column: column, priority: priority) {
                    created.modelOverride = modelOverride
                    _ = store.update(created)
                    notice = "Added “\(title)” to \(column.title)."
                }
            }
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 10) {
            Label("Kanban", systemImage: "rectangle.3.group")
                .appFont(.title3, weight: .bold)
                .foregroundStyle(appAccent)
                .fixedSize(horizontal: true, vertical: false)
            Text(projectName)
                .appFont(.callout, weight: .semibold)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            countChip(.backlog, value: store.tasks(in: .backlog).count)
            countChip(.readyForAI, value: store.tasks(in: .readyForAI).count)
            countChip(.inProgress, value: store.tasks(in: .inProgress).count)
            countChip(.done, value: store.tasks(in: .done).count)
            Spacer(minLength: 8)
            Button {
                wipLimits = Dictionary(uniqueKeysWithValues: KanbanColumn.allCases.map { ($0, KanbanWIP.limit(for: $0) ?? 0) })
                showingWIP = true
            } label: {
                Label("WIP", systemImage: "slider.horizontal.3")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Work-in-progress limits per column (0 = no limit); moves into a full column are blocked.")
            .accessibilityLabel("Work in progress limits")
            .popover(isPresented: $showingWIP) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("WIP limits").appFont(.callout, weight: .semibold)
                    Text("Maximum cards per column. 0 means no limit; Done is never limited.")
                        .appFont(.caption2).foregroundStyle(.secondary)
                    ForEach(KanbanColumn.allCases.filter { $0 != .done }) { column in
                        Stepper(value: Binding(
                            get: { wipLimits[column] ?? 0 },
                            set: { newValue in
                                wipLimits[column] = newValue
                                KanbanWIP.setLimit(newValue, for: column)
                            }
                        ), in: 0...20) {
                            Text("\(column.title): \((wipLimits[column] ?? 0) == 0 ? "no limit" : "max \(wipLimits[column] ?? 0)")")
                                .appFont(.caption)
                        }
                    }
                    Button("Close") { showingWIP = false }
                        .controlSize(.small)
                }
                .padding(14)
                .frame(width: 280)
            }
            Button {
                newTaskColumn = .backlog
                showingNewTask = true
            } label: {
                Label("New Task", systemImage: "plus")
            }
            .buttonStyle(.bordered)
            .tint(appAccent)
            .help("Add a card to the Backlog with a title and an AI prompt.")
            .accessibilityLabel("New Kanban task")
            Button {
                let imported = store.importFromPlan(lastPlanText)
                notice = imported > 0
                    ? "Imported \(imported) card\(imported == 1 ? "" : "s") from the last AI plan into Backlog."
                    : "All items from the last AI plan are already on the board."
            } label: {
                Label("Import from Last AI Plan", systemImage: "doc.on.clipboard")
            }
            .buttonStyle(.bordered)
            .fixedSize(horizontal: true, vertical: false)
            .disabled(lastPlanText.isEmpty || runner.isRunningQueue)
            .help(lastPlanText.isEmpty
                  ? "No <plan> yet — run Edit with AI once and the plan checklist can be imported as Backlog cards."
                  : "Import the checklist items from the last AI <plan> as Backlog cards (duplicates are skipped).")
            .accessibilityLabel("Import plan checklist into Kanban")
            Button {
                onClose()
            } label: {
                Label("Close", systemImage: "xmark.circle")
            }
            .buttonStyle(.bordered)
            .disabled(runner.isRunningQueue)
            .help(runner.isRunningQueue ? "Stop the queue before closing the board." : "Return to Build & Install.")
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("Close Kanban board")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(appAccent.opacity(0.07))
    }

    private func countChip(_ column: KanbanColumn, value: Int) -> some View {
        HStack(spacing: 4) {
            Image(systemName: column.icon)
                .font(.system(size: 9 * appFontScale, weight: .semibold))
            Text("\(column.title) \(value)")
                .appFont(.caption2, weight: .semibold)
                .lineLimit(1)
        }
        .foregroundStyle(columnTint(column))
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(columnTint(column).opacity(0.10), in: Capsule())
        .overlay(Capsule().strokeBorder(columnTint(column).opacity(0.24)))
        .fixedSize(horizontal: true, vertical: false)
    }

    // MARK: - Queue controls

    private var controls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                let ready = store.readyCount
                Button { runner.runQueue() } label: {
                    Label("Run Queue (\(ready) ready)", systemImage: "play.circle.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(appAccent)
                .controlSize(.small)
                .disabled(ready == 0 || runner.isRunningQueue)
                .help(ready == 0
                      ? "Move cards to Ready for AI to enable the queue (drag them or use the card menu)."
                      : "Run the \(ready) Ready for AI card\(ready == 1 ? "" : "s") one by one in board order with build verification between tasks.")
                .accessibilityLabel("Run AI queue, \(ready) ready")

                Toggle("Verify build after each task", isOn: Binding(
                    get: { runner.verifyBuildAfterEachTask },
                    set: { runner.setVerifyBuildAfterEachTask($0) }
                ))
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .disabled(runner.isRunningQueue)
                .help("Run a Simulator Debug xcodebuild check after every applied card. A failing verification returns the card to Ready for AI with the error and halts the queue.")
                .accessibilityLabel("Verify build after each task")

                Stepper(value: Binding(
                    get: { runner.autoFixAttempts },
                    set: { runner.setAutoFixAttempts($0) }
                ), in: 0...KanbanQueueRunner.maximumAutoFixAttempts) {
                    Text("Auto-fix \(runner.autoFixAttempts)")
                        .appFont(.caption)
                        .foregroundStyle(runner.verifyBuildAfterEachTask ? .secondary : .tertiary)
                }
                .controlSize(.small)
                .disabled(!runner.verifyBuildAfterEachTask || runner.isRunningQueue)
                .help("When the verification build fails, ask the AI to fix the compiler errors this many times before halting the queue (0 = halt immediately). Each fix is backed up separately; Revert restores the pre-card state.")
                .accessibilityLabel("Auto-fix attempts after a failed verification build")

                Toggle("Continue on failure", isOn: Binding(
                    get: { runner.continueOnFailure },
                    set: { runner.setContinueOnFailure($0) }
                ))
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .disabled(runner.isRunningQueue)
                .help("Off (default): the queue halts at the first failing card. On: the failed card stays in Ready for AI with its error badge and Revert button, and the queue continues with the next card.")
                .accessibilityLabel("Continue with the next card when one fails")

                Toggle("Git branch per task", isOn: Binding(
                    get: { runner.gitBranchPerTask },
                    set: { runner.setGitBranchPerTask($0) }
                ))
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .disabled(runner.isRunningQueue)
                .help("For git repositories with a clean working tree: run each card on its own kanban/<slug> branch. Done keeps the branch and offers Merge; a failed or stopped card deletes the branch and returns to the base branch. Non-git projects keep using snapshots.")
                .accessibilityLabel("Git branch per task")

                Spacer(minLength: 8)

                if runner.isRunningQueue {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(queueProgressText)
                                .appFont(.caption, weight: .semibold)
                                .lineLimit(1)
                            Text(runner.activePhase ?? "Working…")
                                .appFont(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Button { runner.stopQueue() } label: {
                            Label("Stop Queue", systemImage: "stop.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                        .controlSize(.small)
                        .keyboardShortcut(".", modifiers: [.command])
                        .help("Cancel the active AI request and terminate xcodebuild (SIGTERM, then SIGKILL). The active card returns to Ready for AI and the queue halts.")
                        .accessibilityLabel("Stop AI queue")
                    }
                } else if let message = runner.lastQueueMessage ?? notice {
                    HStack(spacing: 6) {
                        Image(systemName: message.localizedCaseInsensitiveContains("halt") || message.localizedCaseInsensitiveContains("fail") ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .foregroundStyle(message.localizedCaseInsensitiveContains("halt") || message.localizedCaseInsensitiveContains("fail") ? Color.orange : Color.green)
                            .font(.system(size: 11 * appFontScale))
                        Text(message)
                            .appFont(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .truncationMode(.tail)
                    }
                    .help(message)
                }
                Button {
                    runner.isLogExpanded.toggle()
                } label: {
                    Label(runner.isLogExpanded ? "Hide Log" : "Live Log", systemImage: "terminal")
                }
                .controlSize(.small)
                .disabled(runner.logLines.isEmpty)
                .help("Show or hide the live log stream of the queue runner (AI output, apply steps, verification build).")
            }
            if runner.isLogExpanded {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(runner.logLines.enumerated()), id: \.offset) { index, line in
                                Text(line)
                                    .font(.system(size: 10 * appFontScale, design: .monospaced))
                                    .foregroundStyle(line.localizedCaseInsensitiveContains("fail") || line.localizedCaseInsensitiveContains("error") ? Color.red : Color.primary.opacity(0.85))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .id(index)
                            }
                        }
                        .padding(8)
                    }
                    .frame(height: 104)
                    .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.primary.opacity(0.10)))
                    .onChange(of: runner.logLines.count) { _, count in
                        guard count > 0 else { return }
                        withAnimation(.linear(duration: 0.08)) { proxy.scrollTo(count - 1, anchor: .bottom) }
                    }
                }
                .help("Live output of the active card: AI agent output, file apply summary, backup snapshot and the verification build result.")
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
    }

    private var queueProgressText: String {
        let total = max(runner.totalQueueCount, 1)
        let current = min(runner.completedCount + 1, total)
        let title = runner.currentTaskTitle ?? "…"
        return "Running task \(current) of \(total): \(title)…"
    }

    // MARK: - Board

    private var board: some View {
        HStack(alignment: .top, spacing: 10) {
            ForEach(KanbanColumn.allCases) { column in
                columnView(column)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .confirmationDialog(
            clearDoneCount == 1 ? "Clear 1 Done card?" : "Clear \(clearDoneCount) Done cards?",
            isPresented: $showingClearDone,
            titleVisibility: .visible
        ) {
            Button("Clear Done", role: .destructive) {
                let cleared = store.clearDone()
                notice = cleared == 1 ? "Cleared 1 Done card from the board." : "Cleared \(cleared) Done cards from the board."
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The cards are removed from the board. Their AI snapshots stay available under Backup & Sync → Browse AI Snapshots, and git branches are not deleted.")
        }
    }

    private func columnView(_ column: KanbanColumn) -> some View {
        let items = store.tasks(in: column)
        let tint = columnTint(column)
        let targeted = dropTargetColumn == column
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: column.icon)
                    .font(.system(size: 11 * appFontScale, weight: .semibold))
                    .foregroundStyle(tint)
                Text(column.title)
                    .appFont(.subheadline, weight: .semibold)
                    .lineLimit(1)
                    .help(columnHelp(column))
                Spacer(minLength: 4)
                Text(KanbanWIP.limit(for: column).map { "\(items.count)/\($0)" } ?? "\(items.count)")
                    .font(.system(size: 10 * appFontScale, weight: .bold, design: .rounded))
                    .foregroundStyle(KanbanWIP.limit(for: column).map { items.count >= $0 ? Color.orange : tint } ?? tint)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(tint.opacity(0.14), in: Capsule())
                if column == .done && !items.isEmpty {
                    Button {
                        clearDoneCount = items.count
                        showingClearDone = true
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 10 * appFontScale, weight: .semibold))
                    }
                    .buttonStyle(.borderless)
                    .disabled(runner.isRunningQueue)
                    .help("Clear all Done cards from the board. Their AI snapshots stay under Backup & Sync → Browse AI Snapshots.")
                    .accessibilityLabel("Clear Done cards")
                }
                Button {
                    newTaskColumn = column
                    showingNewTask = true
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 10 * appFontScale, weight: .bold))
                }
                .buttonStyle(.borderless)
                .help("Add a card to \(column.title)")
                .accessibilityLabel("Add card to \(column.title)")
            }
            .padding(.horizontal, 4)

            ScrollView(.vertical, showsIndicators: true) {
                VStack(spacing: 8) {
                    ForEach(items) { task in
                        cardView(task)
                    }
                    if items.isEmpty {
                        Text(column == .readyForAI ? "Drag cards here to queue them for the AI." : "No cards in \(column.title).")
                            .appFont(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 16)
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 6)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(tint.opacity(targeted ? 0.14 : 0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(targeted ? tint.opacity(0.75) : tint.opacity(0.20), lineWidth: targeted ? 1.6 : 1)
            )
            .dropDestination(for: KanbanTaskTransfer.self) { items, _ in
                handleDrop(items, into: column, before: nil)
            } isTargeted: { isTargeted in
                if runner.isRunningQueue { return }
                if isTargeted {
                    dropTargetColumn = column
                } else if dropTargetColumn == column {
                    dropTargetColumn = nil
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(column.title) column, \(items.count) card\(items.count == 1 ? "" : "s")")
    }

    private func columnHelp(_ column: KanbanColumn) -> String {
        switch column {
        case .backlog: return "Backlog — tasks you are not ready to run yet. Nothing here runs with Run Queue; Run Now on a card still runs that one card."
        case .readyForAI: return "Ready for AI — queued tasks. Run Queue runs these cards top to bottom with the AI and verification build."
        case .inProgress: return "In Progress — the card the AI Queue is working on right now (moves to Done when it succeeds)."
        case .done: return "Done — finished cards. Revert restores the AI snapshot; Merge applies a card's git branch."
        }
    }

    private func handleDrop(_ items: [KanbanTaskTransfer], into column: KanbanColumn, before beforeTaskID: String? = nil) -> Bool {
        guard !runner.isRunningQueue else { return false }
        if let limit = KanbanWIP.limit(for: column), column != .done {
            let incoming = items.filter { store.task(id: $0.taskID)?.column != column }.count
            let existing = store.tasks(in: column).count
            if incoming > 0 && existing + incoming > limit {
                notice = "WIP limit reached for \(column.title) (max \(limit)). Move a card out first."
                return false
            }
        }
        var moved = false
        for item in items {
            if store.move(taskID: item.taskID, to: column, before: beforeTaskID) {
                moved = true
            }
        }
        if moved {
            dropTargetColumn = nil
            notice = nil
        }
        return moved
    }

    // MARK: - Card

    @ViewBuilder
    private func cardView(_ task: KanbanTask) -> some View {
        if runner.isRunningQueue {
            cardBody(task)
        } else {
            cardBody(task)
                .contentShape(Rectangle())
                .draggable(KanbanTaskTransfer(taskID: task.id, columnRaw: task.column.rawValue)) {
                    cardBody(task).frame(width: 220)
                }
                .dropDestination(for: KanbanTaskTransfer.self) { items, _ in
                    handleDrop(items, into: task.column, before: task.id)
                }
        }
    }

    private func cardBody(_ task: KanbanTask) -> some View {
        let isActive = runner.isRunningQueue && (runner.currentTaskId == task.id)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                priorityBadge(task.priority)
                Spacer(minLength: 2)
                if isActive {
                    Text("Working…")
                        .appFont(.caption2, weight: .semibold)
                        .foregroundStyle(appAccent)
                } else {
                    Text(KanbanStore.compactTimestamp(task.updatedAt))
                        .appFont(.caption2)
                        .foregroundStyle(.tertiary)
                        .help("Last updated \(task.updatedAt)")
                        .accessibilityLabel("Last updated \(KanbanStore.compactTimestamp(task.updatedAt))")
                }
            }
            Text(task.title)
                .appFont(.callout, weight: .semibold)
                .multilineTextAlignment(.leading)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !task.promptPreview.isEmpty {
                Text(task.promptPreview)
                    .appFont(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let error = task.lastError, !error.isEmpty {
                HStack(alignment: .top, spacing: 4) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 9 * appFontScale))
                        .foregroundStyle(.red)
                    Text(error)
                        .appFont(.caption2)
                        .foregroundStyle(.red)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .help(task.lastError ?? "")
            }
            if task.column == .done, let summary = task.lastSummary, !summary.isEmpty {
                let files = task.changedFiles ?? []
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 9 * appFontScale))
                        .foregroundStyle(.green)
                    Text(summary)
                        .appFont(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(files.isEmpty ? summary : "\(summary)\nChanged files:\n" + files.joined(separator: "\n"))
                .accessibilityLabel("Run result: \(summary)")
            }
            if let branch = task.branch, !branch.isEmpty {
                Label(branch, systemImage: "arrow.triangle.branch")
                    .appFont(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help(task.column == .done ? "Branch created for this card — press Merge to merge it into the current branch." : "Branch created for this card.")
            }
            HStack(spacing: 6) {
                if task.column == .backlog || task.column == .readyForAI {
                    Button {
                        runner.runSingle(taskID: task.id)
                    } label: {
                        Label("Run Now", systemImage: "play.fill")
                    }
                    .controlSize(.mini)
                    .disabled(runner.isRunningQueue)
                    .help("Run this card now with its chosen provider/model (or the project's remembered one), then verify the build (if enabled).")
                    .accessibilityLabel("Run \(task.title) now")
                }
                if let timestamp = task.backupTimestamp, !timestamp.isEmpty {
                    Button {
                        revert(task)
                    } label: {
                        Label("Revert", systemImage: "arrow.uturn.backward")
                    }
                    .controlSize(.mini)
                    .disabled(runner.isRunningQueue)
                    .help("Restore the files this card changed from its ProjectBackupStore snapshot and return the card to Ready for AI.")
                    .accessibilityLabel("Revert changes of \(task.title)")
                }
                if task.column == .done, let branch = task.branch, !branch.isEmpty {
                    Button {
                        merge(task)
                    } label: {
                        Label("Merge", systemImage: "arrow.triangle.merge")
                    }
                    .controlSize(.mini)
                    .disabled(runner.isRunningQueue)
                    .help("Merge \(branch) into the currently checked-out branch, then clear the card's branch.")
                    .accessibilityLabel("Merge branch of \(task.title)")
                }
                Spacer(minLength: 0)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isActive ? appAccent.opacity(0.65) : Color.primary.opacity(0.10), lineWidth: isActive ? 1.4 : 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contextMenu {
            Button("Edit…") { editingTask = task }
            Button("Duplicate") { _ = store.duplicate(id: task.id) }
            if task.column != .backlog {
                Button("Move to Backlog") { _ = store.setColumn(id: task.id, to: .backlog) }
            }
            if task.column != .readyForAI {
                Button("Move to Ready for AI") { _ = store.setColumn(id: task.id, to: .readyForAI) }
            }
            if task.column != .done {
                Button("Move to Done") { _ = store.setColumn(id: task.id, to: .done) }
            }
            Divider()
            Button("Delete", role: .destructive) { store.delete(id: task.id) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(task.title), \(task.priority.title), \(task.column.title)")
    }

    private var cardSurface: Color {
        appearance == .dark ? Color.white.opacity(0.075) : Color.white.opacity(0.92)
    }

    private func priorityBadge(_ priority: TaskPriority) -> some View {
        let tint = priorityTint(priority)
        return HStack(spacing: 3) {
            Image(systemName: priority.icon)
                .font(.system(size: 8 * appFontScale, weight: .bold))
            Text(priority.title.uppercased())
                .font(.system(size: 8.5 * appFontScale, weight: .heavy, design: .rounded))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 5)
        .padding(.vertical, 2)
        .background(tint.opacity(0.14), in: Capsule())
    }

    private func priorityTint(_ priority: TaskPriority) -> Color {
        switch priority {
        case .low: return .secondary
        case .normal: return appAccent
        case .high: return .orange
        case .bug: return .red
        }
    }

    private func columnTint(_ column: KanbanColumn) -> Color {
        switch column {
        case .backlog: return .secondary
        case .readyForAI: return appAccent
        case .inProgress: return .orange
        case .done: return .green
        }
    }

    // MARK: - Merge branch

    private func merge(_ task: KanbanTask) {
        if let error = runner.mergeTaskBranch(task) {
            notice = "Merge failed: \(error)"
            store.setLastError(id: task.id, message: "Merge failed: \(error)")
        } else {
            notice = "Merged the branch of “\(task.title)” into the current branch."
        }
    }

    // MARK: - Revert

    private func revert(_ task: KanbanTask) {
        guard let timestamp = task.backupTimestamp, !timestamp.isEmpty else { return }
        let folder = projectFolder
        notice = "Reverting “\(task.title)”…"
        Task {
            let outcome = await Task.detached(priority: .userInitiated) { () -> Result<ProjectBackupRevertResult, Error> in
                Result {
                    guard let backup = ProjectBackupStore.backup(forID: timestamp, projectFolder: folder) else {
                        throw ProjectBackupError.noBackup
                    }
                    return try ProjectBackupStore.revertBackup(manifest: backup.manifest, dir: backup.dir, projectFolder: folder)
                }
            }.value
            switch outcome {
            case .success(let result):
                store.setBackupTimestamp(id: task.id, timestamp: nil)
                store.setLastError(id: task.id, message: nil)
                store.clearRunOutcome(id: task.id)
                _ = store.setColumn(id: task.id, to: .readyForAI)
                notice = "Reverted “\(task.title)” — restored \(result.restoredFiles.count) file\(result.restoredFiles.count == 1 ? "" : "s"), removed \(result.removedFiles.count) created file\(result.removedFiles.count == 1 ? "" : "s"). Card is back in Ready for AI."
                NotificationCenter.default.post(name: .aiEditApplied, object: nil)
            case .failure(let error):
                store.setLastError(id: task.id, message: "Revert failed: \(error.localizedDescription)")
                notice = "Revert failed: \(error.localizedDescription)"
            }
        }
    }
}

/// Sheet for creating or editing a Kanban card.
@MainActor struct KanbanTaskEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var appearance
    @Environment(\.appTheme) private var appTheme
    @Environment(\.appAccent) private var appAccent
    @Environment(\.appFontScale) private var appFontScale

    let existing: KanbanTask?
    let defaultColumn: KanbanColumn
    let onSave: (String, String, KanbanColumn, TaskPriority, String?) -> Void

    @State private var title: String
    @State private var prompt: String
    @State private var column: KanbanColumn
    @State private var priority: TaskPriority
    @State private var modelOverride: String
    private let modelOptions: [KanbanModelOption]

    init(existing: KanbanTask?, defaultColumn: KanbanColumn, onSave: @escaping (String, String, KanbanColumn, TaskPriority, String?) -> Void) {
        self.existing = existing
        self.defaultColumn = defaultColumn
        self.onSave = onSave
        let current = existing?.modelOverride?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.modelOptions = KanbanModelOptions.available(current: current.isEmpty ? nil : current)
        _title = State(initialValue: existing?.title ?? "")
        _prompt = State(initialValue: existing?.prompt ?? "")
        _column = State(initialValue: existing?.column ?? defaultColumn)
        _priority = State(initialValue: existing?.priority ?? .normal)
        _modelOverride = State(initialValue: current)
    }

    private var trimmedTitle: String {
        title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(existing == nil ? "New Kanban task" : "Edit Kanban task", systemImage: "rectangle.3.group")
                .appFont(.headline, weight: .semibold)
                .foregroundStyle(appAccent)
            VStack(alignment: .leading, spacing: 4) {
                Text("Title").appFont(.caption, weight: .semibold).foregroundStyle(.secondary)
                TextField("Short task title", text: $title)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 13 * appFontScale))
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Prompt for the AI agent").appFont(.caption, weight: .semibold).foregroundStyle(.secondary)
                TextEditor(text: $prompt)
                    .font(.system(size: 12 * appFontScale))
                    .frame(height: 150)
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.primary.opacity(0.18)))
                    .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 6))
                Text("Sent to the selected provider & model (or the project's remembered one for Standard) in Edit with AI when the card runs. Files are backed up by ProjectBackupStore before changes are applied.")
                    .appFont(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Provider & model").appFont(.caption, weight: .semibold).foregroundStyle(.secondary)
                Picker("Provider & model", selection: $modelOverride) {
                    ForEach(modelOptions) { option in
                        Text(option.label).tag(option.id)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel("Provider and model for this card")
                .help("Standard uses the provider and model the project remembers from Create/Edit with AI. Pick another provider/model to override both for this card only.")
                Text("Standard uses the project's remembered provider and model. A chosen provider & model overrides both for this card only, using that provider's endpoint and saved key. Extra models appear here after Refresh Models in Settings → AI.")
                    .appFont(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 14) {
                Picker("Column", selection: $column) {
                    ForEach(KanbanColumn.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                .frame(maxWidth: 190)
                Picker("Priority", selection: $priority) {
                    ForEach(TaskPriority.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                .frame(maxWidth: 190)
                Spacer()
            }
            HStack(spacing: 10) {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(existing == nil ? "Add Task" : "Save") {
                    onSave(trimmedTitle, prompt, column, priority, modelOverride.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : modelOverride.trimmingCharacters(in: .whitespacesAndNewlines))
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .tint(appAccent)
                .disabled(trimmedTitle.isEmpty)
                .keyboardShortcut("s", modifiers: .command)
                .help(trimmedTitle.isEmpty ? "Enter a title first." : "Save this card to the Kanban board (settings.sqlite3).")
            }
        }
        .padding(20)
        .frame(width: 540)
        .background(appTheme.canvas(for: appearance))
    }
}
