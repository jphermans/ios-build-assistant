import Foundation

struct LoadedPromptFile: Equatable {
    let text: String
    let fileName: String
    let wasMarkdown: Bool
}

enum PromptFileError: LocalizedError {
    case unsupportedType(String)
    case unreadable(String)
    case empty

    var errorDescription: String? {
        switch self {
        case .unsupportedType(let ext):
            let shown = ext.isEmpty ? "file" : ".\(ext)"
            return "Unsupported prompt file type \(shown). Choose a .txt or .md file."
        case .unreadable(let detail):
            return "The prompt file could not be read: \(detail)"
        case .empty:
            return "The prompt file is empty."
        }
    }
}

/// Loads an app idea or change-request prompt from a .txt or .md file.
/// Markdown files have their formatting stripped before the text becomes the
/// prompt, so the coding agent receives plain instructions rather than syntax.
enum PromptFileLoader {
    static let plainTextExtensions: Set<String> = ["txt"]
    static let markdownExtensions: Set<String> = ["md", "markdown", "mdown", "mkd"]
    static var supportedExtensions: [String] { ["txt", "md", "markdown"] }

    static func isMarkdown(_ url: URL) -> Bool {
        markdownExtensions.contains(url.pathExtension.lowercased())
    }

    static func load(from url: URL) throws -> LoadedPromptFile {
        let ext = url.pathExtension.lowercased()
        guard plainTextExtensions.contains(ext) || markdownExtensions.contains(ext) else {
            throw PromptFileError.unsupportedType(ext)
        }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw PromptFileError.unreadable(error.localizedDescription)
        }
        guard let raw = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .utf16)
            ?? String(data: data, encoding: .isoLatin1) else {
            throw PromptFileError.unreadable("The file is not valid UTF-8 text.")
        }
        let wasMarkdown = markdownExtensions.contains(ext)
        let body = wasMarkdown ? stripMarkdown(raw) : raw
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw PromptFileError.empty }
        return LoadedPromptFile(text: text, fileName: url.lastPathComponent, wasMarkdown: wasMarkdown)
    }

    /// Removes Markdown syntax while keeping the actual wording, lists, code
    /// and line structure intact. Fenced code blocks keep their code content;
    /// only the fence lines are removed.
    static func stripMarkdown(_ source: String) -> String {
        var text = source
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        // YAML front matter at the very top.
        if text.hasPrefix("---\n") {
            let rest = text.dropFirst(4)
            if let end = rest.range(of: "\n---") {
                let after = rest[end.upperBound...]
                if after.hasPrefix("\n") {
                    text = String(after.dropFirst())
                } else if after.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    text = ""
                }
            }
        }

        var output: [String] = []
        var insideFence = false
        for rawLine in text.components(separatedBy: "\n") {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                insideFence.toggle()
                continue
            }
            if insideFence {
                output.append(rawLine)
                continue
            }

            let leading = String(rawLine.prefix { $0 == " " || $0 == "\t" })
            var content = String(rawLine.dropFirst(leading.count))

            // Blockquote markers (including nested quotes).
            while content.hasPrefix(">") {
                content.removeFirst()
                if content.hasPrefix(" ") { content.removeFirst() }
            }

            // ATX headings: ## Heading -> Heading.
            if content.hasPrefix("#") {
                let hashes = content.prefix { $0 == "#" }.count
                if (1...6).contains(hashes) {
                    let rest = content.dropFirst(hashes)
                    if rest.isEmpty || rest.first == " " {
                        content = String(rest.drop { $0 == " " })
                    }
                }
            }

            // Horizontal rules.
            let compact = content.replacingOccurrences(of: " ", with: "")
            if compact.count >= 3, compact.allSatisfy({ $0 == "-" || $0 == "*" || $0 == "_" }) {
                continue
            }

            // Markdown table separator rows (| --- | :---: |).
            if content.contains("|") {
                let pipeOnly = content.replacingOccurrences(of: " ", with: "")
                if !pipeOnly.isEmpty, pipeOnly.allSatisfy({ $0 == "|" || $0 == "-" || $0 == ":" }) {
                    continue
                }
            }

            // Task-list checkboxes: "- [ ] item" / "- [x] item" -> "- item".
            content = content.replacingOccurrences(
                of: #"^(\s*(?:[-*+]|\d+\.)\s+)\[[ xX]\]\s+"#,
                with: "$1",
                options: .regularExpression
            )

            // Markdown table rows: "| a | b |" -> "a  b".
            if content.contains("|") {
                let cells = content
                    .split(separator: "|", omittingEmptySubsequences: true)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                if !cells.isEmpty { content = cells.joined(separator: "  ") }
            }

            // Images and links.
            content = content.replacingOccurrences(
                of: #"!\[([^\]]*)\]\([^)]*\)"#,
                with: "$1",
                options: .regularExpression
            )
            content = content.replacingOccurrences(
                of: #"\[([^\]]+)\]\(([^)]+)\)"#,
                with: "$1 ($2)",
                options: .regularExpression
            )

            // Inline backticks.
            content = content.replacingOccurrences(of: "`", with: "")

            // Bold / italic (asterisks and underscores). Underscore italic
            // requires word boundaries so identifiers like snake_case survive.
            content = content.replacingOccurrences(
                of: #"(\*\*\*|___)(.+?)\1"#,
                with: "$2",
                options: .regularExpression
            )
            content = content.replacingOccurrences(
                of: #"(\*\*|__)(.+?)\1"#,
                with: "$2",
                options: .regularExpression
            )
            content = content.replacingOccurrences(
                of: #"(?<![\w*])\*(?!\s)([^*]+?)\*(?!\w)"#,
                with: "$1",
                options: .regularExpression
            )
            content = content.replacingOccurrences(
                of: #"(?<!\w)_(?!\s)([^_]+?)_(?!\w)"#,
                with: "$1",
                options: .regularExpression
            )

            // Escaped punctuation like \* or \[ -> literal character.
            content = content.replacingOccurrences(
                of: #"\\([\\`*_{}\[\]()#+\-.!>])"#,
                with: "$1",
                options: .regularExpression
            )

            let line = (leading + content).replacingOccurrences(
                of: #"\s+$"#,
                with: "",
                options: .regularExpression
            )
            output.append(line)
        }

        var result = output.joined(separator: "\n")
        result = result.replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
