#!/usr/bin/env python3
"""Process generated art sheets for LUNEX: ETERNAL KNIGHT.

Raw sheets live in ArtSource/raw/, processed PNGs go to GodotProject/assets/.
Magenta (#FF00FF) sheets are chroma-keyed with feathering + despill, each cell
is trimmed to its alpha bbox (with padding) and scaled to ~512px height.
VFX cells keep their black background (additive blending in Godot).
Portraits/icons are exported as squares. Missing raw files are skipped.
"""
from pathlib import Path
import numpy as np
from PIL import Image, ImageFilter

ROOT = Path(__file__).resolve().parents[1]
RAW = ROOT / "ArtSource" / "raw"
OUT = ROOT / "GodotProject" / "assets"
OUT.mkdir(parents=True, exist_ok=True)


def find_raw(stem):
    for ext in (".webp", ".png", ".jpg", ".jpeg"):
        p = RAW / f"{stem}{ext}"
        if p.exists():
            return p
    return None


def chroma_magenta(img: Image.Image) -> Image.Image:
    """Magenta -> transparency with soft edge and despill."""
    a = np.asarray(img.convert("RGB")).astype(np.int32)
    r, g, b = a[..., 0], a[..., 1], a[..., 2]
    # How magenta is the pixel: both R and B far above G.
    m = np.minimum(r, b) - g
    # alpha: fully opaque below m=35, fully transparent above m=110,
    # but only where the pixel is actually bright magenta-ish.
    bright = (r > 90) & (b > 90)
    alpha = np.where(bright, np.clip(255 - (m - 35) * 255 // 75, 0, 255), 255)
    # Despill: pull excess magenta out of semi/edge pixels.
    spill = np.clip(m - 20, 0, None)
    strength = np.where(alpha < 255, spill, np.clip(spill - 60, 0, None))
    r2 = np.clip(r - strength, 0, 255)
    b2 = np.clip(b - strength, 0, 255)
    out = np.dstack([r2, g, b2, alpha]).astype(np.uint8)
    im = Image.fromarray(out, "RGBA")
    # Feather alpha slightly to kill hard fringes.
    alpha_im = im.split()[3].filter(ImageFilter.GaussianBlur(0.6))
    im.putalpha(alpha_im)
    return im


def cells(img: Image.Image, cols: int, rows: int):
    w, h = img.size
    for row in range(rows):
        for col in range(cols):
            yield img.crop((col * w // cols, row * h // rows,
                            (col + 1) * w // cols, (row + 1) * h // rows))


def trim_pad(img: Image.Image, pad=12, target_h=512):
    bbox = img.split()[3].point(lambda v: 255 if v > 16 else 0).getbbox()
    if bbox:
        x0 = max(0, bbox[0] - pad); y0 = max(0, bbox[1] - pad)
        x1 = min(img.width, bbox[2] + pad); y1 = min(img.height, bbox[3] + pad)
        img = img.crop((x0, y0, x1, y1))
    if target_h and img.height != target_h:
        scale = target_h / img.height
        img = img.resize((max(1, round(img.width * scale)), target_h),
                         Image.LANCZOS)
    return img


def square(img: Image.Image, size):
    img = img.convert("RGB")
    s = min(img.size)
    img = img.crop(((img.width - s) // 2, (img.height - s) // 2,
                    (img.width + s) // 2, (img.height + s) // 2))
    return img.resize((size, size), Image.LANCZOS)


def process_sheet(stem, prefix, cols=4, rows=2, mode="chroma", size=512):
    src = find_raw(stem)
    if not src:
        print(f"skip {stem}: raw not found")
        return []
    img = Image.open(src)
    done = []
    for i, cell in enumerate(cells(img, cols, rows)):
        if mode == "chroma":
            out = trim_pad(chroma_magenta(cell), target_h=size)
        elif mode == "black":  # VFX: keep black bg for additive blending
            out = square(cell, size).convert("RGB")
        elif mode == "square":
            out = square(cell, size)
        path = OUT / f"{prefix}_{i}.png"
        out.save(path, optimize=True)
        done.append((path.name, out.size, path.stat().st_size))
        print(path.name, out.size, path.stat().st_size)
    return done


def main():
    results = []
    # Title art: center-crop to 9:16, export 1080x1920.
    src = find_raw("title_art")
    if src:
        img = Image.open(src).convert("RGB")
        target = 9 / 16
        w, h = img.size
        if w / h > target:
            nw = int(h * target); img = img.crop(((w - nw) // 2, 0, (w + nw) // 2, h))
        else:
            nh = int(w / target); img = img.crop((0, (h - nh) // 2, w, (h + nh) // 2))
        img = img.resize((1080, 1920), Image.LANCZOS)
        p = OUT / "title_art.png"; img.save(p, optimize=True)
        results.append((p.name, img.size, p.stat().st_size)); print(p.name, img.size)
    results += process_sheet("hero_paladin_sheet", "hero")
    results += process_sheet("monsters_sheet", "monster")
    results += process_sheet("props_sheet", "prop")
    results += process_sheet("vfx_sheet", "vfx", mode="black")
    results += process_sheet("portraits_sheet", "portrait", cols=2, rows=2,
                             mode="square", size=512)
    results += process_sheet("icons_sheet", "icon", mode="square", size=256)
    src = find_raw("ground_texture")
    if src:
        img = Image.open(src).convert("RGB").resize((1024, 1024), Image.LANCZOS)
        p = OUT / "ground.png"; img.save(p, optimize=True)
        results.append((p.name, img.size, p.stat().st_size)); print(p.name, img.size)
    print(f"total processed: {len(results)}")


if __name__ == "__main__":
    main()
