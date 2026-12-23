#!/usr/bin/env python3
"""Compose opaque 2880x1800 App Store marketing screenshots from docs/screenshots."""
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "docs" / "app-store" / "screenshots"
W, H = 2880, 1800
FONT_PATH = "/System/Library/Fonts/Avenir Next.ttc"
try:
    F_KICKER = ImageFont.truetype(FONT_PATH, 30, index=5)
    F_TITLE = ImageFont.truetype(FONT_PATH, 86, index=2)
    F_SUB = ImageFont.truetype(FONT_PATH, 38, index=0)
    F_SMALL = ImageFont.truetype(FONT_PATH, 26, index=0)
except Exception:
    FONT_PATH = "/System/Library/Fonts/HelveticaNeue.ttc"
    F_KICKER = ImageFont.truetype(FONT_PATH, 30)
    F_TITLE = ImageFont.truetype(FONT_PATH, 86)
    F_SUB = ImageFont.truetype(FONT_PATH, 38)
    F_SMALL = ImageFont.truetype(FONT_PATH, 26)


def base_canvas():
    img = Image.new("RGB", (W, H), (11, 17, 24))
    px = img.load()
    for y in range(H):
        t = y / (H - 1)
        r = int(10 + (22 - 10) * t)
        g = int(17 + (33 - 17) * t)
        b = int(25 + (46 - 25) * t)
        for x in range(W):
            gx = x / (W - 1)
            add = int(14 * max(0, 1 - abs(gx - 0.15) * 2.2) * (1 - t * 0.35))
            px[x, y] = (min(255, r + add), min(255, g + add + 2), min(255, b + add + 5))
    glow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    gd.ellipse((W - 1100, -500, W + 500, 1100), fill=(86, 156, 255, 38))
    gd.ellipse((-500, H - 900, 900, H + 300), fill=(64, 220, 190, 22))
    glow = glow.filter(ImageFilter.GaussianBlur(180))
    return Image.alpha_composite(img.convert("RGBA"), glow)


def fit(img, max_w, max_h, radius=28):
    ratio = min(max_w / img.width, max_h / img.height)
    new = (int(img.width * ratio), int(img.height * ratio))
    resized = img.convert("RGBA").resize(new, Image.LANCZOS)
    mask = Image.new("L", new, 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, new[0], new[1]), radius=radius, fill=255)
    resized.putalpha(mask)
    return resized


ITEMS = [
    ("main.png", "01-builder.png", "iOS BUILD ASSISTANT", "Build iOS apps without opening Xcode", "Plan-first AI builder · real Xcode projects · one native Mac app"),
    ("new-project.png", "02-ai-builder.png", "PLAN-FIRST AI BUILDER", "Describe the app. Get a real project.", "Multi-file SwiftUI scaffold, swiftc -parse validation and an instant preview"),
    ("live-agent.png", "03-agent-tools.png", "APPROVAL-GATED AI TOOLS", "AI that asks before it changes anything", "Workspace tools, MCP servers, Agent Skills and an optional Agent Terminal"),
    ("help.png", "04-verify.png", "VERIFY WITH TERMINAL", "Check Swift files before every build", "Batched syntax checks, xcodebuild compiler feedback and one AI repair turn"),
    ("devices-simulators.png", "05-simulators.png", "SIMULATORS & DEVICES", "Manage the whole loop in one window", "Boot, inspect, screenshot, open app data, test pushes and deep links, or Verify UI"),
    ("themes.png", "06-themes.png", "SIX THEMES", "Your Mac, your way.", "Dark and light appearances, accent colors and adjustable fonts"),
]


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    for src_name, dst_name, kicker, title, subtitle in ITEMS:
        src = ROOT / "docs" / "screenshots" / src_name
        canvas = base_canvas()
        draw = ImageDraw.Draw(canvas)
        draw.text((140, 92), kicker, font=F_KICKER, fill=(111, 182, 255, 255))
        title_font = F_TITLE
        while draw.textlength(title, font=title_font) > W - 280:
            title_font = ImageFont.truetype(FONT_PATH, max(48, title_font.size - 4), index=2)
        draw.text((136, 138), title, font=title_font, fill=(245, 248, 252, 255))
        draw.text((140, 252), subtitle, font=F_SUB, fill=(174, 190, 208, 255))
        shot = Image.open(src)
        card = fit(shot, 2280, 1260)
        x = (W - card.width) // 2
        y = 356 + int((1260 - card.height) * 0.45)
        shadow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
        sd = ImageDraw.Draw(shadow)
        sd.rounded_rectangle((x - 4, y + 16, x + card.width + 4, y + card.height + 28), radius=36, fill=(0, 0, 0, 150))
        shadow = shadow.filter(ImageFilter.GaussianBlur(32))
        canvas = Image.alpha_composite(canvas, shadow)
        canvas.alpha_composite(card, (x, y))
        draw = ImageDraw.Draw(canvas)
        draw.rounded_rectangle((x, y, x + card.width, y + card.height), radius=28, outline=(120, 160, 205, 90), width=2)
        draw.text((140, H - 58), "JPHsystems  ·  iOS Build Assistant  ·  Native macOS  ·  Apple Silicon", font=F_SMALL, fill=(140, 160, 180, 220))
        final = canvas.convert("RGB")
        final.save(OUT / dst_name, format="PNG", optimize=True)
        print(dst_name, final.size, final.mode)


if __name__ == "__main__":
    main()
