import Foundation

enum HelpBlock: Equatable {
    case heading(Int, String)
    case paragraph(String)
    case bullets([String])
    case numbered([String])
    case quote(String)
    case code(String)
    case image(resource: String, caption: String)
    case divider
}

struct HelpDoc: Identifiable, Equatable {
    let id: String
    let title: String
    let subtitle: String
    let icon: String
    let category: String
    let order: Int
    let blocks: [HelpBlock]
    let plainText: String

    static func == (lhs: HelpDoc, rhs: HelpDoc) -> Bool { lhs.id == rhs.id }
}

/// Loads the Help documentation from Markdown files bundled in
/// App/Resources/HelpDocs. Each file starts with simple front matter:
///
///     ---
///     id: build-install
///     title: Build & Install
///     subtitle: One line summary
///     icon: hammer
///     category: Getting started
///     ---
///
/// Followed by normal Markdown: #, ##, ### headings, paragraphs, - and 1.
/// lists, > callouts, ``` code blocks, --- rules and ![caption](resource)
/// images. Images refer to PNG files bundled in Resources/Help.
enum HelpMarkdown {
    static func loadDocs() -> [HelpDoc] {
        let urls = markdownURLs()
        let docs = urls.compactMap { url -> HelpDoc? in
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
            return parse(text: text, fallbackID: url.deletingPathExtension().lastPathComponent)
        }
        return docs.sorted {
            if $0.order != $1.order { return $0.order < $1.order }
            return $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
    }

    private static func markdownURLs() -> [URL] {
        var candidates: [URL] = []
        if let nested = Bundle.main.urls(forResourcesWithExtension: "md", subdirectory: "HelpDocs") {
            candidates.append(contentsOf: nested)
        }
        if candidates.isEmpty, let dir = Bundle.main.url(forResource: "HelpDocs", withExtension: nil),
           let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            candidates = items.filter { $0.pathExtension.lowercased() == "md" }
        }
        if candidates.isEmpty, let flat = Bundle.main.urls(forResourcesWithExtension: "md", subdirectory: nil) {
            candidates = flat
        }
        return candidates.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    static func parse(text: String, fallbackID: String = "doc") -> HelpDoc {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let rawLines = normalized.components(separatedBy: "\n")
        var meta: [String: String] = [:]
        var bodyStart = 0
        if rawLines.first?.trimmingCharacters(in: .whitespaces) == "---" {
            var i = 1
            while i < rawLines.count, rawLines[i].trimmingCharacters(in: .whitespaces) != "---" {
                let line = rawLines[i]
                if let colon = line.firstIndex(of: ":") {
                    let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                    let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                    meta[key] = value
                }
                i += 1
            }
            if i < rawLines.count { bodyStart = i + 1 }
        }
        let bodyLines = Array(rawLines.dropFirst(bodyStart))
        let blocks = parseBlocks(bodyLines)
        var title = meta["title"] ?? ""
        if title.isEmpty {
            for block in blocks {
                if case let .heading(level, text) = block, level == 1 { title = text; break }
            }
        }
        if title.isEmpty { title = fallbackID }
        let plain = blocks.map { block -> String in
            switch block {
            case .heading(_, let text), .paragraph(let text), .quote(let text): return text
            case .bullets(let items), .numbered(let items): return items.joined(separator: " ")
            case .code(let text): return text
            case .image(_, let caption): return caption
            case .divider: return ""
            }
        }.joined(separator: "\n")
        return HelpDoc(
            id: meta["id"] ?? fallbackID,
            title: title,
            subtitle: meta["subtitle"] ?? "",
            icon: meta["icon"] ?? "doc.text",
            category: meta["category"] ?? "Help",
            order: Int(meta["order"] ?? "") ?? 999,
            blocks: blocks,
            plainText: plain
        )
    }

    private static func parseBlocks(_ lines: [String]) -> [HelpBlock] {
        var blocks: [HelpBlock] = []
        var i = 0
        func isBlockStart(_ line: String) -> Bool {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.isEmpty { return true }
            if t.hasPrefix("#") || t.hasPrefix("```") || t == "---" { return true }
            if t.hasPrefix("> ") || t.hasPrefix("- ") || t.hasPrefix("* ") || t.hasPrefix("![") { return true }
            if numberedPrefix(t) != nil { return true }
            return false
        }
        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { i += 1; continue }
            if trimmed == "---" {
                blocks.append(.divider); i += 1; continue
            }
            if trimmed.hasPrefix("```") {
                var codeLines: [String] = []
                i += 1
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    codeLines.append(lines[i]); i += 1
                }
                if i < lines.count { i += 1 }
                blocks.append(.code(codeLines.joined(separator: "\n")))
                continue
            }
            if trimmed.hasPrefix("#") {
                var level = 0
                while level < trimmed.count {
                    let idx = trimmed.index(trimmed.startIndex, offsetBy: level)
                    if trimmed[idx] == "#" { level += 1 } else { break }
                }
                let rest = trimmed.dropFirst(level).trimmingCharacters(in: .whitespaces)
                if level > 0, level <= 4, !rest.isEmpty {
                    blocks.append(.heading(level, rest)); i += 1; continue
                }
            }
            if trimmed.hasPrefix("![") {
                if let openParen = trimmed.range(of: "](", options: .backwards), trimmed.hasSuffix(")") {
                    let caption = String(trimmed[trimmed.index(trimmed.startIndex, offsetBy: 2)..<openParen.lowerBound]).trimmingCharacters(in: .whitespaces)
                    let resource = String(trimmed[openParen.upperBound..<trimmed.index(before: trimmed.endIndex)]).trimmingCharacters(in: .whitespaces)
                    blocks.append(.image(resource: resource, caption: caption)); i += 1; continue
                }
            }
            if trimmed.hasPrefix("> ") || trimmed == ">" {
                var quoteLines: [String] = []
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    if t.hasPrefix("> ") { quoteLines.append(String(t.dropFirst(2))); i += 1 }
                    else if t == ">" { quoteLines.append(""); i += 1 }
                    else { break }
                }
                blocks.append(.quote(quoteLines.joined(separator: " "))); continue
            }
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                var items: [String] = []
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    if t.hasPrefix("- ") || t.hasPrefix("* ") {
                        items.append(String(t.dropFirst(2))); i += 1
                    } else { break }
                }
                blocks.append(.bullets(items)); continue
            }
            if let firstNumber = numberedPrefix(trimmed) {
                var items: [String] = []
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    if let number = numberedPrefix(t), number == firstNumber + items.count {
                        items.append(String(t.dropFirst("\(number). ".count))); i += 1
                    } else { break }
                }
                blocks.append(.numbered(items)); continue
            }
            var paragraphLines: [String] = []
            while i < lines.count {
                let raw = lines[i]
                let t = raw.trimmingCharacters(in: .whitespaces)
                if t.isEmpty { break }
                if !paragraphLines.isEmpty && isBlockStart(raw) { break }
                paragraphLines.append(t); i += 1
            }
            if !paragraphLines.isEmpty {
                blocks.append(.paragraph(paragraphLines.joined(separator: " ")))
            }
        }
        return blocks
    }

    private static func numberedPrefix(_ line: String) -> Int? {
        guard let dot = line.firstIndex(of: "."), dot > line.startIndex else { return nil }
        let prefix = line[..<dot]
        guard prefix.allSatisfy({ $0.isNumber }), let n = Int(prefix) else { return nil }
        let after = line.index(after: dot)
        guard after < line.endIndex, line[after] == " " else { return nil }
        return n
    }
}
