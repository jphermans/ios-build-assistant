---
id: multi-language
title: Multi-language iOS apps
subtitle: How iOS Build Assistant makes every generated app localizable in 10 languages.
icon: globe
category: AI tools
order: 16
---

## The short version

You do not need a separate localization screen in iOS Build Assistant. Every app created or edited here is covered by the protected built-in **iOS Localization** skill, which is enabled automatically and injected into **Create with AI**, **Edit with AI** and **Fix with AI**. Just describe the app — the generated SwiftUI code gets a String Catalog, a language manager and a language picker that switches the whole app immediately.

## What the standard requires

The built-in **System Standard: Mandatory Multi-Language Localization** applies to every screen and component:

- **10 active locales:** English (`en`, base/fallback), Nederlands (`nl`), Français (`fr`), Deutsch (`de`), Español (`es`), Italiano (`it`), Português (`pt-PT`), 简体中文 (`zh-Hans`), 日本語 (`ja`) and العربية (`ar`, with Right-to-Left support).
- **No hardcoded user-facing strings:** every string in `Text`, `Button`, `Label`, `TextField`, `Alert` and `navigationTitle` goes through the localization catalog instead of raw text in Swift files.
- **Simultaneous translation:** when a new key is added, natural translations for all 10 languages are added to `Localizable.xcstrings` in the same step — never English only.
- **In-app language switching:** a `LanguageManager` backed by `@AppStorage("selectedLanguage")` updates `.environment(\.locale, ...)` and `.environment(\.layoutDirection, ...)` at the root view, so choosing a language changes the app instantly without restarting.
- **Layout and RTL safety:** text containers stay flexible for longer German and Dutch translations; layouts use `.leading` and `.trailing` instead of `.left` and `.right`, and Arabic displays right-to-left.
- **Placeholders and plurals:** interpolation formats such as `%@` and `%lld` match across every language. Debug logs, API keys, analytics event names and SF Symbol names stay in English.

## Create a multi-language app

1. Open **Start Here → New Project…** and describe the app in the prompt box. The iOS Localization skill is already active, so you do not have to repeat the rules.
2. Ask for the language experience you want in plain language. For example:

   > Build a recipe organizer with favourites and a shopping list. Include an in-app language picker in Settings for English, Nederlands, Français, Deutsch, Español, Italiano, Português, 简体中文, 日本語 and العربية (RTL). Switching the language must update the whole app immediately without restarting. Every user-facing string must be in `Localizable.xcstrings` across all 10 locales.

3. Press **Create with AI** and let the agent generate the app. The built-in skill is added to the prompt automatically.
4. Continue through **Build & Install** to build and run the app on a Simulator or device. Check the generated app for:
   - the language picker working immediately in Settings;
   - German and Dutch labels fitting without clipping;
   - Arabic screens mirroring correctly for RTL;
   - all 10 languages present in `Localizable.xcstrings`.
5. If the compiler reports a problem, press **Fix with AI**; the repair keeps the localization standard in place.

## Add localization to an existing app

Open the project in **Edit with AI** and write a prompt such as:

> Add full multi-language support to this app following the built-in iOS Localization standard. Add a language picker in Settings for all 10 required locales, move every user-facing string into `Localizable.xcstrings`, and make the root view switch language and layout direction immediately, including Arabic RTL.

Edit with AI applies the same standard, updates the String Catalog and regenerates the Xcode project.

## Check the built-in skill

Go to **Settings & Help → Settings → Skills**. **iOS Localization** appears enabled with a **Built-in · Protected** badge: it can never be deleted and is restored automatically if missing. **Reinstall Built-ins** also restores it for existing projects. You can read its full rules there or mention it explicitly in a prompt with `/ios-localization`.

![The protected iOS Localization skill in Settings › Skills.](help-skills)
