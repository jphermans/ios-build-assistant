import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct HelpView: View {
    private static let bundledDocs: [HelpDoc] = HelpMarkdown.loadDocs()
    private static let sidebarWidthKey = "help.sidebar.width.v1"
    private static let sidebarCollapsedKey = "help.sidebar.collapsed.v1"
    private static let sidebarMinWidth: CGFloat = 220
    private static let sidebarMaxWidth: CGFloat = 480
    private static let sidebarDefaultWidth: CGFloat = 320

    @State private var selectedID: String
    @State private var searchText = ""
    @State private var sidebarWidth: CGFloat
    @State private var sidebarCollapsed: Bool
    @State private var sidebarDragStartWidth: CGFloat?
    @State private var sidebarHandleHovered = false
    @Environment(\.colorScheme) private var appearance
    @Environment(\.appTheme) private var appTheme
    @Environment(\.appAccent) private var appAccent
    @Environment(\.appFontScale) private var appFontScale

    init() {
        let docs = HelpView.bundledDocs
        let requested = ProcessInfo.processInfo.environment["IOSBA_HELP_TOPIC"]
        let initial = docs.first(where: { $0.id == requested })?.id ?? docs.first?.id ?? ""
        _selectedID = State(initialValue: initial)
        let storedWidth = Double(SettingsDatabase.string(forKey: HelpView.sidebarWidthKey) ?? "") ?? Double(HelpView.sidebarDefaultWidth)
        let clampedWidth = min(max(CGFloat(storedWidth), HelpView.sidebarMinWidth), HelpView.sidebarMaxWidth)
        _sidebarWidth = State(initialValue: clampedWidth)
        _sidebarCollapsed = State(initialValue: SettingsDatabase.bool(forKey: HelpView.sidebarCollapsedKey, default: false))
    }

    private var docs: [HelpDoc] { HelpView.bundledDocs }

    private var canvas: Color {
        appTheme.canvas(for: appearance)
    }

    private var sidebarBackground: Color {
        appearance == .dark ? Color.black.opacity(0.16) : Color.white.opacity(0.42)
    }

    private var filteredDocs: [HelpDoc] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return docs }
        return docs.filter { doc in
            doc.title.localizedCaseInsensitiveContains(query)
                || doc.subtitle.localizedCaseInsensitiveContains(query)
                || doc.category.localizedCaseInsensitiveContains(query)
                || doc.plainText.localizedCaseInsensitiveContains(query)
        }
    }

    private var groups: [(category: String, docs: [HelpDoc])] {
        var order: [String] = []
        var map: [String: [HelpDoc]] = [:]
        for doc in filteredDocs {
            if map[doc.category] == nil { order.append(doc.category) }
            map[doc.category, default: []].append(doc)
        }
        return order.map { ($0, map[$0] ?? []) }
    }

    private var selectedDoc: HelpDoc? {
        docs.first(where: { $0.id == selectedID }) ?? docs.first
    }

    var body: some View {
        HStack(spacing: 0) {
            if !sidebarCollapsed {
                sidebar
                    .frame(width: sidebarWidth)
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
            sidebarHandle
            detail
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(canvas)
    }

    private var sidebarHandle: some View {
        ZStack {
            Divider()
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    sidebarCollapsed.toggle()
                }
                SettingsDatabase.set(sidebarCollapsed, forKey: HelpView.sidebarCollapsedKey)
            } label: {
                Image(systemName: sidebarCollapsed ? "chevron.right" : "chevron.left")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 15, height: 28)
                    .background(.regularMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(.primary.opacity(0.10)))
            }
            .buttonStyle(.plain)
            .help(sidebarCollapsed ? "Show the Help sidebar — click or drag right to widen it" : "Click to hide the Help sidebar, or drag to resize it for easier reading")
            .accessibilityLabel(sidebarCollapsed ? "Show help sidebar" : "Hide help sidebar")
        }
        .frame(width: 15)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .onHover { hovering in
            if hovering && !sidebarHandleHovered {
                sidebarHandleHovered = true
                NSCursor.resizeLeftRight.push()
            } else if !hovering && sidebarHandleHovered {
                sidebarHandleHovered = false
                NSCursor.pop()
            }
        }
        .onDisappear {
            if sidebarHandleHovered {
                sidebarHandleHovered = false
                NSCursor.pop()
            }
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 5, coordinateSpace: .global)
                .onChanged { value in
                    if sidebarDragStartWidth == nil { sidebarDragStartWidth = sidebarWidth }
                    if sidebarCollapsed { sidebarCollapsed = false }
                    let proposed = (sidebarDragStartWidth ?? sidebarWidth) + value.translation.width
                    sidebarWidth = min(max(proposed, HelpView.sidebarMinWidth), HelpView.sidebarMaxWidth)
                }
                .onEnded { _ in
                    sidebarDragStartWidth = nil
                    SettingsDatabase.set(String(Double(sidebarWidth)), forKey: HelpView.sidebarWidthKey)
                    SettingsDatabase.set(sidebarCollapsed, forKey: HelpView.sidebarCollapsedKey)
                }
        )
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "questionmark.circle.fill")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(appAccent)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Help Center").appFont(.headline, weight: .bold).foregroundStyle(appAccent)
                        Text("iOS Build Assistant").appFont(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    Button { exportHelpPDF() } label: {
                        Image(systemName: "doc.richtext")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Save the complete Help Center as a PDF manual")
                    .accessibilityLabel("Save complete Help as PDF")
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            sidebarCollapsed = true
                        }
                        SettingsDatabase.set(true, forKey: HelpView.sidebarCollapsedKey)
                    } label: {
                        Image(systemName: "sidebar.left")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Hide the sidebar to make more room for reading; click the divider or drag it to resize")
                    .accessibilityLabel("Hide help sidebar")
                }
                searchField
            }
            .padding(.horizontal, 16)
            .padding(.top, 18)
            .padding(.bottom, 8)

            if filteredDocs.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text("No results").appFont(.callout, weight: .semibold)
                    Text("Nothing in Help matches “\(searchText.trimmingCharacters(in: .whitespacesAndNewlines))”. Try a shorter word.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Clear Search") { searchText = "" }
                        .controlSize(.small)
                        .padding(.top, 2)
                }
                .padding(.horizontal, 22)
                .padding(.top, 26)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(groups, id: \.category) { group in
                            Text(group.category.uppercased())
                                .font(.system(size: 10.5 * appFontScale, weight: .semibold))
                                .tracking(0.8)
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 10)
                                .padding(.top, 14)
                                .padding(.bottom, 4)
                            ForEach(group.docs) { doc in
                                sidebarRow(doc)
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 16)
                }
            }
        }
        .background(sidebarBackground)
    }

    private var searchField: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
            TextField("Search help", text: $searchText)
                .textFieldStyle(.plain)
                .font(.system(size: 13 * appFontScale))
                .accessibilityLabel("Search help")
                .help("Search every Help page, heading and paragraph")
            if !searchText.isEmpty {
                Button { searchText = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear help search")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.primary.opacity(0.10)))
    }

    private func sidebarRow(_ doc: HelpDoc) -> some View {
        let isSelected = doc.id == selectedDoc?.id
        return Button {
            selectedID = doc.id
        } label: {
            HStack(spacing: 10) {
                Image(systemName: doc.icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(isSelected ? appAccent : Color.secondary)
                    .frame(width: 24, height: 24)
                    .background(isSelected ? appAccent.opacity(0.16) : Color.clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                Text(doc.title)
                    .font(.system(size: 13 * appFontScale, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(isSelected ? appAccent.opacity(0.13) : Color.clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - Detail

    private var detail: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Color.clear.frame(height: 1).id("help-top")
                    if let doc = selectedDoc {
                        docHeader(doc)
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(Array(doc.blocks.enumerated()), id: \.offset) { _, block in
                                blockView(block)
                            }
                        }
                        footer
                    } else {
                        Text("Help content could not be loaded.")
                            .appFont(.callout)
                            .foregroundStyle(.secondary)
                            .padding(40)
                    }
                }
                .frame(maxWidth: 820, alignment: .leading)
                .padding(.horizontal, 40)
                .padding(.top, 30)
                .padding(.bottom, 26)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .defaultScrollAnchor(ProcessInfo.processInfo.environment["IOSBA_HELP_SCROLL_BOTTOM"] == "1" ? .bottom : .top)
            .onChange(of: selectedID) { _, _ in
                proxy.scrollTo("help-top", anchor: .top)
            }
            .onChange(of: searchText) { _, _ in
                if !filteredDocs.contains(where: { $0.id == selectedID }), let first = filteredDocs.first {
                    selectedID = first.id
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .helpOpenTopic)) { notification in
                guard let topic = notification.object as? String else { return }
                if docs.contains(where: { $0.id == topic }) {
                    searchText = ""
                    selectedID = topic
                }
            }
        }
    }

    private func docHeader(_ doc: HelpDoc) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(doc.category.uppercased())
                .font(.system(size: 10.5 * appFontScale, weight: .bold))
                .tracking(0.9)
                .foregroundStyle(appAccent)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(appAccent.opacity(0.12), in: Capsule())
            HStack(alignment: .top, spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(appAccent.opacity(0.13))
                    Image(systemName: doc.icon)
                        .font(.system(size: 22 * appFontScale, weight: .semibold))
                        .foregroundStyle(appAccent)
                }
                .frame(width: 50, height: 50)
                VStack(alignment: .leading, spacing: 5) {
                    Text(doc.title)
                        .font(.system(size: 27 * appFontScale, weight: .bold))
                        .foregroundStyle(.primary)
                    if !doc.subtitle.isEmpty {
                        Text(doc.subtitle)
                            .font(.system(size: 14.5 * appFontScale))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Divider().padding(.top, 4)
        }
        .padding(.bottom, 14)
    }

    @ViewBuilder
    private func blockView(_ block: HelpBlock) -> some View {
        switch block {
        case .heading(let level, let text):
            switch level {
            case 2:
                Text(inline(text))
                    .font(.system(size: 19 * appFontScale, weight: .semibold))
                    .padding(.top, 16)
                    .padding(.bottom, 1)
                    .fixedSize(horizontal: false, vertical: true)
            case 3:
                Text(inline(text))
                    .font(.system(size: 15.5 * appFontScale, weight: .semibold))
                    .padding(.top, 8)
                    .fixedSize(horizontal: false, vertical: true)
            default:
                Text(inline(text))
                    .font(.system(size: 14 * appFontScale, weight: .semibold))
                    .padding(.top, 6)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .paragraph(let text):
            Text(inline(text))
                .font(.system(size: 14 * appFontScale))
                .lineSpacing(5)
                .foregroundStyle(.primary.opacity(0.9))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        case .bullets(let items):
            VStack(alignment: .leading, spacing: 7) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Circle()
                            .fill(appAccent)
                            .frame(width: 5, height: 5)
                            .padding(.top, 6)
                        Text(inline(item))
                            .font(.system(size: 14 * appFontScale))
                            .lineSpacing(4)
                            .foregroundStyle(.primary.opacity(0.9))
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                }
            }
            .padding(.vertical, 1)
        case .numbered(let items):
            VStack(alignment: .leading, spacing: 9) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    HStack(alignment: .top, spacing: 10) {
                        Text("\(index + 1)")
                            .font(.system(size: 10.5, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .frame(width: 20, height: 20)
                            .background(Color.accentColor, in: Circle())
                            .padding(.top, 1)
                        Text(inline(item))
                            .font(.system(size: 14 * appFontScale))
                            .lineSpacing(4)
                            .foregroundStyle(.primary.opacity(0.9))
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                }
            }
            .padding(.vertical, 1)
        case .quote(let text):
            HStack(alignment: .top, spacing: 12) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(appAccent.opacity(0.85))
                    .frame(width: 3)
                Text(inline(text))
                    .font(.system(size: 13.5 * appFontScale))
                    .lineSpacing(4)
                    .foregroundStyle(.primary.opacity(0.88))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 10)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(appAccent.opacity(0.07), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(appAccent.opacity(0.18)))
        case .code(let code):
            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.system(size: 12 * appFontScale, design: .monospaced))
                    .foregroundStyle(.primary.opacity(0.9))
                    .textSelection(.enabled)
                    .padding(12)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.primary.opacity(0.10)))
        case .image(let resource, let caption):
            if let image = loadHelpImage(named: resource) {
                VStack(alignment: .leading, spacing: 7) {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(maxWidth: 720, alignment: .leading)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
                        .shadow(color: Color.black.opacity(0.16), radius: 8, y: 3)
                    if !caption.isEmpty {
                        Text(caption)
                            .font(.system(size: 12 * appFontScale))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.top, 6)
            }
        case .divider:
            Divider().padding(.vertical, 6)
        }
    }

    private var footer: some View {
        VStack(spacing: 0) {
            Divider().padding(.top, 26)
            HStack {
                Text("Version \(AppWindows.marketingVersion) (\(AppWindows.buildNumber)) · © 2026 JPHsystems")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button { exportHelpPDF() } label: {
                    Label("Save Complete Help as PDF…", systemImage: "doc.richtext")
                }
                .controlSize(.small)
                .fixedSize(horizontal: true, vertical: false)
                .help("Save every Help topic into one PDF manual that can be printed or shared offline")
                Button { AppWindows.showStartScreen() } label: {
                    Label("Start", systemImage: "house")
                }
                .controlSize(.small)
                .fixedSize(horizontal: true, vertical: false)
                .help("Close Help and return to the Start Here screen")
                Button("Close") { AppWindows.closeWindow("help") }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.top, 14)
        }
    }

    private func exportHelpPDF() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "iOS-Build-Assistant-Help-\(AppWindows.marketingVersion).pdf"
        panel.message = "Save the complete Help Center as a PDF manual"
        panel.allowedContentTypes = [.pdf]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let data = HelpPDFExporter.pdfData(docs: docs)
        do {
            try data.write(to: url, options: .atomic)
            let alert = NSAlert()
            alert.messageText = "Complete Help saved"
            alert.informativeText = "Saved \(docs.count) help topics to \(url.path).\n\nFile size: \(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file))"
            alert.addButton(withTitle: "OK")
            alert.runModal()
        } catch {
            let alert = NSAlert()
            alert.messageText = "Could not save Help PDF"
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: "OK")
            alert.runModal()
        }
    }

    private func inline(_ text: String) -> AttributedString {
        (try? AttributedString(
            markdown: text,
            options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )) ?? AttributedString(text)
    }

    private func loadHelpImage(named name: String) -> NSImage? {
        var resource = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if resource.hasSuffix(".png") { resource = String(resource.dropLast(4)) }
        for url in [
            Bundle.main.url(forResource: resource, withExtension: "png"),
            Bundle.main.url(forResource: resource, withExtension: "png", subdirectory: "Help")
        ].compactMap({ $0 }) {
            if let image = NSImage(contentsOf: url) { return image }
        }
        return nil
    }
}
