#!/usr/bin/env python3
"""Generate the bundled generic placeholder iOS app icon (1024 px, opaque RGB).

Used automatically when a New Project draft has no custom icon selected,
generated or supplied. Full-bleed square with no baked-in corners so the iOS
system squircle mask applies cleanly.
"""
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "App/Resources/DefaultAppIcon.png"
S = 3072


def vertical_gradient(top, bottom, w, h):
    t = np.linspace(0, 1, h)[:, None, None]
    a = np.array(top, dtype=float)
    b = np.array(bottom, dtype=float)
    return np.broadcast_to(a + (b - a) * t, (h, w, 3)).copy()


def main():
    # Rich blue-to-indigo ground with soft light blooms and a gentle vignette.
    y, x = np.mgrid[0:S, 0:S].astype(float) / S
    base = vertical_gradient((79, 141, 255), (19, 28, 82), S, S)
    # Diagonal deepening toward the bottom-right keeps the top-left luminous.
    diag = np.clip((x + y) / 2, 0, 1)[..., None]
    base = base * (1 - 0.30 * diag) + np.array([20, 30, 88], dtype=float) * (0.30 * diag)
    bloom_top = np.exp(-(((x - 0.24) / 0.46) ** 2 + ((y - 0.16) / 0.40) ** 2))
    base += bloom_top[..., None] * np.array([35, 86, 150], dtype=float)
    bloom_bottom = np.exp(-(((x - 0.86) / 0.50) ** 2 + ((y - 0.88) / 0.48) ** 2))
    base += bloom_bottom[..., None] * np.array([70, 42, 150], dtype=float)
    d = np.sqrt((x - 0.46) ** 2 + (y - 0.42) ** 2)
    base *= (1 - 0.26 * np.clip((d - 0.40) / 0.75, 0, 1) ** 2)[..., None]
    image = Image.fromarray(np.clip(base, 0, 255).astype("uint8")).convert("RGBA")

    # Faint blueprint grid adds depth without competing with the glyph.
    grid = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    gd = ImageDraw.Draw(grid)
    step = 192
    for p in range(0, S + step, step):
        gd.line((p, 0, p, S), fill=(190, 220, 255, 12), width=3)
        gd.line((0, p, S, p), fill=(190, 220, 255, 12), width=3)
    image = Image.alpha_composite(image, grid)

    # Four soft white rounded app tiles arranged in a 2x2 grid.
    tile = S * 0.196
    gap = S * 0.052
    total = tile * 2 + gap
    left = (S - total) / 2 - S * 0.012
    top = (S - total) / 2 - S * 0.018
    radius = int(tile * 0.255)
    boxes = []
    for row in range(2):
        for col in range(2):
            bx = left + col * (tile + gap)
            by = top + row * (tile + gap)
            boxes.append((bx, by, bx + tile, by + tile))

    def rounded_mask(box, r):
        layer = Image.new("L", (S, S), 0)
        ImageDraw.Draw(layer).rounded_rectangle(box, radius=r, fill=255)
        return layer

    # Coloured glow behind the glyph.
    glow_layer = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    gdraw = ImageDraw.Draw(glow_layer)
    for box in boxes:
        gdraw.rounded_rectangle(box, radius=radius, fill=(176, 222, 255, 155))
    glow_layer = glow_layer.filter(ImageFilter.GaussianBlur(S * 0.052))
    image = Image.alpha_composite(image, glow_layer)

    # Soft contact shadow underneath each tile.
    shadow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    sdraw = ImageDraw.Draw(shadow)
    drop = S * 0.018
    for box in boxes:
        sdraw.rounded_rectangle((box[0], box[1] + drop, box[2], box[3] + drop), radius=radius, fill=(8, 18, 60, 120))
    shadow = shadow.filter(ImageFilter.GaussianBlur(S * 0.024))
    image = Image.alpha_composite(image, shadow)

    # White-to-ice gradient fill with a crisp top-left highlight and soft lower shade.
    for index, box in enumerate(boxes):
        mask = rounded_mask(box, radius)
        tile_layer = Image.new("RGBA", (S, S), (0, 0, 0, 0))
        grad = vertical_gradient((255, 255, 255), (212, 231, 255), S, S)
        # Slight per-tile tint variation keeps the grid lively yet restrained.
        tints = [(0, 0, 0), (0, 8, 10), (6, 0, 14), (2, 6, 18)]
        tint = np.array(tints[index], dtype=float)
        grad = np.clip(grad + tint[None, None, :], 0, 255).astype("uint8")
        tile_layer = Image.fromarray(grad).convert("RGBA")
        tile_layer.putalpha(mask)
        image = Image.alpha_composite(image, tile_layer)

        # Inner highlight and hairline edge.
        edge = Image.new("RGBA", (S, S), (0, 0, 0, 0))
        ed = ImageDraw.Draw(edge)
        ed.rounded_rectangle(box, radius=radius, outline=(255, 255, 255, 220), width=10)
        ed.rounded_rectangle((box[0] + 14, box[1] + 14, box[2] - 14, box[3] - 14), radius=max(1, radius - 12), outline=(255, 255, 255, 70), width=6)
        image = Image.alpha_composite(image, Image.composite(edge, Image.new("RGBA", (S, S), (0, 0, 0, 0)), mask))

        # Subtle specular arc at the top-left of each tile.
        sheen = Image.new("RGBA", (S, S), (0, 0, 0, 0))
        sh = ImageDraw.Draw(sheen)
        sh.arc((box[0] + S * 0.020, box[1] + S * 0.020, box[2] - S * 0.020, box[3] - S * 0.020), 195, 255, fill=(255, 255, 255, 160), width=14)
        sheen = sheen.filter(ImageFilter.GaussianBlur(S * 0.006))
        image = Image.alpha_composite(image, Image.composite(sheen, Image.new("RGBA", (S, S), (0, 0, 0, 0)), mask))

    # A small four-point sparkle at the upper-right of the grid signals "new app".
    sparkle_cx = left + total + S * 0.004
    sparkle_cy = top + S * 0.004
    arm = S * 0.070
    waist = S * 0.018
    star = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    sd = ImageDraw.Draw(star)
    points = []
    for i in range(8):
        angle = -np.pi / 2 + i * np.pi / 4
        r = arm if i % 2 == 0 else waist
        points.append((sparkle_cx + np.cos(angle) * r, sparkle_cy + np.sin(angle) * r))
    star_glow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    ImageDraw.Draw(star_glow).polygon(points, fill=(173, 226, 255, 190))
    star_glow = star_glow.filter(ImageFilter.GaussianBlur(S * 0.022))
    image = Image.alpha_composite(image, star_glow)
    sd.polygon(points, fill=(255, 255, 255, 255))
    star_soft = star.filter(ImageFilter.GaussianBlur(S * 0.003))
    image = Image.alpha_composite(image, star_soft)
    image = Image.alpha_composite(image, star)
    # Tiny centre dot for crispness at small sizes.
    dot = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    dd = ImageDraw.Draw(dot)
    r = S * 0.011
    dd.ellipse((sparkle_cx - r, sparkle_cy - r, sparkle_cx + r, sparkle_cy + r), fill=(255, 255, 255, 255))
    image = Image.alpha_composite(image, dot)

    out = image.convert("RGB").resize((1024, 1024), Image.Resampling.LANCZOS)
    out.save(OUT, "PNG", optimize=True)
    print(f"Wrote {OUT} ({out.mode}, {out.size[0]}x{out.size[1]})")


if __name__ == "__main__":
    main()
