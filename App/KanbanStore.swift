import Foundation
import SwiftUI

/// Columns of the per-project Kanban board (Advanced mode only).
enum KanbanColumn: String, Codable, CaseIterable, Identifiable {
    case backlog = "backlog"
    case readyForAI = "readyForAI"
    case inProgress = "inProgress"
    case done = "done"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .backlog: return "Backlog"
        case .readyForAI: return "Ready for AI"
        case .inProgress: return "In Progress"
        case .done: return "Done"
        }
    }

    var icon: String {
        switch self {
        case .backlog: return "tray.full"
        case .readyForAI: return "sparkles"
        case .inProgress: return "hammer"
        case .done: return "checkmark.seal"
        }
    }
}

/// Priority badge of a Kanban card. `bug` is used by Add to Kanban on a
/// failing build so compiler errors land in Ready for AI.
enum TaskPriority: String, Codable, CaseIterable, Identifiable {
    case low = "low"
    case normal = "normal"
    case high = "high"
    case bug = "bug"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .low: return "Low"
        case .normal: return "Normal"
        case .high: return "High"
        case .bug: return "Bug"
        }
    }

    var icon: String {
        switch self {
        case .low: return "arrow.down"
        case .normal: return "minus"
        case .high: return "arrow.up"
        case .bug: return "ladybug.fill"
        }
    }
}

/// One card on a project's Kanban board. Stored in the `kanban_tasks` table
/// of settings.sqlite3 so Backup & Sync snapshots include the board.
struct KanbanTask: Identifiable, Codable, Equatable {
    var id: String = UUID().uuidString
    var projectId: String
    var title: String
    var prompt: String
    var column: KanbanColumn = .backlog
    var priority: TaskPriority = .normal
    var sortOrder: Int = 0
    /// Timestamp folder name of the `ProjectBackupStore` snapshot created when
    /// the AI run for this card was applied (also the manifest id for Revert).
    var backupTimestamp: String? = nil
    /// Last failure message (AI error, validation error or failed verification
    /// build). Cleared when the card runs again.
    var lastError: String? = nil
    /// Optional git branch created for this card when "Git branch per task" is
    /// enabled (Done keeps it until Merge).
    var branch: String? = nil
    /// Optional model override for this card only (empty/nil = project model).
    var modelOverride: String? = nil
    /// Outcome summary of the last successful run (e.g. "Applied 2 files") and
    /// the files it changed, shown on Done cards and after Clear/Reload.
    var lastSummary: String? = nil
    var changedFiles: [String]? = nil
    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    /// The prompt sent to the AI agent; falls back to the card title.
    var effectivePrompt: String {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? title : trimmed
    }

    /// Short preview shown on the compact card.
    var promptPreview: String {
        let collapsed = prompt
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        return collapsed.isEmpty ? "" : collapsed
    }
}

extension Notification.Name {
    /// Posted on the main thread whenever a project's Kanban cards change, so
    /// the Builder header badge can refresh its Ready for AI count.
    static let kanbanTasksChanged = Notification.Name("io.jphsystems.IOSBuildAssistant.kanbanTasksChanged")
}

/// Parses an AI `<plan>` checklist (or any markdown checklist) into card
/// titles. Pure so it can be unit tested without a database or a model.
enum KanbanPlanParser {
    static func titles(from text: String) -> [String] {
        let blocks = planBlocks(in: text)
        var seen = Set<String>()
        var result: [String] = []
        for block in blocks {
            for rawLine in block.components(separatedBy: .newlines) {
                guard let title = title(fromLine: rawLine) else { continue }
                let key = title.lowercased()
                guard seen.insert(key).inserted else { continue }
                result.append(title)
            }
        }
        return result
    }

    /// Text inside `<plan>…</plan>` blocks when present, otherwise the whole
    /// text (so pasting a plain markdown checklist works too).
    private static func planBlocks(in text: String) -> [String] {
        var blocks: [String] = []
        var remainder = text
        while let open = remainder.range(of: "<plan>", options: .caseInsensitive) {
            let afterOpen = remainder[open.upperBound...]
            if let close = afterOpen.range(of: "</plan>", options: .caseInsensitive) {
                blocks.append(String(afterOpen[..<close.lowerBound]))
                remainder = String(afterOpen[close.upperBound...])
            } else {
                blocks.append(String(afterOpen))
                break
            }
        }
        return blocks.isEmpty ? [text] : blocks
    }

