import Foundation
import AppKit

/// Structured questions the coding agent can ask the user mid-run through the
/// `ask_user` tool (inspired by opencode's question tool). The user picks an
/// option, several options, or types a free-form answer; dismissing returns nil.
struct AgentQuestionOption: Codable, Equatable {
    let label: String
    let description: String?

    init(label: String, description: String? = nil) {
        self.label = label
        self.description = description
    }
}

struct AgentQuestion: Codable, Equatable {
    let id: String
    let question: String
    let options: [AgentQuestionOption]
    let multiple: Bool
    let recommended: String?

    init(id: String = UUID().uuidString, question: String, options: [AgentQuestionOption] = [], multiple: Bool = false, recommended: String? = nil) {
        self.question = question
        self.options = options
        self.multiple = multiple
        self.recommended = recommended
        self.id = id
    }
}

struct AgentQuestionAnswer: Equatable {
    let questionId: String
    let question: String
    let answers: [String]
}

enum AgentQuestionTool {
    static let name = "ask_user"

    static let promptSection = """

    === ASK USER (OPTIONAL) ===
    When a requirement is genuinely ambiguous or a design decision would change the app (and you cannot resolve it from the project or sensible defaults), call `ask_user` with 1–3 concise questions. Each question may list options; put your recommended option first. Do not ask about things you can decide yourself, do not block on a question inside an autonomous queue, and never ask for secrets or credentials.
    """

    static func spec() -> AgentToolSpec {
        AgentToolSpec(
            name: name,
            description: "Ask the user 1–3 structured questions during the run (multiple choice and/or free text). Use only when a decision cannot be inferred from the project; put your recommended option first in the options list.",
            parameters: [
                "type": "object",
                "properties": [
                    "questions": [
                        "type": "array",
                        "description": "Questions to ask the user (1–3).",
                        "items": [
                            "type": "object",
                            "properties": [
                                "question": ["type": "string", "description": "The question text."],
                                "options": ["type": "array", "items": ["type": "string"], "description": "Optional answer choices; put the recommended one first."],
                                "multiple": ["type": "boolean", "description": "Allow selecting more than one option (optional)."],
                            ],
                            "required": ["question"],
                            "additionalProperties": false,
                        ],
                    ],
                ],
                "required": ["questions"],
                "additionalProperties": false,
            ]
        )
    }

    static func parseQuestions(from args: [String: Any]) -> [AgentQuestion] {
        guard let raw = args["questions"] as? [[String: Any]] else { return [] }
        return raw.prefix(3).enumerated().compactMap { index, item in
            guard let text = item["question"] as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            let options: [AgentQuestionOption] = {
                if let strings = item["options"] as? [String] {
                    return strings.compactMap { value in
                        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                        return trimmed.isEmpty ? nil : AgentQuestionOption(label: trimmed)
                    }
                }
                if let objects = item["options"] as? [[String: Any]] {
                    return objects.compactMap { value in
                        guard let label = (value["label"] as? String) ?? (value["text"] as? String), !label.isEmpty else { return nil }
                        return AgentQuestionOption(label: label, description: value["description"] as? String)
                    }
                }
                return []
            }()
            return AgentQuestion(id: "q\(index + 1)", question: text, options: options, multiple: (item["multiple"] as? Bool) ?? false)
        }
    }

    /// Formats answers for the model: `"Question"="Answer", ...`.
    static func format(questions: [AgentQuestion], answers: [AgentQuestionAnswer]) -> String {
        let parts = questions.enumerated().map { index, question -> String in
            let answer = index < answers.count ? answers[index].answers.joined(separator: ", ") : ""
            return "\"\(question.question)\"=\"\(answer.isEmpty ? "Unanswered" : answer)\""
        }
        return parts.joined(separator: ", ")
    }
}

/// Modal question dialog. Like the approval prompt it blocks the agent run
/// on the main thread until the user answers or skips.
@MainActor
enum AgentQuestionPrompt {
    private static var isPresenting = false

