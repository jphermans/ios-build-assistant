import Foundation

struct AgentSkill: Identifiable, Equatable, Codable {
    let id: String
    var name: String
    var description: String
    var instructions: String
    var enabled: Bool
    var builtIn: Bool
}

enum SkillsStoreError: LocalizedError {
    case invalidID(String)
    case invalidMarkdown(String)
    case unreadable(String)
    case storage(String)
    case protectedSkill(String)

    var errorDescription: String? {
        switch self {
        case .invalidID(let id):
            return "Invalid skill id: \(id). Use lowercase letters, numbers and hyphens."
        case .invalidMarkdown(let detail):
            return "The skill file could not be used: \(detail)"
        case .unreadable(let detail):
            return "The skill file could not be read: \(detail)"
        case .storage(let detail):
            return "The skill could not be saved in the settings database: \(detail)"
        case .protectedSkill(let name):
            return "\(name) is a protected built-in skill and can never be deleted. Disable or edit it instead."
        }
    }
}

/// Reusable Agent Skills stored in the `skills` table of the settings SQLite
/// database (`~/Library/Application Support/iOS Build Assistant/settings.sqlite3`).
/// Markdown with YAML frontmatter is still accepted for editing/importing, and
/// legacy `Skills/<id>/SKILL.md` files are imported into SQLite and removed.
/// Enabled skills (and skills invoked as `/skill-id` in the app prompt) are
/// injected into the coding agent's system prompt during Create with AI.
struct SkillsStore {
    static let outputDirectoryName = "iOS Build Assistant"
    static let skillsFolderName = "Skills"
    static let skillFileName = "SKILL.md"
    static let seededDefaultsKey = "skills.seededBuiltIns.v1"

    let directory: URL

    init(directory: URL = SkillsStore.defaultDirectory) {
        self.directory = directory.standardizedFileURL
    }

