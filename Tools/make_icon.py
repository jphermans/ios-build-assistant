#!/usr/bin/env python3
"""Generate iOS Build Assistant's opaque, full-bleed 1024 px AppIcon."""
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
MASTER = ROOT / "Tools/icon-master-1024.png"
ICONSET = ROOT / "App/Resources/Assets.xcassets/AppIcon.appiconset"
S = 3072


def gradient(top, bottom, w, h):
    t = np.linspace(0, 1, h)[:, None, None]
    a = np.array(top, dtype=float)
    b = np.array(bottom, dtype=float)
    return np.broadcast_to(a + (b - a) * t, (h, w, 3)).copy()


def rounded_mask(box, radius):
    layer = Image.new("L", (S, S), 0)
    ImageDraw.Draw(layer).rounded_rectangle(box, radius=radius, fill=255)
    return layer


def paste_gradient(base, mask, top, bottom):
    layer = Image.fromarray(gradient(top, bottom, S, S).astype("uint8"))
    base.paste(layer, (0, 0), mask)


def thick_path(draw, points, width, fill):
    draw.line(points, fill=fill, width=width, joint="curve")
    for x, y in points:
        r = width / 2
        draw.ellipse((x - r, y - r, x + r, y + r), fill=fill)


def main():
    # Slate-to-navy ground with a cool upper-left bloom and soft vignette.
    y, x = np.mgrid[0:S, 0:S].astype(float) / S
    base = gradient((27, 45, 68), (8, 16, 27), S, S)
    bloom = np.exp(-(((x - 0.29) / 0.55) ** 2 + ((y - 0.20) / 0.48) ** 2))
    base += bloom[..., None] * np.array([18, 59, 110], dtype=float)
    base += (np.maximum(0, 1 - np.abs((x + y) - 0.77) * 1.9) ** 3)[..., None] * np.array([5, 10, 16])
    d = np.sqrt((x - 0.5) ** 2 + (y - 0.47) ** 2)
    base *= (1 - 0.30 * np.clip((d - 0.36) / 0.72, 0, 1) ** 2)[..., None]
    image = Image.fromarray(np.clip(base, 0, 255).astype("uint8")).convert("RGBA")

    # A restrained blueprint grid gives the terminal/build theme depth without clutter.
    grid = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    gd = ImageDraw.Draw(grid)
    step = 192
    for p in range(0, S + step, step):
        gd.line((p, 0, p, S), fill=(155, 205, 255, 15), width=3)
        gd.line((0, p, S, p), fill=(155, 205, 255, 15), width=3)
    image = Image.alpha_composite(image, grid)

    # Phone body: one bright rounded silhouette, tilted just enough to feel active.
    phone_box = (S * 0.302, S * 0.158, S * 0.698, S * 0.842)
    phone_radius = int(S * 0.092)
    phone_mask = rounded_mask(phone_box, phone_radius)

    halo = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    ImageDraw.Draw(halo).rounded_rectangle(phone_box, radius=phone_radius, fill=(64, 164, 255, 160))
    halo = halo.filter(ImageFilter.GaussianBlur(S * 0.060))
    image = Image.alpha_composite(image, halo)

    layer = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    paste_gradient(layer, phone_mask, (241, 248, 255), (154, 183, 218))
    # Bottom-right metal shading across the body.
    shade = Image.fromarray((((y * 0.55 + x * 0.45) * 255 * 0.26).astype("uint8")))
    layer.paste((28, 57, 95, 255), (0, 0), Image.composite(shade, Image.new("L", (S, S), 0), phone_mask).point(lambda v: int(v * 0.5)))
    # Inner bright edge.
    ld = ImageDraw.Draw(layer)
    ld.rounded_rectangle(phone_box, radius=phone_radius, outline=(224, 241, 255, 240), width=11)

    inset = S * 0.038
    screen_box = (phone_box[0] + inset, phone_box[1] + inset, phone_box[2] - inset, phone_box[3] - inset)
    screen_mask = rounded_mask(screen_box, int(phone_radius - inset * 0.78))
    paste_gradient(layer, screen_mask, (24, 47, 76), (5, 13, 25))

    # Screen detail is drawn on a separate piece so the glass rim stays crisp.
    ui = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    ud = ImageDraw.Draw(ui)
    cx = S / 2
    # Dynamic Island and home indicator.
    island_w, island_h = S * 0.074, S * 0.024
    ud.rounded_rectangle((cx - island_w / 2, screen_box[1] + S * 0.040, cx + island_w / 2, screen_box[1] + S * 0.040 + island_h), radius=island_h / 2, fill=(3, 9, 17, 255))
    ud.ellipse((cx + island_w / 2 - island_h * 0.78, screen_box[1] + S * 0.040 + island_h * 0.20, cx + island_w / 2 - island_h * 0.26, screen_box[1] + S * 0.040 + island_h * 0.72), fill=(24, 60, 99, 255))
    home_w, home_h = S * 0.088, S * 0.010
    ud.rounded_rectangle((cx - home_w / 2, screen_box[3] - S * 0.041, cx + home_w / 2, screen_box[3] - S * 0.041 + home_h), radius=home_h / 2, fill=(223, 239, 255, 120))

    # Terminal prompt: white chevron + cyan cursor.
    cy = S * 0.505
    stroke = int(S * 0.044)
    cx_left = cx - S * 0.076
    points = [(cx_left, cy - S * 0.086), (cx_left + S * 0.084, cy), (cx_left, cy + S * 0.086)]
    thick_path(ud, points, stroke, (245, 251, 255, 255))
    thick_path(ud, [(cx - S * 0.010, cy + S * 0.086), (cx + S * 0.090, cy + S * 0.086)], stroke, (92, 203, 255, 255))

    # Tiny completion marks under the prompt read as shipped build steps, not text.
    for i, w in enumerate((S * 0.090, S * 0.060, S * 0.108)):
        yy = S * 0.665 + i * S * 0.026
        ud.rounded_rectangle((cx - S * 0.102, yy, cx - S * 0.102 + w, yy + S * 0.010), radius=S * 0.005, fill=(113, 170, 221, 105 - i * 20))

    soft_ui = ui.filter(ImageFilter.GaussianBlur(S * 0.0045))
    glow_ui = ui.filter(ImageFilter.GaussianBlur(S * 0.017))
    glow_ui.putalpha(glow_ui.getchannel("A").point(lambda v: int(v * 0.40)))
    layer = Image.alpha_composite(layer, Image.composite(glow_ui, Image.new("RGBA", (S, S)), screen_mask))
    layer = Image.alpha_composite(layer, Image.composite(soft_ui, Image.new("RGBA", (S, S)), screen_mask))
    layer = Image.alpha_composite(layer, Image.composite(ui, Image.new("RGBA", (S, S)), screen_mask))

    # Tilt the assembled phone; rounded corners keep the rotated glow inside the silhouette.
    layer = layer.rotate(7, resample=Image.Resampling.BICUBIC, center=(S / 2, S / 2))
    image = Image.alpha_composite(image, layer)

    # Final high-key specular arc at the top-left of the glass.
    sheen = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    sd = ImageDraw.Draw(sheen)
    sd.arc((phone_box[0] + 28, phone_box[1] + 28, phone_box[2] - 28, phone_box[3] - 28), 196, 252, fill=(255, 255, 255, 90), width=14)
    sheen = sheen.rotate(7, resample=Image.Resampling.BICUBIC, center=(S / 2, S / 2))
    image = Image.alpha_composite(image, sheen)

    # Full-bleed RGB master (usable for iOS: no alpha and no baked corners).
    out = image.convert("RGB").resize((1024, 1024), Image.Resampling.LANCZOS)
    out.save(MASTER, "PNG", optimize=True)
    print(f"Wrote {MASTER} ({out.mode}, {out.size[0]}x{out.size[1]})")

    # macOS expects a pre-masked rounded tile with breathing room and a soft shadow.
    # Build that at 1024 from the master, then let the system thin it for the Dock/Finder.
    tile_size, margin = 824, 100
    scaled = out.resize((tile_size, tile_size), Image.Resampling.LANCZOS)
    radius = 185
    icon = Image.new("RGBA", (1024, 1024), (0, 0, 0, 0))
    shadow = Image.new("RGBA", (1024, 1024), (0, 0, 0, 0))
    sd = ImageDraw.Draw(shadow)
    sd.rounded_rectangle((margin, margin + 14, margin + tile_size, margin + tile_size + 14), radius=radius, fill=(0, 0, 0, 120))
    shadow = shadow.filter(ImageFilter.GaussianBlur(18))
    icon = Image.alpha_composite(icon, shadow)
    mask = Image.new("L", (1024, 1024), 0)
    ImageDraw.Draw(mask).rounded_rectangle((margin, margin, margin + tile_size, margin + tile_size), radius=radius, fill=255)
    tile = Image.new("RGBA", (tile_size, tile_size), (0, 0, 0, 0))
    tile.paste(scaled.convert("RGBA"), (0, 0), mask.crop((margin, margin, margin + tile_size, margin + tile_size)))
    icon.alpha_composite(tile, (margin, margin))
    # A hairline light edge helps the tile separate from dark Dock wallpapers.
    ImageDraw.Draw(icon).rounded_rectangle((margin, margin, margin + tile_size, margin + tile_size), radius=radius, outline=(200, 225, 255, 85), width=2)

    ICONSET.mkdir(parents=True, exist_ok=True)
    for points in (16, 32, 128, 256, 512):
        for scale in (1, 2):
            pixels = points * scale
            suffix = "" if scale == 1 else f"@{scale}x"
            icon.resize((pixels, pixels), Image.Resampling.LANCZOS).save(ICONSET / f"icon_{points}x{points}{suffix}.png", "PNG", optimize=True)
    print(f"Wrote macOS AppIcon set ({len(list(ICONSET.glob('icon_*.png')))} files)")


if __name__ == "__main__":
    main()