    static func request(_ questions: [AgentQuestion]) -> [AgentQuestionAnswer]? {
        guard !questions.isEmpty, !isPresenting else { return nil }
        isPresenting = true
        defer { isPresenting = false }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 360),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "The AI has a question"
        window.isReleasedWhenClosed = false
        window.center()

        let container = NSStackView()
        container.orientation = .vertical
        container.alignment = .leading
        container.spacing = 12
        container.edgeInsets = NSEdgeInsets(top: 18, left: 20, bottom: 18, right: 20)

        var selections: [String: [String: NSButton]] = [:]
        var freeTextFields: [String: NSTextField] = [:]

        for (index, question) in questions.enumerated() {
            let title = NSTextField(labelWithString: "\(index + 1). \(question.question)")
            title.font = .systemFont(ofSize: 14, weight: .semibold)
            title.maximumNumberOfLines = 0
            title.lineBreakMode = .byWordWrapping
            title.widthAnchor.constraint(equalToConstant: 500).isActive = true
            container.addArrangedSubview(title)

            if !question.options.isEmpty {
                var optionButtons: [String: NSButton] = [:]
                for (optionIndex, option) in question.options.enumerated() {
                    let radio = NSButton(radioButtonWithTitle: option.label, target: nil, action: nil)
                    if question.multiple {
                        radio.setButtonType(.switch)
                    }
                    let isRecommended = optionIndex == 0 || option.label.lowercased().contains("(recommended)")
                    radio.state = (question.multiple ? false : isRecommended) ? .on : .off
                    radio.toolTip = option.description
                    optionButtons[option.label] = radio
                    container.addArrangedSubview(radio)
                }
                selections[question.id] = optionButtons
            }

            let field = NSTextField()
            field.placeholderString = question.options.isEmpty ? "Type your answer…" : "Other (type your own answer)…"
            field.widthAnchor.constraint(equalToConstant: 500).isActive = true
            freeTextFields[question.id] = field
            container.addArrangedSubview(field)
        }

        let hint = NSTextField(labelWithString: "Pick an option or type your own answer. Skip leaves the question unanswered.")
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        container.addArrangedSubview(hint)

        let buttons = NSStackView()
        buttons.orientation = .horizontal
        buttons.spacing = 10
        let skip = NSButton(title: "Skip", target: nil, action: nil)
        let submit = NSButton(title: "Continue", target: nil, action: nil)
        submit.keyEquivalent = "\r"
        skip.keyEquivalent = "\u{1b}"
        buttons.addArrangedSubview(skip)
        buttons.addArrangedSubview(submit)
        container.addArrangedSubview(buttons)

        let content = NSView()
        content.addSubview(container)
        container.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            container.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            container.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            container.topAnchor.constraint(equalTo: content.topAnchor),
            container.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            content.widthAnchor.constraint(equalToConstant: 540),
        ])
        window.contentView = content

        var response: NSApplication.ModalResponse = .cancel
        let submitBox = ButtonBox { response = .OK; NSApp.stopModal() }
        let skipBox = ButtonBox { response = .cancel; NSApp.stopModal() }
        submit.target = submitBox
        submit.action = #selector(ButtonBox.fire)
        skip.target = skipBox
        skip.action = #selector(ButtonBox.fire)

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        response = NSApp.runModal(for: window)
        window.orderOut(nil)

        guard response == .OK else { return nil }
        var answers: [AgentQuestionAnswer] = []
        for question in questions {
            var picked: [String] = []
            if let buttons = selections[question.id] {
                let ordered = question.options.map(\.label)
                for label in ordered {
                    if buttons[label]?.state == .on { picked.append(label) }
                }
            }
            if let free = freeTextFields[question.id]?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines), !free.isEmpty {
                picked.append(free)
            }
            answers.append(AgentQuestionAnswer(questionId: question.id, question: question.question, answers: picked))
        }
        return answers
    }

    private final class ButtonBox: NSObject {
        let action: () -> Void
        init(_ action: @escaping () -> Void) { self.action = action }
        @objc func fire() { action() }
    }
}
