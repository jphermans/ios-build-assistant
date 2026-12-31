import SwiftUI
import Foundation

/// Neutral palette for the modern UI (modern-ui branch): exactly one light
/// and one dark canvas, and the system accent for interactive controls —
/// no theme colours. The dark canvas is a deep neutral slate, the light
/// canvas a substantial gray-blue.
enum ModernTheme {
    /// #11171F — neutral dark-slate canvas.
    static let darkCanvas = Color(red: 17 / 255.0, green: 23 / 255.0, blue: 31 / 255.0)
    /// #EBF0F7 — substantial gray-blue light canvas.
    static let lightCanvas = Color(red: 235 / 255.0, green: 240 / 255.0, blue: 247 / 255.0)

    static func canvas(for scheme: ColorScheme) -> Color {
        scheme == .dark ? darkCanvas : lightCanvas
    }

    /// Panel surface raised slightly off the canvas.
    static func surface(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 24 / 255.0, green: 31 / 255.0, blue: 41 / 255.0)
            : Color.white.opacity(0.78)
    }

    /// Hairline border for panels and dividers.
    static func hairline(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.10)
    }
}

/// Light / Dark / Auto — the only appearance choice in the modern UI.
/// Persisted in the settings SQLite database (`ui.modernAppearance.v1`).
enum ModernAppearance: String, CaseIterable, Identifiable {
    case system = "Auto"
    case light = "Light"
    case dark = "Dark"

    var id: String { rawValue }

    /// The color scheme to force, or nil to follow the system.
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

enum ModernAppearanceStore {
    static let storageKey = "ui.modernAppearance.v1"

    static func load() -> ModernAppearance {
        guard let raw = SettingsDatabase.string(forKey: storageKey),
              let value = ModernAppearance(rawValue: raw) else { return .system }
        return value
    }

    static func save(_ value: ModernAppearance) {
        SettingsDatabase.set(value.rawValue, forKey: storageKey)
    }
}
