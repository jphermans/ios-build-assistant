---
id: icons
title: App icons
subtitle: Generate, upload, preview and reuse a proper 1024 pixel icon.
icon: app.badge
category: Ship & share
order: 12
---

## Two ways to get an icon

Every project needs an `AppIcon` set, and iOS 26 expects Light, Dark and Tinted variants. The app handles all of that for you.

### Generate one with AI

Turn on **Generate app icon with the image generator**, describe the icon in the text field and press **Preview icon**. The generator returns a 1024 × 1024 image that you can inspect on both dark and light tiles with the iOS squircle mask applied.

**Choose the generator:** next to **Preview icon** a picker selects the free image service.

- **Auto (best free)** — uses **Nano Banana** (Google's Gemini image model) when a free Google AI Studio key is saved in Settings → AI under the **Google Gemini** provider, otherwise keyless Pollinations.
- **Nano Banana (Gemini)** — Google's Gemini image model. Create a free key at [aistudio.google.com](https://aistudio.google.com) (no credit card) and save it in Settings → AI under Google Gemini; the free tier allows a limited number of images per day. Nano Banana follows icon descriptions much more closely than the free alternatives. If it fails or the daily free quota is exhausted, the app automatically falls back to Pollinations.
- **Pollinations (free)** — no key at all. The keyless endpoint is served by the small **Sana** model (one image every 45 seconds per network). It often ignores style words such as "flat vector", adds a glossy 3D look and can drift from the subject. For faithful results **save a Pollinations API key in Settings → AI → Pollinations** and the generator automatically switches to the **Flux** model at `gen.pollinations.ai` (still the same Pollinations account, no extra setup in the icon panel). The app sends your description first in a concise app-icon prompt and never includes the app name, since image models tend to render app names as unwanted text. If keyless Pollinations is rate-limited, the app waits once for the server's Retry-After hint (up to 50 seconds) and then falls back to the anonymous AI Horde community model using its low-kudos 512×512 request, upscaled to 1024 × 1024.

The full fallback chain when a service is busy: Nano Banana → Pollinations → AI Horde. Your choice is remembered between projects.

Not quite right? Press **Regenerate** for another variation. Happy? Press **Use icon**. Until you do, nothing is written into the project. **Keep current** skips the custom icon entirely.

### Upload your own

Press **Upload Icon Image…** and choose a PNG, JPEG, HEIC, WebP or TIFF file. The app center-crops it to a square, removes transparency by flattening transparent pixels to white and converts it to an opaque sRGB PNG at 1024 × 1024. A preview confirms the result and the image is selected immediately. This works in New Project and when replacing an icon in Edit with AI.

![App icon preview and saved icons: accept a preview, reuse it later, or keep the standard icon.](help-saved-icons)

## Light, Dark and Tinted variants

When the icon is written into `Assets.xcassets/AppIcon.appiconset`, the app produces the full set:

- `AppIcon-1024.png` — the Light appearance icon.
- `AppIcon-1024-dark.png` — a derived Dark appearance variant.
- `AppIcon-1024-tinted.png` — a grayscale mask used by the Tinted appearance.
- `Contents.json` — the appearance definitions that tie them together.

`ASSETCATALOG_COMPILER_APPICON_NAME` is set to `AppIcon` in `project.yml`. Existing valid custom icons and variants you have edited by hand are left alone. When you open or pull a project whose icon set uses another filename (for example `AppIcon.png` referenced in `Contents.json`, or a legacy multi-size set), the app loads that repository icon, normalizes it to a 1024×1024 opaque PNG and writes the Light/Dark/Tinted set while keeping the original file. The bundled standard icon is only used when no icon image exists.

## Replacing an icon later

In **Edit with AI**, load the project and use the **Icon** step or the **Change App Icon…** button on the Project step. You can generate or upload a new icon, preview it, and press **Apply Changes** with an empty prompt. The old icon is included in the backup, so **Revert Last AI Edit** brings it back.

The project version bumps MINOR for an icon change.

## Saved icons

Generated and uploaded icons are saved to the SQLite `saved_icons` table. Open the icon step's saved icons strip to reuse an icon from an earlier project or an earlier attempt. Hover a saved icon for its description and creation date; delete the ones you no longer want.

## When no custom icon exists

If you skip the generator, keep the current icon, upload nothing, or provide an invalid file, the app uses its bundled standard icon — the dark-slate iOS device artwork. It writes that as `AppIcon-1024.png` in `AppIcon.appiconset` and keeps `ASSETCATALOG_COMPILER_APPICON_NAME` pointing at `AppIcon`, so the app builds without missing-icon warnings. The preview tile shows a small **Standard** badge so it's clear which icon will ship.

If the asset catalog is missing or was cleared on an older project, the app repairs it when loading or editing the project: missing Light/Dark/Tinted icons are restored from the bundled icon, while anything valid is preserved.
