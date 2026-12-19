#!/usr/bin/env python3
"""Install the bundled standard iOS app icon (1024 px, opaque RGB).

Used automatically when a New Project draft has no custom icon selected,
generated or supplied. The standard icon is the dark-slate iOS device with
the terminal prompt, matching Tools/icon-master-1024.png (also the app's own
icon master). Full-bleed square, no alpha and no baked-in rounded corners so
the iOS system squircle mask applies cleanly.
"""
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
MASTER = ROOT / "Tools/icon-master-1024.png"
OUT = ROOT / "App/Resources/DefaultAppIcon.png"


def main():
    image = Image.open(MASTER)
    if image.size != (1024, 1024):
        raise SystemExit(f"error: expected a 1024x1024 master icon, got {image.size}")
    out = image.convert("RGB")
    out.save(OUT, "PNG", optimize=True)
    print(f"Copied {MASTER.relative_to(ROOT)} → {OUT.relative_to(ROOT)} ({out.mode}, {out.size[0]}x{out.size[1]})")


if __name__ == "__main__":
    main()
