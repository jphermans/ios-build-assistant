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
        case .midnight: return "Deep slate with a calm blue accent"
        case .ocean: return "Cool navy-teal with an aqua accent"
        case .forest: return "Deep green slate with a sage accent"
        case .sunrise: return "Warm charcoal with a terracotta accent"
        case .lavender: return "Soft indigo slate with a violet accent"
        case .graphite: return "Neutral graphite with a steel accent"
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

    var accentColor: Color {
        switch self {
        case .midnight: return Color(red: 78 / 255.0, green: 156 / 255.0, blue: 245 / 255.0)
        case .ocean: return Color(red: 63 / 255.0, green: 167 / 255.0, blue: 163 / 255.0)
        case .forest: return Color(red: 95 / 255.0, green: 167 / 255.0, blue: 119 / 255.0)
        case .sunrise: return Color(red: 224 / 255.0, green: 138 / 255.0, blue: 91 / 255.0)
        case .lavender: return Color(red: 155 / 255.0, green: 140 / 255.0, blue: 232 / 255.0)
        case .graphite: return Color(red: 142 / 255.0, green: 154 / 255.0, blue: 168 / 255.0)
        }
    }

    var darkCanvas: Color {
        switch self {
        case .midnight: return Color(red: 17 / 255.0, green: 23 / 255.0, blue: 31 / 255.0)
        case .ocean: return Color(red: 15 / 255.0, green: 27 / 255.0, blue: 34 / 255.0)
        case .forest: return Color(red: 19 / 255.0, green: 28 / 255.0, blue: 23 / 255.0)
        case .sunrise: return Color(red: 29 / 255.0, green: 23 / 255.0, blue: 22 / 255.0)
        case .lavender: return Color(red: 23 / 255.0, green: 22 / 255.0, blue: 34 / 255.0)
        case .graphite: return Color(red: 21 / 255.0, green: 24 / 255.0, blue: 27 / 255.0)
        }
    }

    var lightCanvas: Color {
        switch self {
        case .midnight: return Color(red: 235 / 255.0, green: 240 / 255.0, blue: 247 / 255.0)
        case .ocean: return Color(red: 230 / 255.0, green: 241 / 255.0, blue: 242 / 255.0)
        case .forest: return Color(red: 233 / 255.0, green: 241 / 255.0, blue: 234 / 255.0)
        case .sunrise: return Color(red: 245 / 255.0, green: 236 / 255.0, blue: 229 / 255.0)
        case .lavender: return Color(red: 239 / 255.0, green: 236 / 255.0, blue: 248 / 255.0)
        case .graphite: return Color(red: 236 / 255.0, green: 238 / 255.0, blue: 240 / 255.0)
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
