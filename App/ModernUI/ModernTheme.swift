import SwiftUI
import Foundation

/// OpenMausBot's reference palette (github.com/milind-soni/OpenMausBot),
/// adapted for the modern UI: Midnight is the dark skin, Daylight the light
/// skin, and its blue is the accent — still exactly one light and one dark
/// theme, no theme colours. Dark keeps a subtle glossy sheen.
enum ModernTheme {
    // MARK: Midnight (dark reference skin)

    /// #121212 — the app canvas (chat area).
    static let darkCanvas = Color(red: 18 / 255.0, green: 18 / 255.0, blue: 18 / 255.0)
    /// #0e0e0e — the panel (sidebar / frame / ground).
    static let darkPanel = Color(red: 14 / 255.0, green: 14 / 255.0, blue: 14 / 255.0)
    /// #202020 — raised: the sidebar's selected row.
    static let darkRaised = Color(red: 32 / 255.0, green: 32 / 255.0, blue: 32 / 255.0)
    /// #383838 — hairline borders in dark.
    static let darkHairline = Color(red: 56 / 255.0, green: 56 / 255.0, blue: 56 / 255.0)

    // MARK: Daylight (light reference skin)

    /// #ffffff — the app canvas: a white card on the ground.
    static let lightCanvas = Color.white
    /// #f2f1ee — the ground: sidebar, frame, side panes.
    static let lightPanel = Color(red: 242 / 255.0, green: 241 / 255.0, blue: 238 / 255.0)
    /// #e1e0db — raised: the sidebar's selected row.
    static let lightRaised = Color(red: 225 / 255.0, green: 224 / 255.0, blue: 219 / 255.0)
    /// ink at 24% — the firm hairline in light.
    static let lightHairline = Color.black.opacity(0.24)

    /// OpenMausBot's accent: #1084fe on Midnight, #126fd4 on Daylight.
    static func accent(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 16 / 255.0, green: 132 / 255.0, blue: 254 / 255.0)
            : Color(red: 18 / 255.0, green: 111 / 255.0, blue: 212 / 255.0)
    }

    static func canvas(for scheme: ColorScheme) -> Color {
        scheme == .dark ? darkCanvas : lightCanvas
    }

    /// Panel surface (sidebar / frame / ground).
    static func surface(for scheme: ColorScheme) -> Color {
        scheme == .dark ? darkPanel : lightPanel
    }

    /// Selected-row fill (OpenMausBot's `raised` token).
    static func raised(for scheme: ColorScheme) -> Color {
        scheme == .dark ? darkRaised : lightRaised
    }

    /// Hairline border for panels and dividers.
    static func hairline(for scheme: ColorScheme) -> Color {
        scheme == .dark ? darkHairline : lightHairline
    }

    /// Canvas background with a soft sheen in dark mode — gently lifted at
    /// the top, settling into #121212 at the bottom. Light stays the flat
    /// white app card.
    @ViewBuilder
    static func canvasBackground(for scheme: ColorScheme) -> some View {
        if scheme == .dark {
            LinearGradient(
                stops: [
                    .init(color: Color(red: 26 / 255.0, green: 26 / 255.0, blue: 26 / 255.0), location: 0),
                    .init(color: darkCanvas, location: 1)
                ],
                startPoint: .top, endPoint: .bottom
            )
            .overlay(
                LinearGradient(
                    colors: [Color.white.opacity(0.05), .clear],
                    startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.3)
                )
            )
        } else {
            lightCanvas
        }
    }

    /// Slightly glossy panel (sidebar) for the dark theme: a vertical
    /// gradient over #0e0e0e with a specular hairline along the top edge.
    @ViewBuilder
    static func panelBackground(for scheme: ColorScheme) -> some View {
        if scheme == .dark {
            ZStack(alignment: .top) {
                LinearGradient(
                    colors: [
                        Color(red: 20 / 255.0, green: 20 / 255.0, blue: 20 / 255.0),
                        darkPanel
                    ],
                    startPoint: .top, endPoint: .bottom
                )
                LinearGradient(
                    colors: [Color.white.opacity(0.14), .white.opacity(0.0)],
                    startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.1)
                )
            }
        } else {
            surface(for: scheme)
        }
    }
}

/// Light / Dark / Auto — the only appearance choice in the modern UI. It maps
/// onto the engine's app-level appearance store (`app.appearance.v1`, the
/// same setting the classic Settings picker writes), so there is exactly one
/// source of truth: `NSApp.appearance`. The modern segmented control and the
/// classic picker stay in sync, and the whole app — every window, material,
/// title bar and the SwiftUI color scheme — flips in one step.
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

    /// The engine appearance this maps to.
    var appAppearance: AppAppearance {
        switch self {
        case .system: return .system
        case .light: return .light
        case .dark: return .dark
        }
    }

    static func from(_ app: AppAppearance) -> ModernAppearance {
        switch app {
        case .system: return .system
        case .light: return .light
        case .dark: return .dark
        }
    }
}

enum ModernAppearanceStore {
    /// The modern UI's earlier separate key, migrated into the engine store.
    static let legacyKey = "ui.modernAppearance.v1"

    /// Reads the engine's appearance store, migrating the modern UI's earlier
    /// own key into it once.
    static func load() -> ModernAppearance {
        if let legacy = SettingsDatabase.string(forKey: legacyKey) {
            SettingsDatabase.remove(forKey: legacyKey)
            let mapped = ModernAppearance(rawValue: legacy) ?? .system
            SettingsDatabase.set(mapped.appAppearance.rawValue, forKey: "app.appearance.v1")
        }
        return ModernAppearance.from(AppearanceStore.load())
    }

    /// Persists through the engine store and applies it app-wide
    /// (`NSApp.appearance`) — the same battle-tested path the classic
    /// Settings appearance picker uses.
    @MainActor
    static func save(_ value: ModernAppearance) {
        AppearanceStore.save(value.appAppearance)
    }
}