    static var defaultDirectory: URL {
        if let override = ProcessInfo.processInfo.environment["IOSBA_SKILLS_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        // Command-line tests use a throwaway legacy folder and never touch the
        // user's Application Support.
        if Bundle.main.bundleIdentifier == nil {
            return FileManager.default.temporaryDirectory.appendingPathComponent("iosba-skills-tests-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent(outputDirectoryName, isDirectory: true)
            .appendingPathComponent(skillsFolderName, isDirectory: true)
    }

    // MARK: - Built-in starter skills

    struct BuiltInSkill {
        let id: String
        let name: String
        let description: String
        let instructions: String
        let enabled: Bool
        /// Protected built-ins can never be deleted and are restored
        /// automatically whenever their row is missing.
        let protected: Bool
    }

    static let builtIns: [BuiltInSkill] = [
        BuiltInSkill(
            id: "iphone-duo-adaptive-layout",
            name: "iPhone Duo & Adaptive Layout",
            description: "Foldable, resizable and Split View safe SwiftUI layouts for iPhone Duo.",
            instructions: """
            - Design every screen for iPhone Duo (Apple's foldable iPhone) and all adaptive sizes: compact outer display (~466×678 pt) and large inner display (~669×951 pt), plus iPad Split View and rotation.
            - Never use hard-coded screen widths or heights, UIScreen.main.bounds or fixed frames that assume one device size. Let views fill the available space with flexible VStack/HStack/ZStack/Grid/LazyVGrid layouts.
            - Use @Environment(\\.horizontalSizeClass), GeometryReader/onGeometryChange, containerRelativeFrame, ViewThatFits and size-class-driven layout to switch between a compact single column and a regular multi-column arrangement. Do not simply stretch a phone layout.
            - Respect safe areas, the keyboard and reserved hinge/crease regions: keep controls out of the fold and under system bars; use safeAreaInset(edge:) for custom bars and only ignore safe areas for backgrounds.
            - Keep state in @State, @Binding or @Observable above the layout and use stable identifiers so folding, unfolding, resizing, tabletop/flex poses, Split View and rotation preserve continuity and do not reset user input or navigation.
            - Use adaptive navigation: NavigationStack on compact widths and NavigationSplitView with a real detail/sidebar layout on regular widths. Make tap targets at least 44 pt and ensure Dynamic Type text never clips.
            """,
            enabled: true,
            protected: true
        ),
        BuiltInSkill(
            id: "accessibility-voiceover",
            name: "Accessibility & VoiceOver",
            description: "VoiceOver labels, Dynamic Type, contrast and Reduce Motion for every control.",
            instructions: """
            - Give every interactive control (buttons, toggles, pickers, sliders, custom cards) a clear accessibilityLabel and, where useful, an accessibilityHint or accessibilityValue. Combine decorative subviews with .accessibilityElement(children: .combine) and hide purely decorative images with .accessibilityHidden(true).
            - Never rely on colour alone to convey state: pair colours with text, SF Symbols, shapes or values. Keep text contrast high in both light and dark mode.
            - Support Dynamic Type with semantic fonts (.body, .headline, .title) and never truncate essential text at large sizes; use multiline text and flexible layouts. Keep tap targets at least 44×44 pt.
            - Respect accessibilityReduceMotion: guard rotation, pulsing or other continuous animations with @Environment(\\.accessibilityReduceMotion). Avoid flashing content and auto-advancing carousels.
            - Make forms and lists navigable in a logical VoiceOver order; use .accessibilityAction and accessibilitySortPriority where a custom control needs them. Provide ContentUnavailableView readable empty states and announce important state changes with AccessibilityNotification.Announcement.
            """,
            enabled: true,
            protected: false
        ),
        BuiltInSkill(
            id: "swiftdata-persistence",
            name: "SwiftData Persistence",
            description: "Local SwiftData models, queries and containers for iOS 18 SwiftUI.",
            instructions: """
            - Use SwiftData for local persistence: define @Model final classes in Models/ with stored properties and relationships; keep models lightweight and value types (enums/structs) Codable or raw-representable.
            - Attach the container at the root view with .modelContainer(for: [YourModel.self]) on ContentView (the app entry point cannot be edited). Use @Environment(\\.modelContext), @Query with sort/filter descriptors and modelContext.insert/delete/save appropriately.
            - Always autosave or save after mutations; handle empty, loading and error states. Use try? only where failure is harmless; surface save failures in the UI rather than crashing.
            - Use @Query results directly in views and small helper methods on models or an @Observable coordinator; preview with an in-memory ModelConfiguration(isStoredInMemoryOnly: true). Keep #Preview working and avoid crashes when the container has no data yet.
            """,
            enabled: false,
            protected: false
        ),
        BuiltInSkill(
            id: "ipad-layout",
            name: "iPad Layout",
            description: "Design and implement responsive, native-feeling iPad layouts. Use for multi-column navigation, Split View/Slide Over/Stage Manager adaptation, safe areas, trackpad/pointer hover states, and hardware keyboard shortcuts.",
            instructions: """
            # iPad Layout Guidelines

            Build iPad interfaces as purpose-built canvases, not stretched iPhone screens.

            ## 1. Adaptive Layout & Size Classes
            - Respond to horizontal size classes (`regular` vs. `compact`) instead of hardcoding pixel dimensions.
            - Use multi-column layouts in `regular` width (two-column sidebar + detail, or three-column sidebar + list + detail) and collapse cleanly into stacked/compact flows in `compact` width.
            - Support all iPad screen sizes (Mini, 11", 13") and both orientations by redistributing density rather than scaling.

            ## 2. Multitasking & Windowing
            - Verify usability across Split View ratios (1/3, 1/2, 2/3), Slide Over overlays, and Stage Manager resizable windows.
            - Preserve scroll position, drafts, and selection state when window bounds change.

            ## 3. Safe Areas, Bars & Spacing
            - Respect safe areas dynamically (including landscape/portrait inset shifts and models without a home indicator); never hardcode notch/indicator padding.
            - Keep primary actions reachable with touch while avoiding cramped edge clusters near system gestures.

            ## 4. Pointer, Trackpad & Keyboard Ergonomics
            - Provide subtle hover feedback and clear focus rings for pointer/trackpad users.
            - Wire common `Cmd` shortcuts and drag-and-drop targets across panes where appropriate.

            ## 5. Verification Checklist
            - [ ] Tested in both portrait and landscape
            - [ ] Tested at narrow (`compact`) and wide (`regular`) widths
            - [ ] No clipped controls, overlapping bars, or single-column "stretched phone" walls on 13" screens
            """,
            enabled: true,
            protected: true
        ),
        BuiltInSkill(
            id: "swift-swiftui-standards",
            name: "Swift & SwiftUI Architecture",
            description: "Enforces modern Swift concurrency, @Observable state management, clean MV/Store architecture, NavigationStack routing, and crash-free SwiftUI best practices.",
            instructions: """
            # Swift & SwiftUI Architecture Standards

            Follow these strict engineering and UI standards when creating, editing, or fixing any Swift / SwiftUI app:

            ## 1. Modern State & Data Flow
            - **Use `@Observable` (`Observation` framework):** Prefer `@Observable final class` for stores and models instead of legacy `ObservableObject`, `@Published`, or `@StateObject`.
            - **View Ownership:**
              - Use `@State` when the view creates and owns an `@Observable` instance.
              - Use `@Bindable` when passing an `@Observable` object down to child views that need `$property` bindings.
              - Use plain properties or `let` when a view only reads data from an `@Observable` store.
            - **Single Source of Truth:** Never duplicate mutable state across multiple `@State` variables when it can be derived via computed properties.

            ## 2. Swift Concurrency & Safety
            - **MainActor UI Safety:** Annotate `@Observable` view stores and UI-facing managers with `@MainActor`.
            - **Structured Concurrency:** Use SwiftUI's `.task` and `.task(id:)` modifiers for async loading so tasks cancel automatically when the view disappears. Avoid unstructured `Task.detached` unless explicitly required.
            - **Zero Force Unwraps:** Never use `!` (force unwrap), `try!`, or `as!` on external data, URLs, JSON decoding, or user input. Always use `guard let`, `if let`, optional chaining, or proper `do / catch` error handling.

            ## 3. Navigation & View Composition
            - **Modern Navigation:** Always use `NavigationStack` (with type-safe `navigationDestination(for:)` where appropriate) instead of deprecated `NavigationView`.
            - **Small, Focused Views:** Keep views modular and readable. Extract reusable cards, rows, badges, and sections into `Components/` and screen-level views into `Views/`.
            - **System Components First:** Prefer native SwiftUI controls (`ContentUnavailableView`, `List`, `Form`, `Section`, `Sheet`, `ConfirmationDialog`, `.searchable`, `SF Symbols`) over fragile custom gesture hacks.
            - **Adaptive Layout:** Never hardcode `UIScreen.main.bounds`. Use `ViewThatFits`, `Layout`, `@Environment(\\.horizontalSizeClass)`, and flexible frames (`maxWidth: .infinity`) so layouts adapt cleanly across iPhone, iPhone Duo, and iPad.

            ## 4. Complete, Compilable Code Only
            - **No Placeholders:** Never leave `// TODO`, `fatalError("Not implemented")`, or empty button actions. Every visible button, toggle, filter, and navigation link must work end-to-end.
            - **Realistic Sample Data:** Include rich, realistic initial/sample data in `Models/` or `Store/` so the app looks complete and interactive immediately on launch.
            - **Verify Imports:** Explicitly `import SwiftUI` (and `Observation`, `Foundation`, or required Apple frameworks) in every file that uses them.
            """,
            enabled: true,
            protected: true
        ),
        BuiltInSkill(
            id: "ios-localization",
            name: "iOS Localization",
            description: "Enforces strict multi-language localization rules, String Catalog management, and in-app language switching for SwiftUI iOS apps. Always active whenever creating or modifying UI views, user-facing text, alerts, or onboarding screens.",
            instructions: """
            # System Standard: Mandatory Multi-Language Localization

            Save and enforce the following rules as a permanent, always-on project standard for every screen, component, and feature built in this iOS app.

            ## 1. Active Supported Languages (10 Locales)

            Every user-facing text string in the app must be localized in `Localizable.xcstrings` across these exact 10 languages:
            - `en` (English — Base / Fallback)
            - `nl` (Nederlands)
            - `fr` (Français)
            - `de` (Deutsch)
            - `es` (Español)
            - `it` (Italiano)
            - `pt-PT` (Português)
            - `zh-Hans` (简体中文)
            - `ja` (日本語)
            - `ar` (العربية — Requires Right-to-Left layout support)

            ## 2. Mandatory Development Rules

            1. **No Hardcoded Strings:** Never put raw user-facing text directly inside SwiftUI `Text`, `Button`, `Label`, `TextField`, `Alert`, or `navigationTitle` views. Always use localization keys and update `Localizable.xcstrings` immediately.
            2. **Translate All 10 Languages Immediately:** Whenever a new UI key is added, populate natural, accurate translations for all 10 languages in `Localizable.xcstrings` during the same step. Never leave keys untranslated.
            3. **In-App Language Switching:** Maintain a `LanguageManager` backed by `@AppStorage("selectedLanguage")` that updates `.environment(\\.locale, ...)` and `.environment(\\.layoutDirection, ...)` dynamically at the root view so users can switch languages via the in-app dropdown without restarting.
            4. **Layout & RTL Safety:** Allow text containers to expand flexibly for longer translations (German/Dutch) without truncation, and always use `.leading` and `.trailing` alignment instead of `.left` and `.right` to support Arabic RTL.
            5. **Do Not Translate:** Keep debug logs, API keys, analytics event names, and SF Symbol names in English.

            ## 3. Pre-Completion Check

            Before finishing any task that creates or modifies UI:
            - Confirm all new user-facing strings are added to `Localizable.xcstrings`.
            - Confirm all 10 language translations are complete and placeholders (e.g., `%@`, `%lld`) match across all languages.

            Acknowledge that this localization standard is now active for the entire project.
            """,
            enabled: true,
            protected: true
        )
    ]

    /// Built-in skills that can never be deleted. Their SQLite row is recreated
    /// automatically whenever it is missing, so they are always present after a
    /// fresh install and after upgrading an existing installation.
    static func isProtectedBuiltIn(id: String) -> Bool {
        builtIns.contains { $0.id == id && $0.protected }
    }

    static var protectedBuiltIns: [BuiltInSkill] {
        builtIns.filter(\.protected)
    }

    /// Tools-free DeepSeek working habits adapted from the deepseek-stack
    /// skill pack (aicodeking/deepseek-stack) for iOS Build Assistant's
    /// single-response SwiftUI generation workflow. Only injected when the
    /// selected provider/model is DeepSeek. Unlike iPad Layout these are normal
    /// deletable built-ins; a dedicated one-time seed marker brings them back on
    /// a fresh first run/install without resurrecting ones deleted in the same
    /// installation.
    static let deepSeekSeededDefaultsKey = "skills.seededDeepSeekStack.v1"

    static let deepSeekBuiltIns: [BuiltInSkill] = [
        BuiltInSkill(
            id: "ds-mode",
            name: "DeepSeek Mode",
            description: "Always-on DeepSeek working style for iOS Build Assistant: restate and plan inside <plan>, work in small verified SwiftUI steps, keep context lean, and make no claims you cannot support.",
            instructions: """
            # DeepSeek working mode (iOS Build Assistant)
            Apply this on every Create with AI, Edit with AI and Fix with AI request. It keeps the loop tight and the output honest inside this app's single-response Swift file-block workflow.

            ## Before you write code
            1. Restate the task in one line in the <plan>: the goal and the smallest complete change that meets it. Do not wait for approval or ask questions; produce the files.
            2. Read the context you were given: the app idea, attached reference image, reference binary analysis, existing Swift sources, permission and capability notes, active skills and agent memory. Do not claim to have read files or run commands that were not provided.
            3. For work with more than one screen, model or file, write a short numbered plan in <plan>. Each step gets an action and a check the user can see or do. Do not write PLAN.md or any file outside the Swift scaffold.

            ## While you work
            - Make the smallest complete set of Swift files that solves the problem. Delete dead code before adding. Do not add layers, options or helpers that nothing needs yet.
            - In Edit with AI keep the existing app's concept, screens and behavior intact and return only files that change. In Fix with AI change only what the compiler errors require.
            - Make one concern per file and put state in its owner: models in Models/, reusable views in Components/, screens in Views/, observable state in Store/. Use @State, @Binding and @Observable instead of scattered globals.
            - Fix the root cause, not the symptom. If the same error remains after two changes, stop repeating variations and reconsider the shared assumption.
            - Proceed on reversible choices without asking. Never leave TODO placeholders or dead buttons; make a reasonable decision and state the assumption briefly in <plan>.

            ## Keep context lean
            - Prefer focused types and views over duplicating large code blocks. Do not repeat unchanged files in Edit with AI or Fix with AI.
            - Keep summaries in <plan>, not in comments or a long essay. Return only the <plan> checklist and complete ===FILE: path=== blocks.

            ## Before you say done
            - Do not claim that you built, compiled, tested or ran the app; the app itself runs swiftc -parse, XcodeGen and xcodebuild after your response. State what you implemented and any assumption or blocker in <plan>.
            - Label unknowns as assumptions instead of inventing facts.
            - Check that every control has working behavior, realistic sample data, accessibility labels and adaptive layout. No static screenshot mockups.

            ## Comments in code
            Write a comment only to explain a reason the code cannot show. Delete comments that narrate what the next line does. Apply ds-unslop to comments, copy and plan text when it is enabled.
            """,
            enabled: true,
            protected: false
        ),
        BuiltInSkill(
            id: "ds-principles",
            name: "DeepSeek Engineering Principles",
            description: "Compact engineering principles for SwiftUI apps, each with a trigger: data shape first, subtract before adding, guards at boundaries, root causes, evidence before claims and Swift-native types.",
            instructions: """
            # Engineering principles for SwiftUI apps
            If a trigger matches, apply the rule. Mention a principle in <plan> only when it changed a decision.

            ## Design
            1. **Subtract, then add little.** Remove dead code and stale checks first, then make the shortest diff that works. No abstraction with one user. Apply when sizing a change or tempted to add a layer.
            2. **Data shape first.** Choose the core model types and state structures before views and logic. Apply before writing new logic.
            3. **Model the domain.** Put states in one enum, struct or lookup table, not scattered booleans. Apply when views branch a lot or repeat a shape across files.
            4. **Redesign for the new need.** Fit a new requirement as if it existed from day one. Apply when an addition strains the design.
            5. **Low reader load.** Inline one-caller wrappers and shrink mutable scope. Apply when code is hard to trace.
            6. **Guards at boundaries.** Validate user input, decoded data, URLs and external values where they enter; trust typed values inside. Apply when adding validation or error handling.
            7. **Idempotent steps.** Re-running an action reaches the same state. Apply to persistence, retries, toggles and save/reset flows.
            8. **One owner per state.** Keep each piece of state in one @Observable store, @State or @Binding instead of shared writers. Apply when multiple views mutate the same data.
            9. **Migrate, then delete.** Replace old APIs and remove old helpers in the same change. No shims. Apply when refactoring.
            10. **Compare options.** For an unprecedented design, sketch two or three approaches in your head or <plan>; pick fewer, polished features. Apply to novel architecture, UX or scope choices.

            ## Debugging and verification
            11. **Fix root causes.** Fix where state first went wrong; a guard only handles legitimate states. Apply when debugging.
            12. **Attack the premise.** After two failed fixes sharing an assumption, write the assumption in <plan> and choose a different approach. Apply before a third attempt.
            13. **Use the evidence you have.** In Fix with AI use the compiler diagnostics supplied; never claim a build or test you did not run. Apply before saying something works.
            14. **Verifiable units.** Split work into small files and views that each have an obvious behavior check. Apply to larger features.
            15. **Test behavior mentally.** Check the visible behavior and edge cases a user would observe, so views survive refactors. Apply when building interactions.
            16. **Explain the number.** Do not invent timings, counts or performance claims; derive them from the code or omit them. Apply to benchmarks and metrics.
            17. **Reuse the scaffold.** Build on the existing app helpers and patterns instead of adding tooling or duplicate wrappers. Apply to repeated work.

            ## Process
            18. **Guard the context.** Return summaries, not dumps of unchanged files. Apply when edits or context are large.
            19. **Do not block on the human.** Proceed on reversible work and show the result in the plan; the user cannot answer during a request. Apply when tempted to ask "should I?".
            20. **Encode repeated lessons.** When a mistake comes up twice, keep the correct rule in a model type, validation or reusable component. Apply when a pattern recurs.
            21. **Comments explain why.** Keep a comment only for a reason the code cannot show; delete narration and dead code. Apply when writing or reviewing code.

            ## Types (Swift)
            - Make illegal states unrepresentable with enums and structs, not optional-field bags.
            - Decode external data once at a boundary into a named Codable type; trust it inside.
            - Prefer struct and enum for models; use final class with @Observable only for shared state. Use exhaustive switch over enums and avoid force unwraps or unvalidated casts.
            """,
            enabled: true,
            protected: false
        ),
        BuiltInSkill(
            id: "ds-design",
            name: "DeepSeek Design Direction",
            description: "Build SwiftUI screens with a clear visual direction instead of the generic AI look: direction note, color/type/spacing tokens, all states, accessibility floor and banned defaults.",
            instructions: """
            # Design direction (iOS SwiftUI)
            Build a UI that does not look like the default output for any similar prompt. Use this when you create an app screen, view or component, or restyle one that looks templated. The user's brief, attached reference image or existing app identity wins over every rule here.

            ## Steps
            1. Read the brief, existing sources and reference image. Find the subject, audience, primary action, existing brand and available SF Symbols and colors. If the brief is vague, write a one-line interpretation in <plan> and continue.
            2. Write a direction note of five lines or fewer in <plan> before the file list: purpose, audience, tone, the one memorable thing, and the mode (persuade, operate or read). Take it from the subject's own world, not the usual look of its category.
            3. Define design tokens before components:
               - Type: a clear SwiftUI semantic hierarchy (largeTitle/title/headline/body/caption), deliberate weight and design choices, lines that stay readable with Dynamic Type, and no unbundled custom fonts. The app cannot download fonts or package external assets.
               - Color: 4-6 named Color tokens in Assets or Swift (background, surface, accent, text primary/secondary and status colors). Use one dominant color for large areas and one sharp accent for actions only; support light and dark mode with accessible contrast.
               - Spacing and shape: a 4 pt or 8 pt spacing rhythm, one or two corner radii and one shadow or material style or none.
            4. Ask: "Would I make this plan for any similar prompt?" Change each part where the answer is yes.
            5. Lay out screens with intent. Choose a density: airy for persuading, compact for tools. Use grouping, scale contrast or asymmetry where it serves the content. Use real copy and plausible sample data, never lorem ipsum or generic "Unlock your potential".
            6. Use motion only where it does a job: one coordinated transition or reveal plus feedback on actions, respecting accessibilityReduceMotion.
            7. Build every needed state: empty, loading, error, disabled, long content, selection and success. Give every control real working behavior and persistence where appropriate; no dead buttons or static screenshot mockups.
            8. Meet the accessibility floor: contrast at least 4.5:1, VoiceOver labels and traits, 44 pt touch targets, labeled fields, Dynamic Type without clipping and reduced motion respected.
            9. The request cannot take screenshots or run the app. Self-check the SwiftUI code against the direction note, banned defaults and adaptive checklist (compact iPhone, iPhone Duo outer/inner, iPad multi-column, dark and light). Fix problems before returning the files and do not claim visual checks you did not perform.

            ## Banned defaults
            Use one of these only if the brief asks for it:
            - Purple-blue gradients and decorative gradient washes.
            - A default system font with no typographic intent. SwiftUI system fonts are expected on iOS; earn them with deliberate weight, design and size scale instead of loading unbundled fonts.
            - Emoji used as icons. Use one consistent SF Symbols set.
            - A centered hero with three identical cards below it.
            - Glassmorphism or glow on every surface.
            - Gray text on gray with low contrast.
            - Stock copy such as "Unlock your potential" or "Seamless".
            - All-caps eyebrow labels above every heading.
            - The same radius and soft shadow on every card.

            ## Stop when
            - The direction note and tokens exist in the plan and the code uses the tokens.
            - All needed states are built and the accessibility floor is met.
            - No banned default is used and the one memorable thing is visible in the layout.

            ## Rules
            - When the brief, reference image or existing app specifies a font, color or style, use it, even if it is on the banned list.
            - A refinement keeps the identity of the UI; a redesign keeps its content and function.
            - Use SwiftUI, Foundation, Observation and SF Symbols only. Do not add third-party packages, external images or network assets.
            """,
            enabled: true,
            protected: false
        ),
        BuiltInSkill(
            id: "ds-unslop",
            name: "DeepSeek Unslop",
            description: "Remove AI writing tells from code comments, in-app copy, accessibility labels and plan text; write plain, specific English and keep the meaning.",
            instructions: """
            # Unslop (code comments, in-app copy and plan text)
            Write clean as you draft, then scan for these tells and rewrite. Keep the meaning and tone. Apply to code comments, user-visible strings, accessibility labels and <plan> text. Do not rename Swift types, properties or API identifiers.

            ## Tells to remove

            Words
            - Inflated vocabulary: delve, crucial, pivotal, robust, seamless, leverage, utilize, showcase, underscore, tapestry, landscape, testament, vibrant, intricate. Use the plain word.
            - "Serves as", "stands as", "boasts". Say "is" or "has".
            - Abstract metaphor nouns: paradigm, north star, flywheel, substrate, bedrock. Name the concrete thing.
            - Adverbs that prop up weak verbs: "significantly improves". Give the number or a stronger verb.

            Sentences
            - "Not just X, but Y." State Y.
            - Forced groups of three. Use the real count.
            - Trailing "-ing" clauses: "ensuring reliability", "highlighting the need". Delete them or make a real claim.
            - Vague sources: "experts say", "many believe". Name the source or cut it.
            - Filler: "in order to", "it is important to note that", "due to the fact that".
            - Stacked hedges: "could potentially". Pick one qualifier or none.
            - Passive voice that hides the actor. Name who does it.
            - Feelings instead of mechanisms. If a sentence fits any app's docs unchanged, cut it.
            - Generic endings: "the future looks bright". End on a fact or the next step.
            - Over-compressed fragments, arrows and symbol shorthand. Write full sentences with articles and verbs.

            Formatting
            - Em dashes. Use a period or a comma.
            - Colons used as mid-sentence connectors. Keep colons before lists.
            - Bold on every term, and "**Label:** label restated" bullets.
            - Title Case Headings. Use sentence case.
            - Decorative emojis and curly quotes.

            Code comments and UI copy
            - Comments that narrate the next line, banner comments and commented-out code. Delete them.
            - Keep only comments that explain a reason the code cannot show.
            - Labels and messages specific to this app: say what the control does and what happened, not "Something went wrong" or "Welcome to your dashboard".
            - No placeholder or lorem ipsum copy in shipped screens; use plausible sample data.
            - Accessibility labels describe the action or value for VoiceOver, not decoration.

            ## Rewrite procedure
            1. Name the reader and what they need to do or know after reading.
            2. Delete every sentence that does not serve that need.
            3. Replace synonyms for one thing with a single name. Use the real type, view or label name.
            4. Split sentences that carry two ideas. Vary sentence length.
            5. Put conditions before instructions.
            6. Make every "it" and "this" point at one clear noun.
            7. Replace vague claims with a number, a concrete example or a testable behavior.
            8. Reread once for the tells. A stiff sentence that follows every rule still needs a fix.

            ## Example
            Before: "This robust tool serves as a powerful way to seamlessly streamline your workflow, ensuring efficiency."
            After: "`sync.sh` copies changed files to the server in about two seconds."
            """,
            enabled: false,
            protected: false
        )
    ]

    static let deepSeekOnlySkillIDs: Set<String> = Set(deepSeekBuiltIns.map(\.id))

    static func isDeepSeekOnlySkill(id: String) -> Bool {
        deepSeekOnlySkillIDs.contains(id)
    }

    /// DeepSeek-only built-ins apply when the DeepSeek provider is selected or
    /// the chosen model ID names a DeepSeek model on a gateway/custom endpoint.
    static func isDeepSeekModel(provider: AIProviderKind?, modelID: String?) -> Bool {
        if let modelID = modelID?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !modelID.isEmpty,
           modelID.contains("deepseek") {
            return true
        }
        return provider == .deepSeek
    }

    static func filterSkillsForModel(_ skills: [AgentSkill], provider: AIProviderKind?, modelID: String?) -> [AgentSkill] {
        guard provider != nil || modelID != nil else { return skills }
        guard isDeepSeekModel(provider: provider, modelID: modelID) else {
            return skills.filter { !isDeepSeekOnlySkill(id: $0.id) }
        }
        return skills
    }

    /// Seeds the DeepSeek pack once per installation. A fresh first run (new
    /// database) seeds them again after deletion; deleting one in an existing
    /// installation is remembered by the dedicated marker.
    func seedDeepSeekBuiltInsIfNeeded() {
        guard !SettingsDatabase.bool(forKey: Self.deepSeekSeededDefaultsKey) else { return }
        SettingsDatabase.set(true, forKey: Self.deepSeekSeededDefaultsKey)
        for builtIn in Self.deepSeekBuiltIns where !SettingsDatabase.skillExists(id: builtIn.id) {
            _ = SettingsDatabase.saveSkill(
                id: builtIn.id,
                name: builtIn.name,
                description: builtIn.description,
                instructions: builtIn.instructions,
                enabled: builtIn.enabled,
                builtIn: true
            )
        }
    }

    // MARK: - Reading and writing skills (SQLite skills table)

    /// Imports any legacy Skills/<id>/SKILL.md files into the SQLite skills
    /// table and removes the old folder after every valid file is stored.
    private func migrateLegacySkillsIfNeeded() {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]), !entries.isEmpty else { return }
        var allImported = true
        for entry in entries {
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: entry.path, isDirectory: &isDirectory), isDirectory.boolValue else { continue }
            let id = entry.lastPathComponent
            let url = entry.appendingPathComponent(Self.skillFileName)
            guard let markdown = try? String(contentsOf: url, encoding: .utf8),
                  let skill = try? Self.parseSkillMarkdown(markdown, id: id),
                  Self.isValidID(skill.id) else {
                allImported = false
                continue
            }
            let saved = SettingsDatabase.saveSkill(id: skill.id, name: skill.name, description: skill.description, instructions: skill.instructions, enabled: skill.enabled, builtIn: skill.builtIn || Self.isProtectedBuiltIn(id: skill.id))
            if !saved { allImported = false }
        }
        if allImported {
            try? fm.removeItem(at: directory)
        }
    }

