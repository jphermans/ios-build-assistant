import SwiftUI

/// Claude/Hermes-style live working indicator: animated spinner, a plain-language
/// narrative of what the developer agent is doing, the latest activity detail,
/// elapsed time and output size. Shown only while the agent is running.
struct AgentWorkingStatusView: View {
    let activity: String?
    let lines: [String]
    let startedAt: Date?
    var compact = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let spinnerFrames = ["⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏"]
    private static let startupPhrases = [
        "Thinking like a senior developer…",
        "Reading the project context…",
        "Deciding the next step…",
        "Planning the change…"
    ]

    var body: some View {
        TimelineView(.periodic(from: Date(), by: 0.14)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            let frame = reduceMotion ? "✻" : Self.spinnerFrames[Int(time * 8) % Self.spinnerFrames.count]
            let pulse = reduceMotion ? 1.0 : 0.72 + 0.28 * abs(sin(time * 2.0))
            let narrative = Self.narrative(activity: activity, lines: lines, time: time, reduceMotion: reduceMotion)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Text(frame)
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(Color(red: 0.56, green: 0.86, blue: 1.0))
                        .frame(width: 12)
                    Text(narrative)
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color(red: 0.78, green: 0.90, blue: 1.0).opacity(pulse))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if let startedAt {
                        let elapsed = Int(max(0, timeline.date.timeIntervalSince(startedAt)))
                        Text(String(format: "%02d:%02d", elapsed / 60, elapsed % 60))
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Color(red: 0.62, green: 0.80, blue: 0.98).opacity(0.85))
                    }
                    Spacer(minLength: 4)
                    Text("\(lines.count) event\(lines.count == 1 ? "" : "s") · \(Self.outputSize(lines))")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.50))
                        .fixedSize()
                }
                if let detail = Self.detail(activity: activity, lines: lines), !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.52))
                        .lineLimit(compact ? 1 : 2)
                        .truncationMode(.tail)
                        .help(detail)
                        .padding(.leading, 19)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(narrative + (Self.detail(activity: activity, lines: lines).map { ". \($0)" } ?? ""))
        }
    }

    static func narrative(activity: String?, lines: [String], time: TimeInterval = 0, reduceMotion: Bool = false) -> String {
        let trimmedActivity = activity?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let recent = ([trimmedActivity] + lines.suffix(6)).joined(separator: " ").lowercased()
        if lines.isEmpty && trimmedActivity.isEmpty {
            if reduceMotion { return "Working like a senior developer…" }
            let index = Int(time / 2.6) % startupPhrases.count
            return startupPhrases[index]
        }
        if recent.contains("repair") || recent.contains("syntax") || recent.contains("rejected") || recent.contains("retry") || recent.contains("correction") || recent.contains("auto-fix") || recent.contains("error") {
            return "Acting as developer — diagnosing and fixing the error…"
        }
        if recent.contains("verif") || recent.contains("xcodebuild") || recent.contains("build check") || recent.contains("compiler") {
            return "Verifying the app build…"
        }
        if recent.contains("mcp") || recent.contains("workspace tool") || recent.contains("terminal") || recent.contains("command") || recent.contains("reading file") || recent.contains("search") {
            return "Inspecting the project with tools…"
        }
        if recent.contains("responded") || recent.contains("parsing") || recent.contains("received ===file") || recent.contains("validated") || recent.contains("syntax check passed") {
            return "Reviewing and validating Swift files…"
        }
        if recent.contains("thinking") || recent.contains("asking") || recent.contains("streaming") || recent.contains("request") {
            return "Thinking like a senior developer…"
        }
        return "Working like a self-directed developer…"
    }

    static func detail(activity: String?, lines: [String]) -> String? {
        if let activity = activity?.trimmingCharacters(in: .whitespacesAndNewlines), !activity.isEmpty {
            return activity
        }
        guard let last = lines.last?.trimmingCharacters(in: .whitespacesAndNewlines), !last.isEmpty else { return nil }
        // Strip the leading elapsed timestamp ("  12.3s  ") from live output lines.
        if let range = last.range(of: #"^\s*\d+(?:\.\d+)?s\s+"#, options: .regularExpression) {
            let stripped = String(last[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            return stripped.isEmpty ? nil : stripped
        }
        return last
    }

    private static func outputSize(_ lines: [String]) -> String {
        let bytes = lines.reduce(0) { $0 + $1.utf8.count }
        if bytes < 1024 { return "\(bytes) B" }
        return String(format: "%.1f KB", Double(bytes) / 1024.0)
    }
}
