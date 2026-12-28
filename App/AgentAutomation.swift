import Foundation
import SwiftUI

/// Minimal 5-field cron expression (minute hour day-of-month month day-of-week)
/// with `*`, lists, ranges and steps, evaluated in a time zone. Pure so it can
/// be unit tested without running the scheduler.
struct AgentCronExpression: Equatable {
    let minutes: Set<Int>
    let hours: Set<Int>
    let daysOfMonth: Set<Int>
    let months: Set<Int>
    let daysOfWeek: Set<Int>
    let domWildcard: Bool
    let dowWildcard: Bool
    let source: String

    init?(_ expression: String) {
        let fields = expression.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard fields.count == 5 else { return nil }
        guard let minute = Self.parseField(fields[0], range: 0...59),
              let hour = Self.parseField(fields[1], range: 0...23),
              let dom = Self.parseField(fields[2], range: 1...31),
              let month = Self.parseField(fields[3], range: 1...12),
              let dow = Self.parseField(fields[4], range: 0...6, allowSeven: true) else { return nil }
        minutes = minute
        hours = hour
        daysOfMonth = dom
        months = month
        daysOfWeek = dow
        domWildcard = fields[2].hasPrefix("*")
        dowWildcard = fields[4].hasPrefix("*")
        source = fields.joined(separator: " ")
    }

    static func parseField(_ raw: String, range: ClosedRange<Int>, allowSeven: Bool = false) -> Set<Int>? {
        var values = Set<Int>()
        let upper = range.upperBound
        for part in raw.split(separator: ",") {
            let token = String(part)
            guard !token.isEmpty else { return nil }
            var step = 1
            var base = token
            if let slash = token.firstIndex(of: "/") {
                base = String(token[..<slash])
                guard let parsed = Int(token[token.index(after: slash)...]), parsed > 0 else { return nil }
                step = parsed
            }
            var lower = range.lowerBound
            var high = upper
            if base == "*" {
                // full range
            } else if base.contains("-") {
                let parts = base.split(separator: "-", maxSplits: 1).map(String.init)
                guard parts.count == 2, let a = Int(parts[0]), let b = Int(parts[1]), a <= b else { return nil }
                lower = a
                high = b
            } else if let single = Int(base) {
                lower = single
                high = single
            } else {
                return nil
            }
            guard lower >= range.lowerBound, high <= upper else { return nil }
            var value = lower
            while value <= high {
                values.insert(allowSeven && value == 7 ? 0 : value)
                value += step
            }
        }
        return values.isEmpty ? nil : values
    }

    func matches(_ date: Date, timeZone: TimeZone) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let components = calendar.dateComponents([.minute, .hour, .day, .month, .weekday], from: date)
        guard let minute = components.minute, let hour = components.hour, let day = components.day,
              let month = components.month, let weekday = components.weekday else { return false }
        let cronWeekday = weekday - 1 // Calendar weekday: 1 = Sunday
        guard minutes.contains(minute), hours.contains(hour), months.contains(month) else { return false }
        let domOK = daysOfMonth.contains(day)
        let dowOK = daysOfWeek.contains(cronWeekday)
        if domWildcard && dowWildcard { return true }
        if domWildcard { return dowOK }
        if dowWildcard { return domOK }
        return domOK || dowOK
    }

    /// First matching minute strictly after `date`, within the next 366 days.
    func nextDate(after date: Date, timeZone: TimeZone) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        guard let start = calendar.date(bySetting: .second, value: 0, of: date.addingTimeInterval(60)) else { return nil }
        var cursor = start
        let limit = calendar.date(byAdding: .day, value: 366, to: date) ?? date.addingTimeInterval(366 * 86_400)
        while cursor <= limit {
            if matches(cursor, timeZone: timeZone) { return cursor }
            guard let next = calendar.date(byAdding: .minute, value: 1, to: cursor) else { return nil }
            cursor = next
        }
        return nil
    }
}

struct AgentAutomation: Codable, Equatable, Identifiable {
    enum Action: String, Codable, CaseIterable, Identifiable {
        case backlogCard = "kanbanCard"
        case readyForAI = "readyForAI"

        var id: String { rawValue }
        var title: String {
            switch self {
            case .backlogCard: return "Add a Kanban card to Backlog"
            case .readyForAI: return "Add a Kanban card to Ready for AI"
            }
        }
    }

    var id: String = UUID().uuidString.lowercased()
    var name: String
    var cron: String
    var timeZoneID: String = TimeZone.current.identifier
    var projectFolder: String
    var projectName: String = ""
    var cardTitle: String
    var prompt: String
    var action: Action = .backlogCard
    var enabled: Bool = true
    var lastRunAt: Date? = nil
    var lastOutcome: String? = nil

    var timeZone: TimeZone { TimeZone(identifier: timeZoneID) ?? .current }

    var isValid: Bool { AgentCronExpression(cron) != nil && !projectFolder.isEmpty && !cardTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    func nextRun(after date: Date = Date()) -> Date? {
        AgentCronExpression(cron)?.nextDate(after: date, timeZone: timeZone)
    }

    var summary: String {
        "\(cron) (\(timeZoneID)) → \(action.title): \(cardTitle) for \(projectName.isEmpty ? URL(fileURLWithPath: projectFolder).lastPathComponent : projectName)"
    }
}

enum AgentAutomationStore {
    static let storageKey = "agent.automations.v1"
    static let pausedKey = "agent.automations.paused.v1"
    static let historyKey = "agent.automations.history.v1"
    static let maxHistory = 60