    /// Ensures every protected built-in skill exists in SQLite. Called on every
    /// load/seed (regardless of the one-time seeding marker), so the skill is
    /// present after a fresh install, after upgrading an existing installation
    /// and if its row was ever removed from the database.
    private func ensureProtectedBuiltInsIfMissing() {
        for builtIn in Self.builtIns where builtIn.protected && !SettingsDatabase.skillExists(id: builtIn.id) {
            _ = SettingsDatabase.saveSkill(
                id: builtIn.id,
                name: builtIn.name,
                description: builtIn.description,
                instructions: builtIn.instructions,
                enabled: builtIn.enabled,
                builtIn: true
            )
        }
    }

    /// Ensures the built-in starter skills exist on first launch and that
    /// protected built-ins (iPad Layout) are always present. The seeding
    /// marker means deleting or editing a non-protected built-in skill is
    /// remembered; protected built-ins can never be deleted and are recreated
    /// whenever missing.
    func seedBuiltInsIfNeeded() {
        migrateLegacySkillsIfNeeded()
        ensureProtectedBuiltInsIfMissing()
        seedDeepSeekBuiltInsIfNeeded()
        guard !SettingsDatabase.bool(forKey: Self.seededDefaultsKey) else { return }
        SettingsDatabase.set(true, forKey: Self.seededDefaultsKey)
        for builtIn in Self.builtIns where !SettingsDatabase.skillExists(id: builtIn.id) {
            _ = SettingsDatabase.saveSkill(id: builtIn.id, name: builtIn.name, description: builtIn.description, instructions: builtIn.instructions, enabled: builtIn.enabled, builtIn: true)
        }
    }

