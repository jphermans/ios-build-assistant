# OrbTap — Godot 4 example game

A tiny, complete Godot 4 **iOS** game built with the app's **Godot 4 framework plugin**
(Godot projects in this app are always iOS-only — only the iOS export preset is generated):
tap glowing orbs before they fade, chain taps for a combo, keep three hearts over a
30-second round. Everything is drawn in GDScript 2.0 (`Control` + `_draw()`), so there
are no external assets besides the app icon.

![OrbTap start screen](screenshots/orbtap-start.png)
![OrbTap gameplay](screenshots/orbtap-play.png)

## Try it in the app

1. Advanced mode → **Settings → Frameworks** → enable **Godot 4** (needs Godot 4.3+ and
   the Godot iOS export templates).
2. **New Project** → Framework **Godot 4** → press the **Godot game (OrbTap)** quick-start
   chip (or paste the prompt from `godot/scripts/Main.gd`'s game) → **Create**.
3. **Build & Install** → **Build** (Simulator or Device). The app exports the project with
   `godot --headless --export-debug/--export-release "iOS"` into
   `ios-export/OrbTap.xcodeproj`, then builds it with xcodebuild.

## Open the example files directly

`godot/` contains the finished Godot 4 project:

- `project.godot` — mobile renderer, portrait 393×852, canvas_items/expand, touch emulation,
  `device_plugins="haptics"`.
- `export_presets.cfg` — iOS preset exporting to `../ios-export/OrbTap.xcodeproj`, with the
  haptics flag synced.
- `scenes/Main.tscn` + `scripts/Main.gd` — the game.
- `icon.svg` — app icon source.

You can open `godot/project.godot` in the Godot editor, or copy `godot/` into a Godot 4
project created by the app.
