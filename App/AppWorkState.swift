import Combine
import Foundation

/// Shared "app is working" state that drives the menu bar Agent icon animation.
/// Views report named busy reasons (building, AI agent, fixing, verifying,
/// loading a project); the menu bar icon animates only while at least one reason is
/// active. When the app is merely open and idle the icon stays still.
@MainActor
final class AppWorkState: ObservableObject {
    static let shared = AppWorkState()

    @Published private(set) var isWorking = false
    private var activeReasons: Set<String> = []

    func setWorking(_ working: Bool, reason: String) {
        let changed: Bool
        if working {
            changed = activeReasons.insert(reason).inserted
        } else {
            changed = activeReasons.remove(reason) != nil
        }
        guard changed else { return }
        let next = !activeReasons.isEmpty
        if next != isWorking { isWorking = next }
    }

    /// Test helper: clears every reported busy reason.
    func reset() {
        activeReasons.removeAll()
        if isWorking { isWorking = false }
    }
}
