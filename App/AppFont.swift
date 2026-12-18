import SwiftUI

enum AppTextStyle {
    case title
    case title2
    case title3
    case headline
    case callout
    case subheadline
    case body
    case footnote
    case caption
    case caption2

    var pointSize: CGFloat {
        switch self {
        case .title: return 22
        case .title2: return 17
        case .title3: return 15
        case .headline: return 13
        case .callout: return 12
        case .subheadline: return 11
        case .body: return 13
        case .footnote: return 10
        case .caption: return 10
        case .caption2: return 10
        }
    }

    var defaultWeight: Font.Weight {
        self == .headline ? .semibold : .regular
    }
}

struct AppFontModifier: ViewModifier {
    @Environment(\.appFontScale) private var scale
    let style: AppTextStyle
    let weight: Font.Weight?
    let design: Font.Design
    let monospacedDigit: Bool

    func body(content: Content) -> some View {
        var font = Font.system(
            size: max(7, style.pointSize * scale),
            weight: weight ?? style.defaultWeight,
            design: design
        )
        if monospacedDigit {
            font = font.monospacedDigit()
        }
        return content.font(font)
    }
}

extension View {
    /// App font that follows the App Settings font-size choice.
    func appFont(_ style: AppTextStyle, weight: Font.Weight? = nil, design: Font.Design = .default, monospacedDigit: Bool = false) -> some View {
        modifier(AppFontModifier(style: style, weight: weight, design: design, monospacedDigit: monospacedDigit))
    }
}
