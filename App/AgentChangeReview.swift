import Foundation
import AppKit

/// One file the AI wants to add or change, with the before/after text and a
/// unified diff for the Review Changes step.
struct AgentChangeReviewItem: Identifiable {
    let id: String
    let path: String
    let isNewFile: Bool
    let oldText: String
    let newText: String
    let diff: CodeDiffFile?
    let added: Int
    let removed: Int

    var summary: String {
        let kind = isNewFile ? "new" : "edit"
        return "\(path) — \(kind), +\(added) −\(removed)"
    }

    var diffPreview: String {
        guard let diff else { return newText }
        let lines = CodeDiffEngine.lines(for: diff).map { line -> String in
            switch line.kind {
            case .added: return "+ " + line.text
            case .removed: return "- " + line.text
            case .context: return "  " + line.text
            }
        }
        return lines.isEmpty ? newText : lines.joined(separator: "\n")
    }
}

/// Builds the per-file review shown before Edit with AI and Fix with AI write
/// anything to disk. The user can untick files, or cancel to apply nothing.
enum AgentChangeReview {
    static let settingKey = "agent.reviewChanges.v1"

    static var isEnabled: Bool {
        SettingsDatabase.bool(forKey: settingKey, default: true)
    }

    static func items(files: [AgentFile], root: URL) -> [AgentChangeReviewItem] {
        let resolvedRoot = root.standardizedFileURL
        return files.map { file in
            let url = resolvedRoot.appendingPathComponent(file.path)
            let oldText = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            let existed = FileManager.default.fileExists(atPath: url.path)
            let isNew = !existed || oldText.isEmpty
            let diff = CodeDiffEngine.diff(path: file.path, oldText: oldText, newText: file.contents, isNewFile: isNew)
            let added = diff?.added ?? file.contents.split(separator: "\n", omittingEmptySubsequences: false).count
            let removed = diff?.removed ?? 0
            return AgentChangeReviewItem(
                id: file.path,
                path: file.path,
                isNewFile: isNew,
                oldText: oldText,
                newText: file.contents,
                diff: diff,
                added: added,
                removed: removed
            )
        }
    }

    /// Shows a modal review sheet. Returns the accepted files, or nil when the
    /// user cancels (nothing is applied). When review is disabled the original
    /// files are returned untouched.
    @MainActor
    static func prompt(files: [AgentFile], root: URL, title: String = "Review AI changes before applying") -> [AgentFile]? {
        guard isEnabled, !files.isEmpty else { return files }
        let items = items(files: files, root: root)
        let accessory = AgentChangeReviewAccessory(items: items)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = title
        let totalAdded = items.reduce(0) { $0 + $1.added }
        let totalRemoved = items.reduce(0) { $0 + $1.removed }
        alert.informativeText = "\(items.count) file\(items.count == 1 ? "" : "s") · +\(totalAdded) −\(totalRemoved) lines. Untick anything you do not want; Apply Selected writes the ticked files and creates a backup first."
        alert.accessoryView = accessory
        alert.addButton(withTitle: "Apply Selected")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()
        guard response == .alertFirstButtonReturn else { return nil }
        let accepted = Set(accessory.selectedPaths)
        let chosen = files.filter { accepted.contains($0.path) }
        guard !chosen.isEmpty else { return nil }
        return chosen
    }
}

@MainActor
final class AgentChangeReviewAccessory: NSView {
    let items: [AgentChangeReviewItem]
    let checkboxes: [NSButton]
    let preview: NSTextView

    init(items: [AgentChangeReviewItem]) {
        self.items = items
        var boxes: [NSButton] = []
        let listStack = NSStackView()
        listStack.orientation = .vertical
        listStack.alignment = .leading
        listStack.spacing = 6
        listStack.translatesAutoresizingMaskIntoConstraints = false
        let listScroll = NSScrollView()
        listScroll.hasVerticalScroller = true
        listScroll.drawsBackground = false
        listScroll.translatesAutoresizingMaskIntoConstraints = false
        listScroll.documentView = listStack

        for (index, item) in items.enumerated() {
            let box = NSButton(checkboxWithTitle: item.summary, target: nil, action: nil)
            box.state = .on
            box.tag = index
            box.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
            box.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            boxes.append(box)
            listStack.addArrangedSubview(box)
        }

        let text = NSTextView()
        text.isEditable = false
        text.font = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .regular)
        text.textColor = .textColor
        text.backgroundColor = .textBackgroundColor
        text.textContainerInset = NSSize(width: 6, height: 6)
        text.string = items.first?.diffPreview ?? ""
        let diffScroll = NSScrollView()
        diffScroll.hasVerticalScroller = true
        diffScroll.hasHorizontalScroller = true
        diffScroll.borderType = .bezelBorder
        diffScroll.translatesAutoresizingMaskIntoConstraints = false
        diffScroll.documentView = text

        self.checkboxes = boxes
        self.preview = text
        super.init(frame: NSRect(x: 0, y: 0, width: 720, height: 330))
        addSubview(listScroll)
        addSubview(diffScroll)
        translatesAutoresizingMaskIntoConstraints = true
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 720),
            heightAnchor.constraint(equalToConstant: 330),
            listScroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            listScroll.topAnchor.constraint(equalTo: topAnchor),
            listScroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            listScroll.widthAnchor.constraint(equalToConstant: 290),
            listStack.widthAnchor.constraint(lessThanOrEqualTo: listScroll.widthAnchor, constant: -12),
            diffScroll.leadingAnchor.constraint(equalTo: listScroll.trailingAnchor, constant: 10),
            diffScroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            diffScroll.topAnchor.constraint(equalTo: topAnchor),
            diffScroll.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        for box in boxes {
            box.target = self
            box.action = #selector(toggle(_:))
        }
    }

    required init?(coder: NSCoder) { nil }

    var selectedPaths: [String] {
        var result: [String] = []
        for (index, box) in checkboxes.enumerated() where box.state == .on && index < items.count {
            result.append(items[index].path)
        }
        return result
    }

    @objc private func toggle(_ sender: NSButton) {
        guard sender.tag >= 0, sender.tag < items.count else { return }
        preview.string = items[sender.tag].diffPreview
        preview.scrollToBeginningOfDocument(nil)
    }
}
