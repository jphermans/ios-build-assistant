import Foundation

/// Project-local slash commands stored as Markdown files in
/// `.iosbuildassistant/commands/<name>.md`. A simple optional front matter
/// block (`description:` / `name:`) is supported; the rest of the file is the
/// prompt template. These commands are merged with the SQLite commands so a
/// project can ship reusable prompts in git.
enum ProjectSlashCommandStore {
    static let folderName = ".iosbuildassistant/commands"
    static let maxFileChars = 12_000

    static func folder(for projectFolder: URL) -> URL {
        projectFolder.standardizedFileURL.appendingPathComponent(folderName, isDirectory: true)
    }

    static func load(projectFolder: URL?) -> [AgentSlashCommand] {
        guard let projectFolder else { return [] }
        let dir = folder(for: projectFolder)
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else { return [] }
        var commands: [AgentSlashCommand] = []
        for url in urls.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            guard url.pathExtension.lowercased() == "md",
                  let raw = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let fallbackName = url.deletingPathExtension().lastPathComponent
            let parsed = parse(raw: raw, fallbackName: fallbackName)
            guard let command = parsed else { continue }
            commands.append(command)
        }
        return commands
    }

    static func parse(raw: String, fallbackName: String) -> AgentSlashCommand? {
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var lines = normalized.components(separatedBy: "\n")
        var description = ""
        var explicitName: String?
        if lines.first?.trimmingCharacters(in: .whitespaces) == "---" {
            var index = 1
            var foundEnd = false
            while index < lines.count {
                let line = lines[index]
                if line.trimmingCharacters(in: .whitespaces) == "---" {
                    lines = Array(lines.dropFirst(index + 1))
                    foundEnd = true
                    break
                }
                if let colon = line.firstIndex(of: ":") {
                    let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                    let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                    if key == "description" { description = value }
                    if key == "name" { explicitName = value }
                }
                index += 1
            }
            if !foundEnd { lines = normalized.components(separatedBy: "\n") }
        }
        let template = String(lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxFileChars))
        let name = AgentSlashCommandStore.normalizedName(explicitName ?? fallbackName)
        guard AgentSlashCommandStore.isValidName(name), !template.isEmpty else { return nil }
        return AgentSlashCommand(
            id: "file|\(name)",
            name: name,
            description: description.isEmpty ? "Project command from \(folderName)/\(name).md" : description,
            template: template,
            enabled: true,
            builtIn: true
        )
    }

    /// Project file commands override SQLite commands with the same name.
    static func merged(sqliteCommands: [AgentSlashCommand], projectFolder: URL?) -> [AgentSlashCommand] {
        let disk = load(projectFolder: projectFolder)
        var result = sqliteCommands.filter { command in !disk.contains(where: { $0.name == command.name }) }
        result.append(contentsOf: disk)
        return result
    }

    /// Writes a command template to `.iosbuildassistant/commands/<name>.md`.
    @discardableResult
    static func write(_ command: AgentSlashCommand, projectFolder: URL) throws -> URL {
        let name = AgentSlashCommandStore.normalizedName(command.name)
        guard AgentSlashCommandStore.isValidName(name) else { throw ProjectSlashCommandError("Invalid command name.") }
        let dir = folder(for: projectFolder)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("\(name).md", isDirectory: false)
        var text = "---\nname: \(name)\n"
        if !command.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            text += "description: \(command.description.replacingOccurrences(of: "\n", with: " "))\n"
        }
        text += "---\n\n" + command.template + "\n"
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    static func syncSQLiteCommands(to projectFolder: URL) {
        for command in AgentSlashCommandStore.load() where !command.builtIn {
            _ = try? write(command, projectFolder: projectFolder)
        }
    }
}

struct ProjectSlashCommandError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
