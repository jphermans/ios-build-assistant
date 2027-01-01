import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Dark terminal-style live agent console used by Fix with AI in Build & Install.
/// Click the header or the log to enlarge it; click again to normalize its size.
struct AgentLiveConsoleView: View {
    @Environment(\.logFontScale) private var logFontScale
    @Environment(\.appFontScale) private var appFontScale
    let lines: [String]
    let busy: Bool
    let activity: String?
    let startedAt: Date?
    var busyTitle = "Live agent output"
    var idleTitle = "AI fix output"
    /// When true the console can grow to fill the remaining Build Log window
    /// height (used by Fix with AI) instead of a short fixed-height panel.
    var expanded = false
    /// Optional provider/model/project context shown under the title.
    var context: String? = nil
    @State private var isEnlarged = false
    @State private var compactLines = false

    private func displayLine(_ line: String) -> String {
        guard compactLines, line.count > 200 else { return line }
        return String(line.prefix(200)) + " … (\(line.count) chars — click the copy button for the full line)"
    }

    private var errorCount: Int { lines.filter { Self.isErrorLine($0) }.count }
    private var warningCount: Int { lines.filter { Self.isWarningLine($0) && !Self.isErrorLine($0) }.count }
    private var stopped: Bool { lines.contains { Self.isStoppedLine($0) } }

    private var statusText: String {
        if busy { return activity ?? "Agent is working…" }
        if lines.isEmpty { return "Waiting for agent output" }
        if stopped { return "Stopped" }
        if let last = lines.last, Self.isErrorLine(last), !Self.isSuccessLine(last) { return "Finished with issues" }
        return "Finished"
    }

    private var statusColor: Color {
        if busy { return Color(red: 0.46, green: 0.86, blue: 0.98) }
        if stopped { return Color.white.opacity(0.45) }
        if errorCount > 0 { return Color(red: 1.0, green: 0.66, blue: 0.36) }
        return Color(red: 0.46, green: 0.95, blue: 0.68)
    }

    private var statusPillText: String {
        if busy { return "RUNNING" }
        if stopped { return "STOPPED" }
        if errorCount > 0 { return "ISSUES" }
        return lines.isEmpty ? "IDLE" : "DONE"
    }

    private var durationLabel: String? {
        guard !busy else { return nil }
        for line in lines.reversed() {
            let trimmed = line.drop(while: { $0 == " " })
            guard let token = trimmed.split(whereSeparator: { $0 == " " || $0 == "\t" }).first else { continue }
            let value = String(token)
            if value.hasSuffix("s"), Double(value.dropLast()) != nil { return value }
            break
        }
        return nil
    }

    private var minLogHeight: CGFloat {
        if isEnlarged { return expanded ? 420 : 360 }
        return expanded ? 220 : (busy ? 190 : 132)
    }