    /// Explicitly reinstalls any missing built-in skills (core and DeepSeek
    /// packs) without overwriting existing or edited rows. Returns the number of
    /// skills restored. Used by the Skills settings “Reinstall Built-ins” button.
    @discardableResult
    func restoreMissingBuiltIns() -> Int {
        migrateLegacySkillsIfNeeded()
        var restored = 0
        for builtIn in Self.builtIns + Self.deepSeekBuiltIns where !SettingsDatabase.skillExists(id: builtIn.id) {
            if SettingsDatabase.saveSkill(
                id: builtIn.id,
                name: builtIn.name,
                description: builtIn.description,
                instructions: builtIn.instructions,
                enabled: builtIn.enabled,
                builtIn: true
            ) {
                restored += 1
            }
        }
        SettingsDatabase.set(true, forKey: Self.seededDefaultsKey)
        SettingsDatabase.set(true, forKey: Self.deepSeekSeededDefaultsKey)
        return restored
    }

    func load(seedDefaultsIfNeeded: Bool = true) -> [AgentSkill] {
        if seedDefaultsIfNeeded {
            seedBuiltInsIfNeeded()
        }
        return allSkills()
    }

    /// Reads every valid skill from the SQLite skills table without seeding.
    func allSkills() -> [AgentSkill] {
        migrateLegacySkillsIfNeeded()
        ensureProtectedBuiltInsIfMissing()
        return SettingsDatabase.allSkills().map { row in
            AgentSkill(id: row.id, name: row.name, description: row.description, instructions: row.instructions, enabled: row.enabled, builtIn: row.builtIn || Self.isProtectedBuiltIn(id: row.id))
        }
    }

