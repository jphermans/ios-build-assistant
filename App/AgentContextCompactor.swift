import Foundation

/// Context compaction for long tool runs, modelled on opencode's
/// `session/compaction.ts`: when the prompt nears the model's context window
/// minus a buffer (15%, at least 16k tokens), older assistant/tool turns are
/// replaced with a compact summary while the system prompt, the original task
/// and the most recent turns stay verbatim.
enum AgentContextCompactor {
    static let minimumFreeBuffer = 16_000

    struct Result {
        let messages: [AgentMessage]
        let compacted: Bool
        let removedCount: Int
        let summary: String
    }

    static func estimatedTokens(_ messages: [AgentMessage]) -> Int {
        var chars = 0
        var images = 0
        for message in messages {
            chars += message.content.count + 16
            for call in message.toolCalls {
                chars += call.name.count + call.arguments.count + 16
            }
            images += message.images.count
        }
        return chars / 4 + images * 765
    }

    /// Bytes-free budget kept free below the model's context window: 15%, at
    /// least 16k tokens.
    static func freeBuffer(contextWindow: Int) -> Int {
        max(minimumFreeBuffer, Int(Double(max(contextWindow, 1)) * 0.15))
    }

    static func shouldCompact(messages: [AgentMessage], contextWindow: Int) -> Bool {
        guard contextWindow > 0 else { return false }
        let limit = max(contextWindow - freeBuffer(contextWindow: contextWindow), 4_000)
        return estimatedTokens(messages) > limit
    }

    static func usagePercent(messages: [AgentMessage], contextWindow: Int) -> Int {
        guard contextWindow > 0 else { return 0 }
        return min(999, Int((Double(estimatedTokens(messages)) / Double(contextWindow) * 100).rounded()))
    }

    /// Compacts older non-system messages. `keepRecentTokens` defaults to 40%
    /// of the window (at least 6k). Returns the messages unchanged when there
    /// is nothing old enough to summarize.
    static func compact(messages: [AgentMessage], contextWindow: Int, keepRecentTokens: Int? = nil) -> Result {
        let systems = messages.filter { $0.role == .system }
        let others = messages.filter { $0.role != .system }
        let keepBudget = max(6_000, keepRecentTokens ?? Int(Double(max(contextWindow, 1)) * 0.4))
        guard others.count > 4 else {
            return Result(messages: messages, compacted: false, removedCount: 0, summary: "")
        }
        // Walk backwards collecting recent messages until the keep budget is reached.
        var splitIndex = others.count
        var accumulated = 0
        for index in stride(from: others.count - 1, through: 0, by: -1) {
            let message = others[index]
            let messageTokens = estimatedTokens([message])
            if accumulated + messageTokens > keepBudget && accumulated > 0 { break }
            accumulated += messageTokens
            splitIndex = index
            // Prefer a clean boundary at a user task/steering message.
            if message.role == .user && accumulated >= max(1_500, keepBudget / 4) {
                break
            }
        }
        // Never start the kept window with a tool result (its assistant tool-call
        // message would be gone); step back until it is not a tool message.
        while splitIndex > 0 && others[splitIndex].role == .tool {
            splitIndex -= 1
        }
        // Keep at least the original task and the last two turns.
        let minimumKept = min(others.count, 3)
        if others.count - splitIndex < minimumKept {
            splitIndex = max(0, others.count - minimumKept)
            while splitIndex > 0 && others[splitIndex].role == .tool { splitIndex -= 1 }
        }
        guard splitIndex > 0 else {
            return Result(messages: messages, compacted: false, removedCount: 0, summary: "")
        }
        let removed = Array(others[0..<splitIndex])
        let kept = Array(others[splitIndex...])
        let summaryText = summary(for: removed)
        let summaryMessage = AgentMessage(role: .user, content: summaryText)
        var rebuilt: [AgentMessage] = systems
        rebuilt.append(summaryMessage)
        rebuilt.append(contentsOf: kept)
        return Result(messages: rebuilt, compacted: true, removedCount: removed.count, summary: summaryText)
    }

    static func summary(for removed: [AgentMessage], maxChars: Int = 6_000) -> String {
        var lines: [String] = [
            "Context compacted: \(removed.count) earlier message\(removed.count == 1 ? "" : "s") were summarized to keep the conversation within the model's context window. Continue the task from this state; do not repeat finished work.",
            "",
            "Earlier work summary:",
        ]
        for message in removed {
            let role = message.role.rawValue
            if !message.toolCalls.isEmpty {
                let calls = message.toolCalls.map { call -> String in
                    let args = call.arguments.replacingOccurrences(of: "\n", with: " ")
                    return "\(call.name)(\(args.prefix(140)))"
                }.joined(separator: ", ")
                lines.append("- [\(role)] tool calls: \(calls)")
                if !message.content.isEmpty {
                    lines.append("  \(message.content.replacingOccurrences(of: "\n", with: " ").prefix(200))")
                }
            } else {
                let body = message.content
                    .replacingOccurrences(of: "\r\n", with: "\n")
                    .split(whereSeparator: { $0.isNewline })
                    .joined(separator: " ")
                lines.append("- [\(role)] \(body.prefix(260))")
            }
        }
        var result = lines.joined(separator: "\n")
        if result.count > maxChars {
            result = String(result.prefix(maxChars)) + "\n… summary truncated."
        }
        return result
    }
}
