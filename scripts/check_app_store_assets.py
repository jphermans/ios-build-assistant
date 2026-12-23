#!/usr/bin/env python3
"""Validate App Store Connect metadata limits and prepared marketing assets."""
import json
import pathlib
import struct
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
STORE = ROOT / "docs" / "app-store"
META = STORE / "metadata.json"

def png_info(path: pathlib.Path):
    with path.open("rb") as f:
        sig = f.read(8)
        assert sig == b"\x89PNG\r\n\x1a\n", f"{path} is not a PNG"
        length, kind = struct.unpack(">I4s", f.read(8))
        assert kind == b"IHDR", f"{path} missing IHDR"
        data = f.read(length)
        w, h, bit_depth, color_type = struct.unpack(">IIBB", data[:10])
        return w, h, bit_depth, color_type

def main() -> int:
    errors = []
    meta = json.loads(META.read_text(encoding="utf-8"))
    limits = meta["limits"]
    locales = meta["locales"]
    for loc, fields in locales.items():
        for key, limit in limits.items():
            if key not in fields:
                errors.append(f"{loc}: missing {key}")
                continue
            value = fields[key]
            if len(value) > limit:
                errors.append(f"{loc}.{key}: {len(value)} chars > {limit}")
            if not value.strip():
                errors.append(f"{loc}.{key}: empty")
        if " " in fields.get("keywords", ""):
            errors.append(f"{loc}.keywords contains spaces")
        print(f"{loc}: " + ", ".join(f"{k}={len(fields[k])}/{limits[k]}" for k in limits if k in fields))

    icon = STORE / "screenshots" / meta["app"]["app_store_icon"]
    if not icon.exists():
        errors.append(f"missing app icon: {icon}")
    else:
        w, h, depth, color = png_info(icon)
        if (w, h) != (1024, 1024):
            errors.append(f"app icon size {w}x{h}, expected 1024x1024")
        if color == 6:
            errors.append("app icon has an alpha channel (color type 6); use RGB")
        print(f"app icon: {w}x{h}, color_type={color}, depth={depth}")

    expected = meta["screenshots"]["size"]
    for name in meta["screenshots"]["files"]:
        path = STORE / "screenshots" / name
        if not path.exists():
            errors.append(f"missing screenshot: {path}")
            continue
        w, h, depth, color = png_info(path)
        if [w, h] != expected:
            errors.append(f"{name}: {w}x{h}, expected {expected[0]}x{expected[1]}")
        if color == 6:
            errors.append(f"{name}: has an alpha channel; App Store screenshots must be opaque RGB")
        print(f"{name}: {w}x{h}, color_type={color}, depth={depth}")

    if errors:
        for e in errors:
            print("ERROR:", e)
        return 1
    print("All App Store metadata limits and screenshot/icon checks passed.")
    return 0

if __name__ == "__main__":
    sys.exit(main())
