---
name: ios-localization
description: Enforces strict multi-language localization rules, String Catalog management, and in-app language switching for SwiftUI iOS apps. Always active whenever creating or modifying UI views, user-facing text, alerts, or onboarding screens.
---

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
3. **In-App Language Switching:** Maintain a `LanguageManager` backed by `@AppStorage("selectedLanguage")` that updates `.environment(\.locale, ...)` and `.environment(\.layoutDirection, ...)` dynamically at the root view so users can switch languages via the in-app dropdown without restarting.
4. **Layout & RTL Safety:** Allow text containers to expand flexibly for longer translations (German/Dutch) without truncation, and always use `.leading` and `.trailing` alignment instead of `.left` and `.right` to support Arabic RTL.
5. **Do Not Translate:** Keep debug logs, API keys, analytics event names, and SF Symbol names in English.

## 3. Pre-Completion Check

Before finishing any task that creates or modifies UI:
- Confirm all new user-facing strings are added to `Localizable.xcstrings`.
- Confirm all 10 language translations are complete and placeholders (e.g., `%@`, `%lld`) match across all languages.

Acknowledge that this localization standard is now active for the entire project.