    private static func title(fromLine raw: String) -> String? {
        var line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return nil }
        // Markdown list markers: -, *, +, • or "1." / "1)" / "1:"
        let bulletPatterns = [
            #"^\s*[-*+•]\s+"#,
            #"^\s*\d+[.)]\s+"#,
            #"^\s*\d+:\s+"#
        ]
        var hasMarker = false
        for pattern in bulletPatterns {
            if let range = line.range(of: pattern, options: .regularExpression) {
                line.removeSubrange(range)
                hasMarker = true
                break
            }
        }
        // "- [ ]" / "- [x]" checkbox (also accepted without a bullet).
        let checkboxPatterns = [
            #"^\[[ xX✓✔]\]\s*"#,
            #"^\[[ xX✓✔]\]\s+"#
        ]
        for pattern in checkboxPatterns {
            if let range = line.range(of: pattern, options: .regularExpression) {
                line.removeSubrange(range)
                hasMarker = true
                break
            }
        }
        // Plain prose without a list marker is not a checklist item.
        guard hasMarker else { return nil }
        line = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return nil }
        // Skip markdown headings, fences and plan markers.
        if line.hasPrefix("#") || line.hasPrefix("```") { return nil }
        let lower = line.lowercased()
        if lower == "</plan>" || lower == "<plan>" { return nil }
        if line.count > 140 { line = String(line.prefix(140)).trimmingCharacters(in: .whitespaces) }
        return line
    }
}

/// Observable store for one project's Kanban cards. Every mutation writes
/// through to the WAL-mode SQLite database (SettingsDatabase retries busy
/// writes) and then reloads the in-memory list in board order.
@MainActor final class KanbanStore: ObservableObject {
    let projectId: String

    @Published private(set) var tasks: [KanbanTask] = []

    init(projectId: String, load: Bool = true) {
        self.projectId = projectId
        if load { reload() }
    }

    /// Stable project identifier: the SQLite project row id when the project
    /// is in the library, otherwise the same folder hash ProjectBackupStore
    /// uses. Matches between board, queue runner and Builder header badge.
    static func projectID(for folder: URL) -> String {
        if let stored = ProjectFileStore.project(folder: folder) {
            return stored.id
        }
        return ProjectBackupStore.projectHash(for: AgentTerminalSettings.canonicalFolder(folder))
    }

    /// Ready for AI count straight from SQLite without loading the board.
    static func readyCount(projectID: String) -> Int {
        SettingsDatabase.kanbanTaskCount(projectID: projectID, column: .readyForAI)
    }

    func reload() {
        tasks = SettingsDatabase.kanbanTasks(projectID: projectId)
    }

    /// Cards of one column in board order (sortOrder, then creation).
    func tasks(in column: KanbanColumn) -> [KanbanTask] {
        tasks
            .filter { $0.column == column }
            .sorted { ($0.sortOrder, $0.createdAt, $0.id) < ($1.sortOrder, $1.createdAt, $1.id) }
    }

    var readyCount: Int {
        tasks.filter { $0.column == .readyForAI }.count
    }

    var readyTasksInOrder: [KanbanTask] {
        tasks(in: .readyForAI)
    }

    func task(id: String) -> KanbanTask? {
        tasks.first { $0.id == id }
    }

    private func nextSortOrder(in column: KanbanColumn) -> Int {
        (tasks(in: column).map(\.sortOrder).max() ?? -1) + 1
    }

    @discardableResult
    func add(title: String, prompt: String = "", column: KanbanColumn = .backlog, priority: TaskPriority = .normal) -> KanbanTask? {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { return nil }
        let now = Date()
        let created = KanbanTask(
            id: UUID().uuidString,
            projectId: projectId,
            title: String(cleanTitle.prefix(140)),
            prompt: prompt.trimmingCharacters(in: .whitespacesAndNewlines),
            column: column,
            priority: priority,
            sortOrder: nextSortOrder(in: column),
            backupTimestamp: nil,
            lastError: nil,
            createdAt: now,
            updatedAt: now
        )
        guard SettingsDatabase.kanbanUpsertTask(created) else { return nil }
        reload()
        postChanged()
        return self.task(id: created.id)
    }

