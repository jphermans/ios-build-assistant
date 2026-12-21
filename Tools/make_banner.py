#!/usr/bin/env python3
"""Generate the README hero banner from the app icon."""
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parent.parent
ICON = ROOT / "App/Resources/Assets.xcassets/AppIcon.appiconset/icon_512x512@2x.png"
OUT = ROOT / "docs/banner.png"
W, H = 1600, 520


def font(size, face="bold"):
    path = "/System/Library/Fonts/Avenir Next.ttc"
    index = {"bold": 0, "demi": 2, "regular": 5}.get(face, 0)
    return ImageFont.truetype(path, size, index=index)


def gradient(w, h, top, bottom):
    import numpy as np
    t = np.linspace(0, 1, h)[:, None, None]
    a = np.array(top, dtype=float)
    b = np.array(bottom, dtype=float)
    rows = np.broadcast_to(a + (b - a) * t, (h, w, 3))
    return Image.fromarray(rows.astype("uint8")).convert("RGBA")


def main():
    canvas = gradient(W, H, (11, 23, 39), (19, 42, 69))
    draw = ImageDraw.Draw(canvas)

    # Soft colour blooms echo the app icon's palette.
    glow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    gd.ellipse((-140, -180, 560, 520), fill=(31, 120, 220, 120))
    gd.ellipse((1080, -230, 1780, 430), fill=(45, 180, 200, 70))
    gd.ellipse((1180, 280, 1720, 760), fill=(108, 82, 210, 70))
    glow = glow.filter(ImageFilter.GaussianBlur(100))
    canvas = Image.alpha_composite(canvas, glow)
    draw = ImageDraw.Draw(canvas)

    # Blueprint grid at low opacity.
    grid = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    gd = ImageDraw.Draw(grid)
    for x in range(0, W, 64):
        gd.line((x, 0, x, H), fill=(160, 210, 255, 14), width=1)
    for y in range(0, H, 64):
        gd.line((0, y, W, y), fill=(160, 210, 255, 14), width=1)
    canvas = Image.alpha_composite(canvas, grid)

    icon = Image.open(ICON).convert("RGBA").resize((350, 350), Image.Resampling.LANCZOS)
    canvas.alpha_composite(icon, (88, 85))
    draw = ImageDraw.Draw(canvas)

    x = 500
    draw.text((x, 105), "iOS Build Assistant", font=font(80, "bold"), fill=(244, 250, 255, 255))
    draw.text((x, 214), "Build, sign, export and install iOS & iPadOS apps", font=font(31, "regular"), fill=(193, 222, 244, 255))
    draw.text((x, 257), "from a native macOS app — no Xcode window needed.", font=font(31, "regular"), fill=(193, 222, 244, 255))

    pills = [
        ("SwiftUI · macOS", (58, 134, 232), (231, 243, 255)),
        ("Xcode CLI pipeline", (37, 166, 166), (224, 252, 249)),
        ("IPA export", (132, 94, 222), (241, 234, 255)),
        ("Install & go", (224, 146, 40), (255, 243, 220)),
    ]
    px = x
    py = 365
    for label, accent, fg in pills:
        f = font(22, "demi")
        box = draw.textbbox((0, 0), label, font=f)
        width = (box[2] - box[0]) + 42
        draw.rounded_rectangle((px, py, px + width, py + 52), radius=26, fill=accent + (235,), outline=(255, 255, 255, 70), width=2)
        draw.text((px + 21, py + 12), label, font=f, fill=fg + (255,))
        px += width + 14

    draw.text((1500, 458), "JPHsystems  ·  0.55.1", font=font(22, "demi"), fill=(193, 222, 244, 190), anchor="ra")

    OUT.parent.mkdir(parents=True, exist_ok=True)
    canvas.convert("RGB").save(OUT, "PNG", optimize=True)
    print(f"Wrote {OUT} ({W}x{H})")


if __name__ == "__main__":
    main()
