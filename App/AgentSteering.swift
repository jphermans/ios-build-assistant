import Foundation

/// Thread-safe queue of follow-up instructions typed by the user while an AI
/// run is still working. Tool loops drain it between model turns and inject
/// the message as a user steering update instead of requiring a restart.
final class AgentSteeringQueue: @unchecked Sendable {
    private let lock = NSLock()
    private var messages: [String] = []

    func enqueue(_ message: String) {
        let cleaned = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        lock.lock()
        messages.append(cleaned)
        lock.unlock()
    }

    func dequeue() -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard !messages.isEmpty else { return nil }
        return messages.removeFirst()
    }

    func clear() {
        lock.lock()
        messages.removeAll()
        lock.unlock()
    }

    var pendingCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return messages.count
    }
}