    @discardableResult
    func update(_ task: KanbanTask) -> Bool {
        var updated = task
        updated.title = String(task.title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(140))
        updated.prompt = task.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !updated.title.isEmpty else { return false }
        updated.updatedAt = Date()
        guard SettingsDatabase.kanbanUpsertTask(updated) else { return false }
        reload()
        postChanged()
        return true
    }

    func delete(id: String) {
        guard SettingsDatabase.kanbanDeleteTask(id: id) else { return }
        reload()
        postChanged()
    }

    /// Moves a card to `column`, optionally before `beforeTaskID` (nil appends
    /// to the end). Both columns are renumbered 0…n in one SQLite transaction.
    @discardableResult
    func move(taskID: String, to column: KanbanColumn, before beforeTaskID: String? = nil) -> Bool {
        if let task = self.task(id: taskID), task.column != column, let limit = KanbanWIP.limit(for: column), column != .done {
            let count = tasks(in: column).filter { $0.id != taskID }.count
            if count >= limit { return false }
        }
        guard let moving = task(id: taskID) else { return false }
        if beforeTaskID == taskID { return true }
        let sourceColumn = moving.column
        var source = tasks(in: sourceColumn).map(\.id)
        var destination = sourceColumn == column ? source : tasks(in: column).map(\.id)
        source.removeAll { $0 == taskID }
        destination.removeAll { $0 == taskID }
        if sourceColumn == column {
            // Same column: insert relative to the target index.
            let insertion: Int
            if let beforeTaskID, let index = destination.firstIndex(of: beforeTaskID) {
                insertion = index
            } else {
                insertion = destination.count
            }
            destination.insert(taskID, at: min(insertion, destination.count))
            source = destination
        } else {
            if let beforeTaskID, let index = destination.firstIndex(of: beforeTaskID) {
                destination.insert(taskID, at: index)
            } else {
                destination.append(taskID)
            }
        }
        var updates: [(id: String, column: KanbanColumn, sortOrder: Int)] = []
        for (index, id) in destination.enumerated() {
            updates.append((id, column, index))
        }
        if sourceColumn != column {
            for (index, id) in source.enumerated() {
                updates.append((id, sourceColumn, index))
            }
        }
        guard SettingsDatabase.kanbanUpdateSortOrders(updates) else { return false }
        reload()
        postChanged()
        return true
    }

    /// Moves a card to the end of a column (context menu / quick actions).
    @discardableResult
    func setColumn(id: String, to column: KanbanColumn) -> Bool {
        guard let task = task(id: id) else { return false }
        var updated = task
        updated.column = column
        updated.sortOrder = nextSortOrder(in: column)
        updated.updatedAt = Date()
        guard SettingsDatabase.kanbanUpsertTask(updated) else { return false }
        reload()
        postChanged()
        return true
    }

    func setLastError(id: String, message: String?) {
        guard var updated = task(id: id) else { return }
        updated.lastError = message
        updated.updatedAt = Date()
        if SettingsDatabase.kanbanUpsertTask(updated) {
            reload()
            postChanged()
        }
    }

    /// Clears the outcome summary / changed files (e.g. after a Revert).
    func clearRunOutcome(id: String) {
        guard var updated = task(id: id) else { return }
        updated.lastSummary = nil
        updated.changedFiles = nil
        updated.updatedAt = Date()
        if SettingsDatabase.kanbanUpsertTask(updated) {
            reload()
            postChanged()
        }
    }

    func setBackupTimestamp(id: String, timestamp: String?) {
        guard var updated = task(id: id) else { return }
        updated.backupTimestamp = timestamp
        updated.updatedAt = Date()
        if SettingsDatabase.kanbanUpsertTask(updated) {
            reload()
            postChanged()
        }
    }

    /// Moves cards left In Progress by a previous session (the app quit or
    /// crashed while a card was running) back to Ready for AI with a note so
    /// the board never shows a permanently "In Progress" card.
    @discardableResult
    func recoverOrphanedInProgress(note: String = "Moved back to Ready for AI — the app quit before this card finished.") -> Int {
        let orphans = tasks(in: .inProgress)
        guard !orphans.isEmpty else { return 0 }
        var order = nextSortOrder(in: .readyForAI)
        let now = Date()
        for var task in orphans {
            task.column = .readyForAI
            task.lastError = note
            task.sortOrder = order
            task.updatedAt = now
            _ = SettingsDatabase.kanbanUpsertTask(task)
            order += 1
        }
        reload()
        postChanged()
        return orphans.count
    }

