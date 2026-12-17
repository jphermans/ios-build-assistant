import AppKit
import Foundation

enum AppAppearance: String, CaseIterable, Identifiable, Codable {
    case system = "System"
    case light = "Light"
    case dark = "Dark"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max.fill"
        case .dark: return "moon.fill"
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

enum AppearanceStore {
    private static let storageKey = "app.appearance.v1"

    static func load() -> AppAppearance {
        guard let raw = UserDefaults.standard.string(forKey: storageKey),
              let appearance = AppAppearance(rawValue: raw) else { return .system }
        return appearance
    }

    @MainActor
    static func save(_ appearance: AppAppearance) {
        UserDefaults.standard.set(appearance.rawValue, forKey: storageKey)
        apply(appearance)
    }

    @MainActor
    static func apply(_ appearance: AppAppearance) {
        NSApplication.shared.appearance = appearance.nsAppearance
    }

    @MainActor
    static func applyCurrent() {
        apply(load())
    }
}