    func skill(id: String) -> AgentSkill? {
        allSkills().first(where: { $0.id == id })
    }

    /// Legacy on-disk location (kept only for migrating old SKILL.md folders).
    func fileURL(for id: String) -> URL {
        directory.appendingPathComponent(id, isDirectory: true).appendingPathComponent(Self.skillFileName)
    }

    @discardableResult
    func save(_ skill: AgentSkill) throws -> AgentSkill {
        var prepared = skill
        prepared.name = skill.name.trimmingCharacters(in: .whitespacesAndNewlines)
        prepared.description = skill.description.trimmingCharacters(in: .whitespacesAndNewlines)
        prepared.instructions = skill.instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidID(prepared.id) else { throw SkillsStoreError.invalidID(prepared.id) }
        guard !prepared.name.isEmpty else { throw SkillsStoreError.invalidMarkdown("add a skill name.") }
        guard !prepared.instructions.isEmpty else { throw SkillsStoreError.invalidMarkdown("add instructions for the agent.") }
        if Self.isProtectedBuiltIn(id: prepared.id) {
            prepared.builtIn = true
        }
        guard SettingsDatabase.saveSkill(id: prepared.id, name: prepared.name, description: prepared.description, instructions: prepared.instructions, enabled: prepared.enabled, builtIn: prepared.builtIn) else {
            throw SkillsStoreError.storage("SQLite write failed")
        }
        return prepared
    }