    /// Global pause switch: when true scheduled ticks do nothing (Run Now still works).
    static var isPaused: Bool {
        get { SettingsDatabase.bool(forKey: pausedKey, default: false) }
        set { SettingsDatabase.set(newValue, forKey: pausedKey) }
    }

    struct RunRecord: Codable, Equatable, Identifiable {
        let id: String
        let automationID: String
        let name: String
        let date: Date
        let outcome: String
    }

    static func history() -> [RunRecord] {
        guard let data = SettingsDatabase.data(forKey: historyKey),
              let decoded = try? JSONDecoder().decode([RunRecord].self, from: data) else { return [] }
        return decoded
    }

    static func recordRun(automation: AgentAutomation, outcome: String, now: Date = Date()) {
        var records = history()
        records.append(RunRecord(id: UUID().uuidString.lowercased(), automationID: automation.id, name: automation.name.isEmpty ? automation.cardTitle : automation.name, date: now, outcome: outcome))
        if records.count > maxHistory { records = Array(records.suffix(maxHistory)) }
        if let data = try? JSONEncoder().encode(records) {
            SettingsDatabase.set(data, forKey: historyKey)
        }
    }

    /// Upcoming run times for a cron expression (previews the next 3).
    static func nextRuns(for automation: AgentAutomation, count: Int = 3, after date: Date = Date()) -> [Date] {
        guard let expression = AgentCronExpression(automation.cron) else { return [] }
        var result: [Date] = []
        var cursor = date
        for _ in 0..<max(0, count) {
            guard let next = expression.nextDate(after: cursor, timeZone: automation.timeZone) else { break }
            result.append(next)
            cursor = next.addingTimeInterval(60)
        }
        return result
    }

    static func load() -> [AgentAutomation] {
        guard let data = SettingsDatabase.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([AgentAutomation].self, from: data) else { return [] }
        return decoded
    }

    static func save(_ automations: [AgentAutomation]) {
        if let data = try? JSONEncoder().encode(automations) {
            SettingsDatabase.set(data, forKey: storageKey)
        }
    }
}

/// In-app scheduler for automations (runs while the app is open; no launchd
/// agent). Every 30 seconds it checks enabled automations whose next cron time
/// has passed since the last check and performs their action on the main actor.
@MainActor
final class AgentAutomationScheduler: ObservableObject {
    static let shared = AgentAutomationScheduler()
    static let tickInterval: TimeInterval = 30

    @Published private(set) var lastTick: Date?
    private var timer: Timer?
    private var lastCheck: Date

    init() {
        lastCheck = Date()
    }

    func start() {
        guard timer == nil else { return }
        lastCheck = Date()
        let timer = Timer.scheduledTimer(withTimeInterval: Self.tickInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func tick(now: Date = Date()) {
        lastTick = now
        let since = lastCheck
        lastCheck = now
        guard !AgentAutomationStore.isPaused else { return }
        guard now.timeIntervalSince(since) < Self.tickInterval * 4 else { return }
        var automations = AgentAutomationStore.load()
        var changed = false
        for index in automations.indices where automations[index].enabled {
            guard let expression = AgentCronExpression(automations[index].cron) else { continue }
            let zone = automations[index].timeZone
            if let next = expression.nextDate(after: since, timeZone: zone), next <= now {
                let outcome = execute(automations[index], now: now)
                automations[index].lastRunAt = now
                automations[index].lastOutcome = outcome
                AgentAutomationStore.recordRun(automation: automations[index], outcome: outcome, now: now)
                AppNotifications.notify(title: "Automation: \(automations[index].name.isEmpty ? automations[index].cardTitle : automations[index].name)", body: outcome, identifier: "automation-\(automations[index].id)-\(Int(now.timeIntervalSince1970))")
                changed = true
            }
        }
        if changed { AgentAutomationStore.save(automations) }
    }

    /// Runs one automation immediately and records the outcome.
    @discardableResult
    func runNow(id: String, now: Date = Date()) -> String? {
        var automations = AgentAutomationStore.load()
        guard let index = automations.firstIndex(where: { $0.id == id }) else { return nil }
        let outcome = execute(automations[index], now: now)
        automations[index].lastRunAt = now
        automations[index].lastOutcome = outcome
        AgentAutomationStore.save(automations)
        AgentAutomationStore.recordRun(automation: automations[index], outcome: outcome, now: now)
        AppNotifications.notify(title: "Automation: \(automations[index].name.isEmpty ? automations[index].cardTitle : automations[index].name)", body: outcome, identifier: "automation-\(automations[index].id)-\(Int(now.timeIntervalSince1970))")
        return outcome
    }

    /// Creates the Kanban card for an automation. Safe: never calls an AI
    /// provider by itself — Ready for AI cards wait for the user's Run Queue.
    private func execute(_ automation: AgentAutomation, now: Date) -> String {
        let folder = URL(fileURLWithPath: automation.projectFolder)
        let stamp = ISO8601DateFormatter().string(from: now)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDir), isDir.boolValue else {
            return "Project folder not found at \(stamp): \(automation.projectFolder)"
        }
        let projectID = KanbanStore.projectID(for: folder)
        let store = KanbanStore(projectId: projectID)
        let title = automation.cardTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let prompt = automation.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let card = store.add(title: title, prompt: prompt.isEmpty ? title : prompt, priority: .normal) else {
            return "Could not create a Kanban card at \(stamp)."
        }
        if automation.action == .readyForAI {
            _ = store.setColumn(id: card.id, to: .readyForAI)
        }
        NotificationCenter.default.post(name: .kanbanTasksChanged, object: projectID)
        return "Added card “\(title)” to \(automation.action == .readyForAI ? "Ready for AI" : "Backlog") at \(stamp)."
    }
}
