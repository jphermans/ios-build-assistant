# App Store Connect ASO Package — iOS Build Assistant

Prepared marketing copy, metadata limits and ready-to-upload visual assets for the macOS App Store listing.

## App record

- Platform: **macOS**
- Bundle ID: `io.jphsystems.IOSBuildAssistant`
- Primary language: `en-US`
- Minimum OS: macOS 14.0
- App icon: `screenshots/app-icon-1024.png` (1024×1024 PNG, RGB, no alpha)
- Machine-readable copy: `metadata.json`
- Validation script: `scripts/check_app_store_assets.py`

> Platform note: this app is a native **macOS** app (Apple Silicon, macOS 14+), so the iOS Simulator/iPad screenshot pixel sizes in the original issue do not apply. App Store Connect for macOS accepts 16:10 Mac screenshots; this package provides six **2880×1800** PNGs (RGB, no alpha) and the 1024×1024 app icon.

## en-US

### App Name (19/30)
iOS Build Assistant

### Subtitle (28/30)
Build iOS apps without Xcode

### Promotional Text (162/170)
Turn an idea into a running iPhone or iPad app. Plan-first AI coding, Xcode builds, signing, Simulator tools and approval-gated agent tools in one native Mac app.

### Keywords (90/100)
`ios,app,builder,xcode,swiftui,simulator,ai,coding,developer,swift,macos,installer,terminal`

### What's New — version 1.0 (234/4000)
First App Store release: build, edit, verify and run SwiftUI iOS apps with approval-gated AI tools, Simulator quick actions, push/deep-link testing, Verify UI snapshots, signing, unit tests and GitHub sync — all in one native Mac app.

### Description (3058/4000)

iOS Build Assistant is a native Mac workspace that takes a SwiftUI app from idea to a running iPhone or iPad without making you drive Xcode by hand.

PLAN-FIRST AI BUILDER
Describe the app you want. The AI writes a short plan, then creates a real, multi-file SwiftUI project with an Xcode project and shared scheme. Files are validated and checked with swiftc -parse before they touch disk. Bring your own provider and model — choose the exact provider/model per prompt.

EDIT AND FIX WITH AI
Open an existing project, describe a change such as “Add a leaderboard screen with local high scores”, and only the files that need to change are updated. Overwritten files are backed up and every AI edit can be reverted. Build failures can be sent to Fix with AI with the exact compiler diagnostics and an optional automatic rebuild.

BUILD, VERIFY AND RUN
Choose a scheme, configuration, minimum iOS version and destination. Build for the iOS Simulator with no Apple Developer account or sign and install on a real iPhone/iPad with automatic or manual provisioning. After a Simulator install, use the quick actions to take a screenshot, send that screenshot straight into Edit with AI, open the app data container, reset the app to a clean install, simulate a push notification or deep link, and run optional Verify UI checks against the app’s last AI plan.

VERIFY WITH TERMINAL
After an edit or fix — or for any loaded project — Verify with Terminal runs batched swiftc -parse syntax checks and then an approved quiet xcodebuild Simulator build with an isolated DerivedData cache. Swift syntax or compiler diagnostics go back to the same AI model for one correction turn, applied with a backup and verified again. Scheme, destination, Xcode, project-open, timeout and approval problems are reported as setup failures without touching your source code.

APPROVAL-GATED AGENT TOOLS
Give the built-in coding agent confined workspace tools, opt-in MCP servers (remote HTTP or local stdio), reusable Agent Skills and an optional persistent Agent Terminal. Safe read-only commands run after explicit folder trust; everything else asks first. A visible Agent Terminal transcript shows commands, output, exit codes, background jobs with Stop All, and bounded saved history.

SIGNING, CAPABILITIES AND TESTING
Inspect Xcode teams and installed provisioning profiles, choose automatic or manual signing, add Apple capabilities and permissions, generate app icons, create optional Swift Testing targets and run unit tests on a Simulator. Publish to GitHub and push/pull project changes without leaving the app.

PRIVACY AND LOCAL DATA
Everything lives on your Mac in an owner-only SQLite database. Tokens are stored in a protected table, never written into project files or logs. No account system, no analytics and no cloud routing.

WHO IT IS FOR
Indie developers, learners and teams who want a fast, safe, opinionated way to build and test SwiftUI iOS apps on Apple Silicon Macs — with AI assistance that asks before it changes anything and keeps backups of every edit.

## nl-NL

### App Name (19/30)
iOS Build Assistant

### Subtitle (26/30)
Bouw iOS-apps zonder Xcode

### Promotional Text (167/170)
Maak van een idee een draaiende iPhone- of iPad-app. Plan-first AI-coding, Xcode-builds, signing, Simulator-tools en agent-tools met goedkeuring in één native Mac-app.

### Keywords (89/100)
`ios,app,bouwen,xcode,swiftui,simulator,ai,coding,developer,swift,macos,installer,terminal`

### What's New — version 1.0 (255/4000)
Eerste App Store-release: bouw, bewerk, verifieer en draai SwiftUI iOS-apps met AI-tools die eerst toestemming vragen, Simulator-quick-actions, push/deep-link-tests, Verify UI-snapshots, signing, unit tests en GitHub-sync — allemaal in één native Mac-app.

### Description (3402/4000)