    @discardableResult
    func create(name: String, description: String, instructions: String, enabled: Bool = true) throws -> AgentSkill {
        migrateLegacySkillsIfNeeded()
        let cleanedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let id = uniqueID(from: Self.slug(for: cleanedName.isEmpty ? "custom-skill" : cleanedName))
        let skill = AgentSkill(
            id: id,
            name: cleanedName.isEmpty ? "Custom Skill" : cleanedName,
            description: description.trimmingCharacters(in: .whitespacesAndNewlines),
            instructions: instructions.trimmingCharacters(in: .whitespacesAndNewlines),
            enabled: enabled,
            builtIn: false
        )
        return try save(skill)
    }

    func setEnabled(_ enabled: Bool, id: String) throws {
        guard var skill = skill(id: id) else { throw SkillsStoreError.invalidID(id) }
        skill.enabled = enabled
        try save(skill)
    }

    func delete(id: String) throws {
        guard Self.isValidID(id) else { throw SkillsStoreError.invalidID(id) }
        if Self.isProtectedBuiltIn(id: id) {
            let name = Self.builtIns.first(where: { $0.id == id })?.name ?? id
            throw SkillsStoreError.protectedSkill(name)
        }
        SettingsDatabase.deleteSkill(id: id)
    }

    /// Imports a Markdown `SKILL.md` from disk into the SQLite skills table.
    /// Frontmatter `builtIn` is ignored; imported skills are always user skills.
    @discardableResult
    func importSkill(from url: URL) throws -> AgentSkill {
        migrateLegacySkillsIfNeeded()
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw SkillsStoreError.unreadable(error.localizedDescription)
        }
        guard let markdown = String(data: data, encoding: .utf8) else {
            throw SkillsStoreError.invalidMarkdown("the file is not UTF-8 Markdown text.")
        }
        let parsed = try Self.parseSkillMarkdown(markdown, id: "imported")
        let base = Self.slug(for: parsed.name.isEmpty ? url.deletingPathExtension().lastPathComponent : parsed.name)
        let id = uniqueID(from: base.isEmpty ? "skill" : base)
        let skill = AgentSkill(id: id, name: parsed.name.isEmpty ? id : parsed.name, description: parsed.description, instructions: parsed.instructions, enabled: true, builtIn: false)
        return try save(skill)
    }

    // MARK: - Parsing and serialization

    static func isValidID(_ id: String) -> Bool {
        id.range(of: #"^[a-z0-9][a-z0-9-]{0,63}$"#, options: .regularExpression) != nil
    }

    static func slug(for value: String) -> String {
        let lowered = value.lowercased()
        var result = ""
        var lastWasHyphen = false
        for scalar in lowered.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar), scalar.isASCII {
                result.unicodeScalars.append(scalar)
                lastWasHyphen = false
            } else if !lastWasHyphen, !result.isEmpty {
                result.append("-")
                lastWasHyphen = true
            }
        }
        while result.hasSuffix("-") { result.removeLast() }
        while result.hasPrefix("-") { result.removeFirst() }
        return String(result.prefix(48))
    }

    private func uniqueID(from base: String) -> String {
        let cleaned = base.isEmpty ? "skill" : base
        var candidate = cleaned
        var counter = 2
        while SettingsDatabase.skillExists(id: candidate) {
            candidate = "\(cleaned)-\(counter)"
            counter += 1
        }
        return candidate
    }

    /// Parses a SKILL.md file with simple YAML frontmatter (`---` fences,
    /// `key: value` lines) followed by the Markdown instructions body.
    static func parseSkillMarkdown(_ markdown: String, id: String) throws -> AgentSkill {
        guard isValidID(id) else { throw SkillsStoreError.invalidID(id) }
        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        guard let firstLineIndex = lines.firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else {
            throw SkillsStoreError.invalidMarkdown("the file is empty.")
        }
        guard lines[firstLineIndex].trimmingCharacters(in: .whitespaces) == "---" else {
            throw SkillsStoreError.invalidMarkdown("missing YAML frontmatter (start the file with ---).")
        }
        guard let closingIndex = lines[(firstLineIndex + 1)...].firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) else {
            throw SkillsStoreError.invalidMarkdown("frontmatter is not closed with ---.")
        }
        var fields: [String: String] = [:]
        for line in lines[(firstLineIndex + 1)..<closingIndex] {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            guard let colon = trimmed.firstIndex(of: ":") else { continue }
            let key = trimmed[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            var value = trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") {
                value = String(value.dropFirst().dropLast()).replacingOccurrences(of: "\\\"", with: "\"")
            } else if value.count >= 2, value.hasPrefix("'"), value.hasSuffix("'") {
                value = String(value.dropFirst().dropLast())
            }
            fields[key] = value
        }
        let body = lines[(closingIndex + 1)...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else {
            throw SkillsStoreError.invalidMarkdown("the skill has no instructions below the frontmatter.")
        }
        func boolValue(_ key: String, default defaultValue: Bool) -> Bool {
            guard let raw = fields[key]?.lowercased(), !raw.isEmpty else { return defaultValue }
            switch raw {
            case "true", "yes", "1", "on": return true
            case "false", "no", "0", "off": return false
            default: return defaultValue
            }
        }
        let name = (fields["name"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let description = (fields["description"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            throw SkillsStoreError.invalidMarkdown("frontmatter needs a non-empty name.")
        }
        return AgentSkill(
            id: id,
            name: name,
            description: description,
            instructions: body,
            enabled: boolValue("enabled", default: true),
            builtIn: boolValue("builtin", default: false)
        )
    }
    // MARK: - Prompt invocation and injection

    /// Slash tokens such as `/swiftdata-persistence` in the prompt. Matching is
    /// case-insensitive and accepts either the skill id or its slugified name.
    static func invocationTokens(in prompt: String) -> [String] {
        var tokens: [String] = []
        for raw in prompt.split(whereSeparator: { $0.isWhitespace }) {
            let cleaned = raw.trimmingCharacters(in: CharacterSet(charactersIn: ",.;:!?()[]{}\"'"))
            guard let first = cleaned.first, first == "/" || first == "@" else { continue }
            let lowered = cleaned.dropFirst().lowercased()
            // `@mcp:<server-id>` mentions are handled separately by MCPStore.
            guard !lowered.hasPrefix("mcp:"), lowered.count > 1 else { continue }
            let token = String(lowered)
            if token.range(of: #"^[a-z0-9][a-z0-9-]*$"#, options: .regularExpression) != nil, isValidID(token) {
                tokens.append(token)
            }
        }
        return tokens
    }

    static func matchesInvocation(_ skill: AgentSkill, token: String) -> Bool {
        token == skill.id || token == slug(for: skill.name)
    }

    /// Enabled skills plus any skill explicitly invoked with `/skill-id` or
    /// `@skill-id` in the prompt (invocation works even if the skill's toggle is off).
    /// When a provider/model is supplied, DeepSeek-pack skills are only included
    /// for DeepSeek models.
    func activeSkills(
        forPrompt prompt: String,
        from all: [AgentSkill]? = nil,
        provider: AIProviderKind? = nil,
        modelID: String? = nil,
        projectOverrides: ProjectAgentOverrides? = nil
    ) -> [AgentSkill] {
        let skills = all ?? load()
        let tokens = Self.invocationTokens(in: prompt)
        let invoked = skills.filter { skill in
            // A per-project OFF switch is strict: it overrides global state and
            // an invocation mention for this project. Without an override,
            // invocation works even when the skill is toggled off globally.
            if projectOverrides?.skills[skill.id] == false { return false }
            return tokens.contains(where: { Self.matchesInvocation(skill, token: $0) })
        }
        let enabled = skills.filter { skill in
            if let override = projectOverrides?.skills[skill.id] { return override }
            return skill.enabled
        }
        var seen = Set<String>()
        let combined = (enabled + invoked).filter { seen.insert($0.id).inserted }
        guard provider != nil || modelID != nil else { return combined }
        return Self.filterSkillsForModel(combined, provider: provider, modelID: modelID)
    }

    /// Drops skills explicitly turned off for a project from a caller-supplied
    /// list; skills enabled only for the project are included by activeSkills.
    static func applyingProjectOverrides(_ skills: [AgentSkill], overrides: ProjectAgentOverrides?) -> [AgentSkill] {
        guard let overrides, !overrides.skills.isEmpty else { return skills }
        return skills.filter { overrides.skills[$0.id] != false }
    }

    /// Removes `/skill-id` invocation tokens that refer to known skills while
    /// leaving the rest of the app idea untouched.
    func promptByStrippingInvocations(from prompt: String, skills: [AgentSkill]) -> String {
        let tokens = Self.invocationTokens(in: prompt)
        guard !tokens.isEmpty else { return prompt }
        let matched = Set(tokens.filter { token in
            skills.contains(where: { Self.matchesInvocation($0, token: token) })
        })
        guard !matched.isEmpty else { return prompt }
        var parts: [String] = []
        for raw in prompt.split(whereSeparator: { $0.isWhitespace }) {
            let cleaned = raw.trimmingCharacters(in: CharacterSet(charactersIn: ",.;:!?()[]{}\"'"))
            guard let first = cleaned.first, first == "/" || first == "@" else {
                parts.append(String(raw))
                continue
            }
            let lowered = cleaned.dropFirst().lowercased()
            if !lowered.hasPrefix("mcp:"), matched.contains(String(lowered)) {
                continue
            }
            parts.append(String(raw))
        }
        return parts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Formats active skills for the agent system prompt. Empty when none.
    static func promptSection(for skills: [AgentSkill]) -> String {
        guard !skills.isEmpty else { return "" }
        var lines = [
            "Agent Skills — user-enabled instructions for this app. Apply them to every file you return (the user's explicit app idea still wins if it conflicts with a skill):"
        ]
        for skill in skills {
            lines.append("")
            lines.append("### Skill: \(skill.name) (/\(skill.id))")
            if !skill.description.isEmpty { lines.append(skill.description) }
            lines.append(skill.instructions.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return lines.joined(separator: "\n")
    }
}

/// On-demand skill loading (progressive disclosure, like opencode's skill
/// tool): instead of inlining every enabled skill's full instructions in the
/// system prompt, a compact index lists id, name and description and the model
/// calls `skill` to load the complete instructions of the skills it applies.
enum AgentSkillTool {
    static let name = "skill"

    static func availableSkills(_ skills: [AgentSkill]) -> [AgentSkill] {
        skills.filter { $0.enabled && !$0.instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// Compact index for the system prompt: one line per skill with id, name
    /// and a shortened description (never the full instructions).
    static func indexSection(for skills: [AgentSkill]) -> String {
        let list = availableSkills(skills)
        guard !list.isEmpty else { return "" }
        var lines = [
            "Agent Skills available on demand — user-enabled instructions for this app. Call the `skill` tool with a skill id (or name) to load its complete instructions before applying it; the user's explicit app idea still wins if it conflicts with a skill.",
            "Available skills:",
        ]
        for skill in list {
            let description = skill.description
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let clipped = description.count > 180 ? String(description.prefix(180)) + "…" : description
            lines.append("- \(skill.id) — \(skill.name)\(clipped.isEmpty ? "" : ": \(clipped)")")
        }
        return lines.joined(separator: "\n")
    }

    static func spec() -> AgentToolSpec {
        AgentToolSpec(
            name: name,
            description: "Load the complete instructions of an enabled Agent Skill by id or name (see the available skills list in the system prompt). Returns the full skill text to apply to the files you write. Use it when a skill matches the task.",
            parameters: [
                "type": "object",
                "properties": [
                    "name": ["type": "string", "description": "Skill id or name from the available skills list."],
                ],
                "required": ["name"],
                "additionalProperties": false,
            ]
        )
    }

    static func load(_ query: String, from skills: [AgentSkill]) -> AgentSkill? {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().replacingOccurrences(of: "/", with: "")
        guard !needle.isEmpty else { return nil }
        let list = availableSkills(skills)
        if let exact = list.first(where: { $0.id.lowercased() == needle || $0.name.lowercased() == needle }) { return exact }
        if let slugged = list.first(where: { SkillsStore.slug(for: $0.name).lowercased() == needle }) { return slugged }
        return list.first { $0.id.lowercased().contains(needle) || $0.name.lowercased().contains(needle) }
    }
}