    /// Duplicates a card into the same column right after the original
    /// (title gets " (copy)", no error or snapshot/branch carried over).
    @discardableResult
    func duplicate(id: String) -> KanbanTask? {
        guard let original = task(id: id) else { return nil }
        let now = Date()
        let copyTitle = String("\(original.title) (copy)".prefix(140))
        let copy = KanbanTask(
            id: UUID().uuidString,
            projectId: projectId,
            title: copyTitle,
            prompt: original.prompt,
            column: original.column,
            priority: original.priority,
            sortOrder: nextSortOrder(in: original.column),
            backupTimestamp: nil,
            lastError: nil,
            branch: nil,
            modelOverride: original.modelOverride,
            lastSummary: nil,
            changedFiles: nil,
            createdAt: now,
            updatedAt: now
        )
        guard SettingsDatabase.kanbanUpsertTask(copy) else { return nil }
        reload()
        postChanged()
        return self.task(id: copy.id)
    }

    /// Deletes every Done card from the board (their AI snapshots stay in
    /// ProjectBackupStore and remain restorable from Backup & Sync).
    @discardableResult
    func clearDone() -> Int {
        let finished = tasks(in: .done)
        guard !finished.isEmpty else { return 0 }
        var deleted = 0
        for task in finished where SettingsDatabase.kanbanDeleteTask(id: task.id) {
            deleted += 1
        }
        reload()
        postChanged()
        return deleted
    }

    /// Compact card timestamp: HH:mm for today, "MMM d" for earlier days
    /// (includes the year when it differs from `now`).
    static func compactTimestamp(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let time = DateFormatter()
        time.locale = Locale(identifier: "en_US_POSIX")
        time.dateFormat = "HH:mm"
        if calendar.isDate(date, inSameDayAs: now) {
            return time.string(from: date)
        }
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        day.dateFormat = sameYear ? "MMM d" : "MMM d yyyy"
        return day.string(from: date)
    }

    /// Imports checklist items from a `<plan>` (or markdown checklist) into
    /// Backlog as `normal` cards. Items whose title already exists on the
    /// board are skipped so importing the same plan twice is safe.
    @discardableResult
    func importFromPlan(_ planText: String) -> Int {
        let parsed = KanbanPlanParser.titles(from: planText)
        guard !parsed.isEmpty else { return 0 }
        let existing = Set(tasks.map { $0.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        var added = 0
        var order = nextSortOrder(in: .backlog)
        let now = Date()
        for item in parsed {
            let key = item.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !key.isEmpty, !existing.contains(key) else { continue }
            let task = KanbanTask(
                id: UUID().uuidString,
                projectId: projectId,
                title: String(item.prefix(140)),
                prompt: item,
                column: .backlog,
                priority: .normal,
                sortOrder: order,
                backupTimestamp: nil,
                lastError: nil,
                createdAt: now,
                updatedAt: now
            )
            if SettingsDatabase.kanbanUpsertTask(task) {
                added += 1
                order += 1
            }
        }
        if added > 0 {
            reload()
            postChanged()
        }
        return added
    }

    private func postChanged() {
        NotificationCenter.default.post(name: .kanbanTasksChanged, object: projectId)
    }
}


/// Work-in-progress limits per Kanban column (0 = no limit). Stored in SQLite
/// under `kanban.wipLimits.v1`.
enum KanbanWIP {
    static let storageKey = "kanban.wipLimits.v1"

    static func limits() -> [String: Int] {
        guard let data = SettingsDatabase.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([String: Int].self, from: data) else { return [:] }
        return decoded
    }

    static func limit(for column: KanbanColumn) -> Int? {
        guard let value = limits()[column.rawValue], value > 0 else { return nil }
        return value
    }

    static func setLimit(_ value: Int, for column: KanbanColumn) {
        var current = limits()
        if value <= 0 {
            current.removeValue(forKey: column.rawValue)
        } else {
            current[column.rawValue] = min(value, 99)
        }
        if let data = try? JSONEncoder().encode(current) {
            SettingsDatabase.set(data, forKey: storageKey)
        }
    }
}
