import SwiftUI
import Foundation
#if canImport(AppKit)
import AppKit
#endif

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
    case gruvboxDark = "Gruvbox Dark"
    case gruvboxLight = "Gruvbox Light"

    var id: String { rawValue }
    var title: String { rawValue }

    var subtitle: String {
        switch self {
        case .midnight: return "Deep slate · azure accent"
        case .ocean: return "Deep ocean · aqua accent"
        case .forest: return "Deep pine · emerald accent"
        case .sunrise: return "Warm espresso · orange accent"
        case .lavender: return "Deep aubergine · violet accent"
        case .graphite: return "Neutral gray · crimson accent"
        case .gruvboxDark: return "Retro warm dark · burnt-orange accent"
        case .gruvboxLight: return "Retro warm parchment · dark-red accent"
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
        case .gruvboxDark: return "circle.lefthalf.filled"
        case .gruvboxLight: return "sun.max.fill"
        }
    }

    /// Accent fills (solid buttons, circles and prominent controls). Every
    /// accent keeps at least 4.8:1 contrast with white button labels.
    var accentColor: Color {
        switch self {
        case .midnight: return Color(red: 37 / 255.0, green: 99 / 255.0, blue: 235 / 255.0)
        case .ocean: return Color(red: 14 / 255.0, green: 116 / 255.0, blue: 144 / 255.0)
        case .forest: return Color(red: 21 / 255.0, green: 128 / 255.0, blue: 61 / 255.0)
        case .sunrise: return Color(red: 194 / 255.0, green: 65 / 255.0, blue: 12 / 255.0)
        case .lavender: return Color(red: 124 / 255.0, green: 58 / 255.0, blue: 237 / 255.0)
        case .graphite: return Color(red: 220 / 255.0, green: 38 / 255.0, blue: 38 / 255.0)
        case .gruvboxDark: return Color(red: 175 / 255.0, green: 58 / 255.0, blue: 3 / 255.0)
        case .gruvboxLight: return Color(red: 157 / 255.0, green: 0 / 255.0, blue: 6 / 255.0)
        }
    }

    /// Accent for text, icons, links, selected labels and tinted surfaces.
    /// Light/bright variants are used on dark canvases and deeper variants on
    /// light canvases, so accent text stays readable on every page instead of
    /// reusing the darker button fill as foreground colour. All variants keep
    /// >= 4.8:1 contrast against their canvas.
    private func accentForegroundComponents(dark: Bool) -> (Double, Double, Double) {
        switch (self, dark) {
        case (.midnight, true): return (96, 165, 250)
        case (.midnight, false): return (29, 78, 216)
        case (.ocean, true): return (34, 211, 238)
        case (.ocean, false): return (11, 106, 130)
        case (.forest, true): return (74, 222, 128)
        case (.forest, false): return (22, 101, 52)
        case (.sunrise, true): return (251, 146, 60)
        case (.sunrise, false): return (154, 52, 18)
        case (.lavender, true): return (196, 181, 253)
        case (.lavender, false): return (109, 40, 217)
        case (.graphite, true): return (248, 113, 113)
        case (.graphite, false): return (185, 28, 28)
        case (.gruvboxDark, true): return (250, 189, 47)
        case (.gruvboxDark, false): return (254, 128, 25)
        case (.gruvboxLight, true): return (215, 153, 33)
        case (.gruvboxLight, false): return (175, 58, 3)
        }
    }

    func accentForeground(for scheme: ColorScheme) -> Color {
        let c = accentForegroundComponents(dark: scheme == .dark)
        return Color(red: c.0 / 255.0, green: c.1 / 255.0, blue: c.2 / 255.0)
    }

    /// Appearance-adaptive readable accent. A dynamic NSColor resolves against
    /// the actual drawing appearance, so dark pages get the bright variant and
    /// light pages get the deeper variant even when hosted in sheets/popovers.
    var accentForeground: Color {
        #if canImport(AppKit)
        return Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let c = self.accentForegroundComponents(dark: isDark)
            return NSColor(srgbRed: c.0 / 255.0, green: c.1 / 255.0, blue: c.2 / 255.0, alpha: 1)
        })
        #else
        return accentForeground(for: .dark)
        #endif
    }

    var darkCanvas: Color {
        switch self {
        case .midnight: return Color(red: 17 / 255.0, green: 23 / 255.0, blue: 31 / 255.0)
        case .ocean: return Color(red: 8 / 255.0, green: 36 / 255.0, blue: 51 / 255.0)
        case .forest: return Color(red: 14 / 255.0, green: 44 / 255.0, blue: 28 / 255.0)
        case .sunrise: return Color(red: 52 / 255.0, green: 32 / 255.0, blue: 15 / 255.0)
        case .lavender: return Color(red: 33 / 255.0, green: 20 / 255.0, blue: 63 / 255.0)
        case .graphite: return Color(red: 44 / 255.0, green: 48 / 255.0, blue: 54 / 255.0)
        case .gruvboxDark: return Color(red: 40 / 255.0, green: 40 / 255.0, blue: 40 / 255.0)
        case .gruvboxLight: return Color(red: 29 / 255.0, green: 32 / 255.0, blue: 33 / 255.0)
        }
    }

    var lightCanvas: Color {
        switch self {
        case .midnight: return Color(red: 235 / 255.0, green: 240 / 255.0, blue: 247 / 255.0)
        case .ocean: return Color(red: 207 / 255.0, green: 232 / 255.0, blue: 239 / 255.0)
        case .forest: return Color(red: 214 / 255.0, green: 237 / 255.0, blue: 219 / 255.0)
        case .sunrise: return Color(red: 250 / 255.0, green: 226 / 255.0, blue: 204 / 255.0)
        case .lavender: return Color(red: 233 / 255.0, green: 219 / 255.0, blue: 250 / 255.0)
        case .graphite: return Color(red: 225 / 255.0, green: 227 / 255.0, blue: 230 / 255.0)
        case .gruvboxDark: return Color(red: 60 / 255.0, green: 56 / 255.0, blue: 54 / 255.0)
        case .gruvboxLight: return Color(red: 251 / 255.0, green: 241 / 255.0, blue: 199 / 255.0)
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

private struct AppAccentKey: EnvironmentKey {
    static let defaultValue: Color = Color(red: 96 / 255.0, green: 165 / 255.0, blue: 250 / 255.0)
}

extension EnvironmentValues {
    var appTheme: AppTheme {
        get { self[AppThemeKey.self] }
        set { self[AppThemeKey.self] = newValue }
    }

    /// Readable accent colour for text and icons (appearance-aware variant of
    /// the selected theme accent). Set by AppPreferencesHost.
    var appAccent: Color {
        get { self[AppAccentKey.self] }
        set { self[AppAccentKey.self] = newValue }
    }
}