    private var maxLogHeight: CGFloat? {
        if isEnlarged { return expanded ? .infinity : 360 }
        return expanded ? .infinity : (busy ? 190 : 132)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    AgentIcon(active: busy, size: 13, overrideColor: Color(red: 0.56, green: 0.80, blue: 1.0))
                    Text(busy ? busyTitle : idleTitle)
                        .appFont(.caption, weight: .semibold)
                        .foregroundStyle(Color.white.opacity(0.94))
                    if busy {
                        TimelineView(.periodic(from: Date(), by: 0.85)) { timeline in
                            let on = Int(timeline.date.timeIntervalSinceReferenceDate / 0.85) % 2 == 0
                            livePill(title: "LIVE", color: Color(red: 0.42, green: 0.96, blue: 0.64), on: on)
                        }
                    } else {
                        Text(statusPillText)
                            .font(.system(size: 8.5 * appFontScale, weight: .heavy, design: .monospaced))
                            .foregroundStyle(statusColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(statusColor.opacity(0.12), in: Capsule())
                            .overlay(Capsule().strokeBorder(statusColor.opacity(0.26)))
                    }
                    Spacer(minLength: 4)
                    if busy, let started = startedAt {
                        TimelineView(.periodic(from: Date(), by: 1)) { timeline in
                            let elapsed = Int(max(0, timeline.date.timeIntervalSince(started)))
                            Text(String(format: "%02d:%02d", elapsed / 60, elapsed % 60))
                                .font(.system(size: 10.5 * appFontScale, weight: .semibold, design: .monospaced))
                                .foregroundStyle(Color(red: 0.62, green: 0.80, blue: 0.98))
                                .help("Elapsed time since the agent started")
                        }
                    } else if let durationLabel {
                        Text("took \(durationLabel)")
                            .font(.system(size: 9.5 * appFontScale, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Color(red: 0.62, green: 0.80, blue: 0.98).opacity(0.85))
                            .help("Time from the start to the latest agent event")
                    }
                    Text("\(lines.count) event\(lines.count == 1 ? "" : "s")")
                        .font(.system(size: 9.5 * appFontScale, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.66))
                    Button { compactLines.toggle() } label: { Image(systemName: compactLines ? "text.alignleft" : "text.append") }
                        .buttonStyle(.borderless)
                        .controlSize(.mini)
                        .foregroundStyle(Color.white.opacity(compactLines ? 0.95 : 0.72))
                        .help(compactLines ? "Compact mode is on — long lines are shortened. Click to show full lines." : "Compact mode: shorten tool output longer than 200 characters")
                        .accessibilityLabel(compactLines ? "Show full agent output lines" : "Compact agent output lines")
                    Button { copyOutput() } label: { Image(systemName: "doc.on.doc") }
                        .buttonStyle(.borderless)
                        .controlSize(.mini)
                        .foregroundStyle(Color.white.opacity(lines.isEmpty ? 0.28 : 0.72))
                        .disabled(lines.isEmpty)
                        .help("Copy the full live agent output to the clipboard")
                        .accessibilityLabel("Copy live agent output")
                    Button { saveOutput() } label: { Image(systemName: "square.and.arrow.down") }
                        .buttonStyle(.borderless)
                        .controlSize(.mini)
                        .foregroundStyle(Color.white.opacity(lines.isEmpty ? 0.28 : 0.72))
                        .disabled(lines.isEmpty)
                        .help("Save the full live agent output to a text file for debugging")
                        .accessibilityLabel("Save live agent output")
                    HStack(spacing: 3) {
                        Image(systemName: isEnlarged ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 8.5 * appFontScale, weight: .bold))
                        Text(isEnlarged ? "Click to normalize" : "Click to enlarge")
                            .font(.system(size: 8.5 * appFontScale, weight: .semibold))
                    }
                    .foregroundStyle(Color.white.opacity(isEnlarged ? 0.78 : 0.42))
                    .help(isEnlarged ? "Click the live log to restore its normal size" : "Click the live log to make it larger")
                }
                HStack(spacing: 7) {
                    if busy {
                        ProgressView().controlSize(.mini).tint(Color(red: 0.62, green: 0.80, blue: 0.98))
                    } else {
                        Circle().fill(statusColor).frame(width: 6, height: 6)
                    }
                    Text(statusText)
                        .appFont(.caption2, weight: .medium)
                        .foregroundStyle(Color.white.opacity(0.78))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(statusText)
                    if let context, !context.isEmpty {
                        Text("· \(context)")
                            .appFont(.caption2)
                            .foregroundStyle(Color.white.opacity(0.70))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(context)
                    }
                    Spacer(minLength: 6)
                    if errorCount > 0 {
                        metricBadge("\(errorCount) error\(errorCount == 1 ? "" : "s")", color: Color(red: 1.0, green: 0.62, blue: 0.40))
                    }
                    if warningCount > 0 {
                        metricBadge("\(warningCount) warning\(warningCount == 1 ? "" : "s")", color: Color(red: 0.98, green: 0.82, blue: 0.40))
                    }
                }
                if busy {
                    AgentWorkingStatusView(activity: activity, lines: lines, startedAt: startedAt)
                        .padding(.top, 2)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(Color.white.opacity(0.045))
            .contentShape(Rectangle())
            .onTapGesture { toggleSize() }
            .help(isEnlarged ? "Click to restore the live log size" : "Click to enlarge the live log")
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
                                    .foregroundStyle(Color.white.opacity(0.52))
                                    .frame(width: 18, alignment: .trailing)
                                Text(displayLine(line))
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
                                TimelineView(.periodic(from: Date(), by: 0.55)) { timeline in
                                    let on = Int(timeline.date.timeIntervalSinceReferenceDate / 0.55) % 2 == 0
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
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 9)
                }
                .frame(minHeight: minLogHeight, maxHeight: maxLogHeight)
                .contentShape(Rectangle())
                .simultaneousGesture(TapGesture().onEnded { toggleSize() })
                .onAppear {
                    Task { @MainActor in proxy.scrollTo("bottom", anchor: .bottom) }
                }
                .onChange(of: lines) { _, _ in
                    guard !lines.isEmpty else { return }
                    withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo("bottom", anchor: .bottom) }
                }
                .onChange(of: busy) { _, working in
                    if working { isEnlarged = false }
                    Task { @MainActor in

                        withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo("bottom", anchor: .bottom) }
                    }
                }
                .onChange(of: isEnlarged) { _, _ in
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: UInt64((0.22) * 1_000_000_000))

                        withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo("bottom", anchor: .bottom) }
                    }
                }
            }
        }
        .background(Color(red: 10/255.0, green: 14/255.0, blue: 21/255.0), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(isEnlarged ? Color(red: 0.46, green: 0.86, blue: 0.98).opacity(0.50) : (busy ? Color(red: 0.36, green: 0.95, blue: 0.60).opacity(0.32) : Color.white.opacity(0.09)), lineWidth: isEnlarged ? 1.5 : 1)
        )
        .shadow(color: isEnlarged ? Color.black.opacity(0.35) : .clear, radius: isEnlarged ? 18 : 0, y: isEnlarged ? 8 : 0)
        .layoutPriority(isEnlarged ? 2 : 1)
        .animation(.easeInOut(duration: 0.2), value: isEnlarged)
        .accessibilityAction(named: Text(isEnlarged ? "Normalize live log" : "Enlarge live log")) { toggleSize() }
    }

    private func toggleSize() {
        withAnimation(.easeInOut(duration: 0.2)) { isEnlarged.toggle() }
    }

    private func plainTextOutput() -> String {
        SecretRedactor.redactAppText(lines.joined(separator: "\n"))
    }

    private func copyOutput() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(plainTextOutput(), forType: .string)
    }

    private func saveOutput() {
        let panel = NSSavePanel()
        panel.title = "Save Live Agent Output"
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        panel.nameFieldStringValue = "Agent-Output-\(stamp).txt"
        panel.allowedContentTypes = [.plainText]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? plainTextOutput().write(to: url, atomically: true, encoding: .utf8)
    }

    private func livePill(title: String, color: Color, on: Bool) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
                .shadow(color: color.opacity(on ? 0.9 : 0.15), radius: on ? 4 : 1)
                .opacity(on ? 1 : 0.45)
            Text(title)
                .font(.system(size: 8.5 * appFontScale, weight: .heavy, design: .monospaced))
                .foregroundStyle(color)
                .tracking(0.8)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(color.opacity(0.12), in: Capsule())
        .overlay(Capsule().strokeBorder(color.opacity(0.28)))
    }

    private func metricBadge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 9 * appFontScale, weight: .semibold, design: .monospaced))
            .foregroundStyle(color)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(color.opacity(0.12), in: Capsule())
            .overlay(Capsule().strokeBorder(color.opacity(0.24)))
            .fixedSize()
    }

    private static func isErrorLine(_ line: String) -> Bool {
        let lower = line.lowercased()
        return lower.contains("error") || lower.contains("failed") || lower.contains("rejected") || lower.contains("rolled back") || lower.contains("could not") || lower.contains("stopped:")
    }

    private static func isSuccessLine(_ line: String) -> Bool {
        let lower = line.lowercased()
        return lower.contains("passed") || lower.contains("applied") || lower.contains("completed") || lower.contains("done:") || lower.contains("validated")
    }

    private static func isWarningLine(_ line: String) -> Bool {
        let lower = line.lowercased()
        return lower.contains("warning") || lower.contains("warn:") || lower.contains("skipped") || lower.contains("retry") || lower.contains("retrying") || lower.contains("timed out") || lower.contains("timeout") || lower.contains("fallback")
    }

    private static func isStoppedLine(_ line: String) -> Bool {
        let lower = line.lowercased()
        return lower.contains("stopped:") || lower.contains("cancelled") || lower.contains("canceled") || lower.contains("stopped by user")
    }

    private func lineColor(_ line: String) -> Color {
        let lower = line.lowercased()
        if lower.contains("error") || lower.contains("failed") || lower.contains("rejected") || lower.contains("rolled back") || lower.contains("stopped") {
            return Color(red: 1.0, green: 0.66, blue: 0.36).opacity(0.92)
        }
        if lower.contains("warning") || lower.contains("warn:") || lower.contains("skipped") || lower.contains("retry") {
            return Color(red: 0.98, green: 0.82, blue: 0.40).opacity(0.92)
        }
        if lower.contains("passed") || lower.contains("applied") || lower.contains("done") || lower.contains("updated") || lower.contains("validated") {
            return Color(red: 0.46, green: 0.95, blue: 0.68).opacity(0.92)
        }
        return Color.white.opacity(0.80)
    }
}
