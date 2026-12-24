import Foundation

/// Redacts credentials and secret-looking values from terminal transcripts,
/// agent output and build logs before they are shown, copied, exported or
/// saved to SQLite. The redactor is deliberately pattern-based and never
/// writes or prints the matched secret values.
enum SecretRedactor {
    static let replacement = "[REDACTED]"

    private static let patterns: [(pattern: String, template: String, options: NSRegularExpression.Options)] = [
        // PEM / OpenSSH / PKCS8 private key blocks (multiline).
        (#"(?s)"# + "-----BEGIN " + #"[A-Z0-9 ]*PRIVATE KEY-----.*?-----END "# + "[A-Z0-9 ]*PRIVATE KEY-----", replacement, []),
        (#"(?s)"# + "-----BEGIN " + #"OPENSSH PRIVATE KEY-----.*?-----END "# + "OPENSSH PRIVATE KEY-----", replacement, []),
        // HTTP Authorization headers, preserving the scheme word.
        (#"(?i)(authorization\s*[:=]\s*[""']?)(bearer|basic|token|digest)\s+[^\s""',;]+"#, "$1$2 [REDACTED]", []),
        (#"(?i)(authorization\s*[:=]\s*[""']?)(?!bearer\b|basic\b|token\b|digest\b)[^\s""',;]+"#, "$1[REDACTED]", []),
        // Common key/value assignments: api_key=..., token: "...", password=...
        (#"(?i)\b((?:[A-Z0-9]+_)?(?:API[_-]?KEY|APIKEY|ACCESS[_-]?TOKEN|REFRESH[_-]?TOKEN|AUTH[_-]?TOKEN|SESSION[_-]?TOKEN|GITHUB[_-]?TOKEN|GH[_-]?TOKEN|OPENAI[_-]?API[_-]?KEY|ANTHROPIC[_-]?API[_-]?KEY|PRIVATE[_-]?KEY|CLIENT[_-]?SECRET|SECRET|PASSWORD|PASSWD|TOKEN|BEARER))\b(\s*[:=]\s*)(["']?)[^\s""',;&]+(\3)"#, "$1$2$3[REDACTED]$4", []),
        // Common provider token prefixes.
        (#"\b(?:sk-proj-[A-Za-z0-9_-]{16,}|sk-ant-[A-Za-z0-9_-]{16,}|sk-[A-Za-z0-9_-]{16,}|gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|xox[baprs]-[A-Za-z0-9-]{10,}|AIza[0-9A-Za-z_-]{30,}|AKIA[0-9A-Z]{16}|ASIA[0-9A-Z]{16})\b"#, replacement, []),
        // JWTs (three base64url segments).
        (#"\beyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\b"#, replacement, []),
        // Credentials embedded in URLs: scheme://user:password@host
        (#"([a-zA-Z][a-zA-Z0-9+.-]*://)([^/\s:@]+):([^/\s@]+)@"#, "$1$2:[REDACTED]@", []),
        // curl -H authorization handled above; query parameters such as ?api_key=...
        (#"(?i)([?&](?:api[_-]?key|access[_-]?token|token|key|secret|password)=)[^&\s""']+"#, "$1[REDACTED]", []),
        // App Store Connect private key PEM marker variant (PKCS8 already matched).
        (#"(?s)BEGIN PRIVATE KEY[\s\S]*?END PRIVATE KEY"#, replacement, []),
        // Generic long hex/base64 secrets following "secret" words with spaces.
        (#"(?i)((?:secret|token|password|api key)\s+is\s+)[^\s""',;]+"#, "$1[REDACTED]", []),
    ]

    private static let compiled: [(regex: NSRegularExpression, template: String)] = patterns.compactMap { entry in
        guard let regex = try? NSRegularExpression(pattern: entry.pattern, options: entry.options) else { return nil }
        return (regex, entry.template)
    }

    /// Returns `text` with credentials replaced. Pass `extraSecrets` for known
    /// token/env values that should be scrubbed verbatim (longest first).
    static func redact(_ text: String, extraSecrets: [String] = []) -> String {
        guard !text.isEmpty else { return text }
        var result = text
        for (regex, template) in compiled {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = regex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: template)
        }
        let secrets = Set(extraSecrets.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
            .filter { $0.count >= 4 && $0 != replacement }
            .sorted { $0.count > $1.count }
        for secret in secrets {
            result = result.replacingOccurrences(of: secret, with: replacement)
        }
        return result
    }

    /// Redacts arbitrary text using the pattern rules plus every value in the
    /// protected SQLite tokens table. Token values are read only for matching
    /// and are never logged.
    static func redactAppText(_ text: String) -> String {
        redact(text, extraSecrets: SettingsDatabase.tokenValues())
    }

    /// Redacts a transcript event's text fields while preserving its identity,
    /// kind, timestamps, exit status and session metadata.
    static func redact(_ event: AgentTerminalEvent, extraSecrets: [String] = []) -> AgentTerminalEvent {
        AgentTerminalEvent(
            id: event.id,
            timestamp: event.timestamp,
            kind: event.kind,
            title: redact(event.title, extraSecrets: extraSecrets),
            command: event.command.map { redact($0, extraSecrets: extraSecrets) },
            detail: event.detail.map { redact($0, extraSecrets: extraSecrets) },
            output: event.output.map { redact($0, extraSecrets: extraSecrets) },
            exitCode: event.exitCode,
            duration: event.duration,
            sessionID: event.sessionID,
            folder: event.folder.map { redact($0, extraSecrets: extraSecrets) },
            isError: event.isError
        )
    }
}
