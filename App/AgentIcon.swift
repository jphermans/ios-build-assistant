import SwiftUI

struct AgentIcon: View {
    @Environment(\.appAccent) private var appAccent
    var active: Bool
    var size: CGFloat = 14
    /// Explicit colour for icons shown on a fixed dark surface (for example
    /// the live agent console). Without this the appearance-adaptive theme
    /// accent would turn dark blue on a dark console in light mode.
    var overrideColor: Color? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if active && !reduceMotion {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                let time = context.date.timeIntervalSinceReferenceDate
                let turn = (time.truncatingRemainder(dividingBy: 1.6) / 1.6) * 360.0
                let pulse = 1.0 + 0.10 * sin(time * 2.0 * .pi / 0.8)
                Image(systemName: "sparkles")
                    .font(.system(size: size, weight: .semibold))
                    .foregroundStyle(overrideColor ?? appAccent)
                    .rotationEffect(.degrees(turn))
                    .scaleEffect(pulse)
                    .accessibilityHidden(true)
            }
        } else {
            Image(systemName: "sparkles")
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(overrideColor ?? (active ? appAccent : Color.secondary))
                .accessibilityHidden(true)
        }
    }
}