iOS Build Assistant is een native Mac-werkplek die een SwiftUI-app van idee naar een draaiende iPhone of iPad brengt, zonder dat je Xcode handmatig hoeft te bedienen.

PLAN-FIRST AI-BUILDER
Beschrijf de app die je wilt. De AI schrijft eerst een kort plan en maakt daarna een echt SwiftUI-project met meerdere bestanden, een Xcode-project en een gedeeld scheme. Bestanden worden gevalideerd en met swiftc -parse gecontroleerd voordat ze op schijf komen. Gebruik je eigen provider en model en kies per prompt precies welke provider en welk model je wilt.

BEWERKEN EN REPAREREN MET AI
Open een bestaand project, beschrijf een wijziging zoals “Voeg een leaderboard-scherm met lokale highscores toe” en alleen de benodigde bestanden worden aangepast. Overschreven bestanden worden geback-upt en elke AI-bewerking kan worden teruggedraaid. Buildfouten kun je met Fix with AI laten repareren met de exacte compilerdiagnostiek en eventueel automatisch opnieuw laten bouwen.

BOUWEN, VERIFIËREN EN DRAAIEN
Kies een scheme, configuratie, minimale iOS-versie en bestemming. Bouw voor de iOS Simulator zonder Apple Developer-account of signeer en installeer op een echte iPhone/iPad met automatische of handmatige provisioning. Na een Simulator-installatie kun je met de quick actions een screenshot maken, die direct in Edit with AI openen, de app-datacontainer openen, de app naar een schone installatie resetten, een pushmelding of deep link simuleren en optioneel Verify UI-checks uitvoeren tegen het laatste AI-plan.

VERIFIËREN MET TERMINAL
Na een bewerking of fix — of voor elk geladen project — voert Verify with Terminal batches met swiftc -parse-syntaxcontroles uit en daarna een goedgekeurde stille xcodebuild-build voor de Simulator met een geïsoleerde DerivedData-cache. Swift-syntax- of compilerdiagnostiek gaat terug naar hetzelfde AI-model voor één correctieronde, wordt met een back-up toegepast en daarna opnieuw geverifieerd. Problemen met scheme, destination, Xcode, project, timeout of goedkeuring worden als installatiefout gemeld zonder je broncode aan te passen.

AGENT-TOOLS MET GOEDKEURING
Geef de ingebouwde coding-agent beperkte workspace-tools, optionele MCP-servers (remote HTTP of lokale stdio), herbruikbare Agent Skills en een optionele persistente Agent Terminal. Veilige alleen-lezen-commando’s draaien na expliciet vertrouwen van de map; al het andere vraagt eerst toestemming. Een zichtbaar Agent Terminal-transcript toont commando’s, uitvoer, exitcodes, achtergrondtaken met Stop All en een begrensde opgeslagen geschiedenis.

SIGNING, CAPABILITIES EN TESTS
Bekijk Xcode-teams en geïnstalleerde provisioningprofielen, kies automatische of handmatige signing, voeg Apple-capabilities en permissies toe, genereer app-iconen, maak optionele Swift Testing-targets en draai unit tests op een Simulator. Publiceer naar GitHub en push/pull projectwijzigingen zonder de app te verlaten.

PRIVACY EN LOKALE DATA
Alles staat op je Mac in een SQLite-database die alleen voor jou toegankelijk is. Tokens staan in een beveiligde tabel en worden nooit in projectbestanden of logs geschreven. Geen accountsysteem, geen analytics en geen cloud-routing.

VOOR WIE
Indie developers, leerlingen en teams die snel en veilig SwiftUI iOS-apps willen bouwen en testen op Apple Silicon Macs — met AI-hulp die eerst toestemming vraagt voordat er iets verandert en back-ups van elke bewerking bewaart.

## Screenshots and visuals

All files live in `docs/app-store/screenshots/` and are opaque RGB PNGs:

| File | Size | Purpose |
| :--- | :--- | :--- |
| `01-builder.png` | 2880×1800 | Primary listing screenshot — one native Mac workspace |
| `02-ai-builder.png` | 2880×1800 | Plan-first AI builder and instant project preview |
| `03-agent-tools.png` | 2880×1800 | Approval-gated AI tools and Agent Terminal |
| `04-verify.png` | 2880×1800 | Verify with Terminal and verification report |
| `05-simulators.png` | 2880×1800 | Devices & Simulators management |
| `06-themes.png` | 2880×1800 | Six themes and appearance options |
| `app-icon-1024.png` | 1024×1024 | App Store icon |

Guidelines checked: no alpha channel, no pricing, no external URLs or debug information, no empty states, readable captions, consistent JPHsystems branding, 4+ screenshots (1–10 allowed).

## App Store Connect submission checklist

- [x] English (en-US) copy prepared within Apple character limits.
- [x] Dutch (nl-NL) copy prepared within Apple character limits.
- [x] App icon 1024×1024 RGB PNG without alpha.
- [x] Six 2880×1800 RGB PNG macOS screenshots without alpha.
- [x] Local validation: `python3 scripts/check_app_store_assets.py`.
- [ ] Paste copy into App Store Connect and upload the screenshots/icon (requires the App Store Connect account/app record and is intentionally left as the manual upload step).
- [ ] Verify App Store Connect preview layout after upload.
