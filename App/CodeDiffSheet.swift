import SwiftUI
import AppKit

@MainActor
struct CodeDiffSheet: View {
    @Environment(\.colorScheme) private var appearance
    @Environment(\.dismiss) private var dismiss
    let diffs: [CodeDiffFile]
    @State private var selectedPath: String?

    private var selectedDiff: CodeDiffFile? {
        diffs.first { $0.path == selectedPath } ?? diffs.first
    }

    private var canvas: Color {
        appearance == .dark ? Color(red: 17/255.0, green: 23/255.0, blue: 31/255.0) : Color(red: 235/255.0, green: 240/255.0, blue: 247.0/255.0)
    }

    private var totalAdded: Int { diffs.reduce(0) { $0 + $1.added } }
    private var totalRemoved: Int { diffs.reduce(0) { $0 + $1.removed } }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "plus.forwardslash.minus")
                    .font(.system(size: 26))
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Code Diff").appFont(.title3, weight: .bold)
                    Text("\(diffs.count) file\(diffs.count == 1 ? "" : "s") changed · +\(totalAdded) −\(totalRemoved) lines")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Close") { dismiss() }
                    .controlSize(.small)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            Divider()
            if diffs.isEmpty {
                ContentUnavailableView("No changes", systemImage: "checkmark.circle", description: Text("No Swift file changes were recorded for this edit."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(diffs) { diff in
                                Button {
                                    selectedPath = diff.path
                                } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(diff.path)
                                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                        HStack(spacing: 6) {
                                            if diff.isNewFile { Text("NEW").appFont(.caption2, weight: .bold).foregroundStyle(.green) }
                                            Text("+\(diff.added)").font(.system(size: 10, weight: .semibold, design: .monospaced)).foregroundStyle(.green)
                                            Text("−\(diff.removed)").font(.system(size: 10, weight: .semibold, design: .monospaced)).foregroundStyle(.red)
                                        }
                                    }
                                    .padding(8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(selectedDiff?.path == diff.path ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(12)
                    }
                    .frame(width: 240)
                    Divider()
                    ScrollView([.horizontal, .vertical]) {
                        VStack(alignment: .leading, spacing: 0) {
                            if let diff = selectedDiff {
                                ForEach(CodeDiffEngine.lines(for: diff)) { line in
                                    HStack(alignment: .top, spacing: 0) {
                                        Text(line.oldLine.map { String($0) } ?? "")
                                            .frame(width: 38, alignment: .trailing)
                                            .foregroundStyle(.secondary)
                                        Text(line.newLine.map { String($0) } ?? "")
                                            .frame(width: 38, alignment: .trailing)
                                            .foregroundStyle(.secondary)
                                        Text(prefix(for: line.kind))
                                            .frame(width: 16, alignment: .center)
                                            .foregroundStyle(color(for: line.kind))
                                        Text(line.text.isEmpty ? " " : line.text)
                                            .foregroundStyle(line.kind == .context && line.oldLine == nil ? .secondary : .primary)
                                            .textSelection(.enabled)
                                        Spacer(minLength: 0)
                                    }
                                    .font(.system(size: 11, design: .monospaced))
                                    .padding(.vertical, 1)
                                    .padding(.trailing, 10)
                                    .background(background(for: line.kind))
                                }
                            }
                        }
                        .padding(.vertical, 8)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            Divider()
            HStack {
                Text("Green = added, red = removed, gray = context (3 lines around changes).")
                    .appFont(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Close") { dismiss() }.controlSize(.small)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .frame(width: 980, height: 720)
        .background(canvas)
        .onAppear { if selectedPath == nil { selectedPath = diffs.first?.path } }
    }

    private func prefix(for kind: CodeDiffKind) -> String {
        switch kind {
        case .added: return "+"
        case .removed: return "−"
        case .context: return " "
        }
    }

    private func color(for kind: CodeDiffKind) -> Color {
        switch kind {
        case .added: return .green
        case .removed: return .red
        case .context: return .secondary
        }
    }

    private func background(for kind: CodeDiffKind) -> Color {
        switch kind {
        case .added: return Color.green.opacity(0.14)
        case .removed: return Color.red.opacity(0.14)
        case .context: return Color.clear
        }
    }
}
