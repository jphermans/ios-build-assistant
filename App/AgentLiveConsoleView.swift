import SwiftUI

/// Dark terminal-style live agent console used by Fix with AI in Build & Install.
struct AgentLiveConsoleView: View {
    @Environment(\.logFontScale) private var logFontScale
    @Environment(\.appFontScale) private var appFontScale
    let lines: [String]
    let busy: Bool
    let activity: String?
    let startedAt: Date?
    var busyTitle = "Live agent output"
    var idleTitle = "AI fix output"
    /// When true the console grows to fill the remaining Build Log window height
    /// (used by Fix with AI) instead of a short fixed-height panel.
    var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                AgentIcon(active: busy, size: 13)
                Text(busy ? busyTitle : idleTitle)
                    .appFont(.caption, weight: .semibold)
                    .foregroundStyle(Color.white.opacity(0.94))
                if busy {
                    TimelineView(.periodic(from: Date(), by: 0.85)) { context in
                        let on = Int(context.date.timeIntervalSinceReferenceDate / 0.85) % 2 == 0
                        HStack(spacing: 4) {
                            Circle()
                                .fill(Color(red: 0.36, green: 0.95, blue: 0.60))
                                .frame(width: 6, height: 6)
                                .shadow(color: Color(red: 0.36, green: 0.95, blue: 0.60).opacity(on ? 0.9 : 0.15), radius: on ? 4 : 1)
                                .opacity(on ? 1 : 0.45)
                            Text("LIVE")
                                .font(.system(size: 8.5 * appFontScale, weight: .heavy, design: .monospaced))
                                .foregroundStyle(Color(red: 0.42, green: 0.96, blue: 0.64))
                                .tracking(0.8)
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color(red: 0.36, green: 0.95, blue: 0.60).opacity(0.12), in: Capsule())
                    .overlay(Capsule().strokeBorder(Color(red: 0.36, green: 0.95, blue: 0.60).opacity(0.28)))
                }
                Spacer(minLength: 4)
                if busy, let started = startedAt {
                    TimelineView(.periodic(from: Date(), by: 1)) { context in
                        let elapsed = Int(max(0, context.date.timeIntervalSince(started)))
                        Text(String(format: "%02d:%02d", elapsed / 60, elapsed % 60))
                            .font(.system(size: 10.5 * appFontScale, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Color(red: 0.62, green: 0.80, blue: 0.98))
                    }
                }
                Text("\(lines.count) event\(lines.count == 1 ? "" : "s")")
                    .font(.system(size: 9.5 * appFontScale, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.42))
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(Color.white.opacity(0.045))
            Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2.5) {
                        if lines.isEmpty && busy {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.mini).tint(Color(red: 0.62, green: 0.80, blue: 0.98))
                                Text(activity ?? "Agent is starting…")
                                    .font(.system(size: 10.5 * logFontScale, design: .monospaced))
                                    .foregroundStyle(Color.white.opacity(0.72))
                            }
                        }
                        ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                            HStack(alignment: .firstTextBaseline, spacing: 7) {
                                Text(String(format: "%02d", index + 1))
                                    .font(.system(size: 9.5 * logFontScale, design: .monospaced))
                                    .foregroundStyle(Color.white.opacity(0.22))
                                    .frame(width: 18, alignment: .trailing)
                                Text(line)
                                    .font(.system(size: 10.5 * logFontScale, design: .monospaced))
                                    .foregroundStyle(lineColor(line))
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .id(index)
                        }
                        if busy {
                            HStack(alignment: .firstTextBaseline, spacing: 7) {
                                Text("›")
                                    .font(.system(size: 10.5 * logFontScale, weight: .bold, design: .monospaced))
                                    .foregroundStyle(Color(red: 0.46, green: 0.95, blue: 0.68))
                                    .frame(width: 18, alignment: .trailing)
                                TimelineView(.periodic(from: Date(), by: 0.55)) { context in
                                    let on = Int(context.date.timeIntervalSinceReferenceDate / 0.55) % 2 == 0
                                    HStack(spacing: 5) {
                                        Text(activity ?? "Agent is working…")
                                            .font(.system(size: 10.5 * logFontScale, design: .monospaced))
                                            .foregroundStyle(Color(red: 0.66, green: 0.90, blue: 0.98).opacity(on ? 1 : 0.62))
                                        Text("▌")
                                            .font(.system(size: 10.5 * logFontScale, weight: .bold, design: .monospaced))
                                            .foregroundStyle(Color(red: 0.46, green: 0.95, blue: 0.68).opacity(on ? 1 : 0.15))
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                            .id(Int.max)
                        }
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 9)
                }
                .frame(minHeight: expanded ? 220 : (busy ? 190 : 132), maxHeight: expanded ? .infinity : (busy ? 190 : 132))
                .onChange(of: lines.count) { _, _ in
                    guard !lines.isEmpty else { return }
                    withAnimation(.easeOut(duration: 0.15)) {
                        proxy.scrollTo(lines.count - 1, anchor: .bottom)
                    }
                }
                .onChange(of: busy) { _, working in
                    if working { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(Int.max, anchor: .bottom) } }
                }
            }
        }
        .background(Color(red: 10/255.0, green: 14/255.0, blue: 21/255.0), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(busy ? Color(red: 0.36, green: 0.95, blue: 0.60).opacity(0.32) : Color.white.opacity(0.09), lineWidth: 1)
        )
    }

    private func lineColor(_ line: String) -> Color {
        let lower = line.lowercased()
        if lower.contains("error") || lower.contains("failed") || lower.contains("rejected") || lower.contains("rolled back") || lower.contains("stopped") {
            return Color(red: 1.0, green: 0.66, blue: 0.36).opacity(0.92)
        }
        if lower.contains("passed") || lower.contains("applied") || lower.contains("done") || lower.contains("updated") || lower.contains("validated") {
            return Color(red: 0.46, green: 0.95, blue: 0.68).opacity(0.92)
        }
        return Color.white.opacity(0.80)
    }
}
