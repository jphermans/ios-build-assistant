import SwiftUI
import Foundation

/// Colour themes for the whole application. Light/Dark/System appearance still
/// controls whether the light or dark canvas from the theme is used; the theme
/// controls the palette and accent. The selected theme is stored in the
/// settings SQLite database (`app.theme.v1`) and restored on the next launch.
enum AppTheme: String, CaseIterable, Identifiable, Codable {
    case midnight = "Midnight"
    case ocean = "Ocean"
    case forest = "Forest"
    case sunrise = "Sunrise"
    case lavender = "Lavender"
    case graphite = "Graphite"

    var id: String { rawValue }
    var title: String { rawValue }

    var subtitle: String {
        switch self {
        case .midnight: return "Deep slate with a vivid azure accent"
        case .ocean: return "Deep ocean blue with a rich aqua accent"
        case .forest: return "Deep pine green with a vivid emerald accent"
        case .sunrise: return "Warm espresso with a vivid orange accent"
        case .lavender: return "Deep aubergine with a vivid violet accent"
        case .graphite: return "Neutral graphite with a crimson accent"
        }
    }

    var symbol: String {
        switch self {
        case .midnight: return "moon.stars.fill"
        case .ocean: return "water.waves"
        case .forest: return "leaf.fill"
        case .sunrise: return "sunrise.fill"
        case .lavender: return "sparkles"
        case .graphite: return "circle.hexagongrid.fill"
        }
    }

    /// Accent fills. Every accent keeps at least 4.8:1 contrast with white
    /// button labels (and >= 3:1 as foreground on its dark canvas), so a theme
    /// change never leaves white text on a hard-to-read coloured background.
    var accentColor: Color {
        switch self {
        case .midnight: return Color(red: 37 / 255.0, green: 99 / 255.0, blue: 235 / 255.0)
        case .ocean: return Color(red: 14 / 255.0, green: 116 / 255.0, blue: 144 / 255.0)
        case .forest: return Color(red: 21 / 255.0, green: 128 / 255.0, blue: 61 / 255.0)
        case .sunrise: return Color(red: 194 / 255.0, green: 65 / 255.0, blue: 12 / 255.0)
        case .lavender: return Color(red: 124 / 255.0, green: 58 / 255.0, blue: 237 / 255.0)
        case .graphite: return Color(red: 220 / 255.0, green: 38 / 255.0, blue: 38 / 255.0)
        }
    }

    var darkCanvas: Color {
        switch self {
        case .midnight: return Color(red: 17 / 255.0, green: 23 / 255.0, blue: 31 / 255.0)
        case .ocean: return Color(red: 7 / 255.0, green: 26 / 255.0, blue: 36 / 255.0)
        case .forest: return Color(red: 15 / 255.0, green: 38 / 255.0, blue: 25 / 255.0)
        case .sunrise: return Color(red: 43 / 255.0, green: 24 / 255.0, blue: 16 / 255.0)
        case .lavender: return Color(red: 23 / 255.0, green: 15 / 255.0, blue: 42 / 255.0)
        case .graphite: return Color(red: 36 / 255.0, green: 39 / 255.0, blue: 44 / 255.0)
        }
    }

    var lightCanvas: Color {
        switch self {
        case .midnight: return Color(red: 235 / 255.0, green: 240 / 255.0, blue: 247 / 255.0)
        case .ocean: return Color(red: 214 / 255.0, green: 235 / 255.0, blue: 240 / 255.0)
        case .forest: return Color(red: 220 / 255.0, green: 239 / 255.0, blue: 225 / 255.0)
        case .sunrise: return Color(red: 248 / 255.0, green: 228 / 255.0, blue: 210 / 255.0)
        case .lavender: return Color(red: 236 / 255.0, green: 224 / 255.0, blue: 250 / 255.0)
        case .graphite: return Color(red: 228 / 255.0, green: 229 / 255.0, blue: 231 / 255.0)
        }
    }

    func canvas(for scheme: ColorScheme) -> Color {
        scheme == .dark ? darkCanvas : lightCanvas
    }
}

enum AppThemeStore {
    static let storageKey = "app.theme.v1"

    static func load() -> AppTheme {
        guard let raw = SettingsDatabase.string(forKey: storageKey),
              let theme = AppTheme(rawValue: raw) else { return .midnight }
        return theme
    }

    static func save(_ theme: AppTheme) {
        SettingsDatabase.set(theme.rawValue, forKey: storageKey)
    }
}

@MainActor final class AppThemeModel: ObservableObject {
    static let shared = AppThemeModel()

    @Published var theme: AppTheme {
        didSet {
            guard theme != oldValue else { return }
            AppThemeStore.save(theme)
        }
    }

    private init() {
        theme = AppThemeStore.load()
    }
}

private struct AppThemeKey: EnvironmentKey {
    static let defaultValue: AppTheme = .midnight
}

extension EnvironmentValues {
    var appTheme: AppTheme {
        get { self[AppThemeKey.self] }
        set { self[AppThemeKey.self] = newValue }
    }
}
