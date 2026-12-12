"""Draws Ink's app icon (the vermilion seal stamped with 印) and writes every
platform's icon files from it.

    python tools/make_icons.py

Writes assets/icon/ink.png (1024px master), windows/runner/resources/app_icon.ico,
web/favicon.png + web/icons/*, and android mipmaps if the android folder exists.
"""
import math
import os
import sys

from PIL import Image, ImageDraw, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SEAL = (217, 87, 59, 255)  # InkPalette.night.seal
BONE = (250, 244, 232, 255)
CANVAS = (14, 13, 11, 255)  # InkPalette.night.canvas
GLYPH_FONTS = [r"C:\Windows\Fonts\yumindb.ttf", r"C:\Windows\Fonts\YuMincho.ttc", r"C:\Windows\Fonts\simsun.ttc"]


def seal_path(size, margin):
    """The wobbling rounded square of a stamped seal, as in brand.dart's _SealPainter."""
    w = size - 2 * margin
    r = w * .14
    steps = 48
    pts = []

    def j(i, side):
        return (math.sin(i * .41 + side * 1.7) * .6 + math.sin(i * .97 + side) * .4) * w * .007

    def corner(cx, cy, a0):
        for k in range(1, 8):
            a = a0 + math.pi / 2 * k / 8
            pts.append((cx + math.cos(a) * r, cy + math.sin(a) * r))

    o = margin
    for i in range(steps + 1):
        pts.append((o + r + (w - 2 * r) * i / steps, o + j(i, 0)))
    corner(o + w - r, o + r, -math.pi / 2)
    for i in range(steps + 1):
        pts.append((o + w + j(i, 1), o + r + (w - 2 * r) * i / steps))
    corner(o + w - r, o + w - r, 0)
    for i in range(steps + 1):
        pts.append((o + w - r - (w - 2 * r) * i / steps, o + w + j(i, 2)))
    corner(o + r, o + w - r, math.pi / 2)
    for i in range(steps + 1):
        pts.append((o + j(i, 3), o + w - r - (w - 2 * r) * i / steps))
    corner(o + r, o + r, math.pi)
    return pts


def glyph_font(px):
    for f in GLYPH_FONTS:
        if os.path.exists(f):
            return ImageFont.truetype(f, px)
    sys.exit("no CJK font found for 印")


def draw_glyph(img, box_px, scale=.66, bold=.022):
    size = img.width
    d = ImageDraw.Draw(img)
    font = glyph_font(int(box_px * scale))
    sw = max(1, int(box_px * bold))
    l, t, r, b = d.textbbox((0, 0), "印", font=font, stroke_width=sw)
    x = (size - (r - l)) / 2 - l
    y = (size - (b - t)) / 2 - t
    d.text((x, y), "印", font=font, fill=BONE, stroke_width=sw, stroke_fill=BONE)


def seal_icon(size=1024, margin_frac=.06):
    """The seal on transparent ground: desktop and favicon."""
    big = size * 2
    img = Image.new("RGBA", (big, big), (0, 0, 0, 0))
    m = big * margin_frac
    ImageDraw.Draw(img).polygon(seal_path(big, m), fill=SEAL)
    draw_glyph(img, big - 2 * m)
    return img.resize((size, size), Image.LANCZOS)


def glyph_only(size, box_frac):
    """印 alone on transparent ground: Android adaptive foreground."""
    big = size * 2
    img = Image.new("RGBA", (big, big), (0, 0, 0, 0))
    draw_glyph(img, big * box_frac)
    return img.resize((size, size), Image.LANCZOS)


def save(img, *parts):
    path = os.path.join(ROOT, *parts)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    img.save(path)
    print("wrote", os.path.relpath(path, ROOT))


def main():
    master = seal_icon(1024)
    save(master, "assets", "icon", "ink.png")

    # Windows: the exe, taskbar, title bar and Alt-Tab all use this.
    ico = os.path.join(ROOT, "windows", "runner", "resources", "app_icon.ico")
    seal_icon(256, .04).save(ico, sizes=[(16, 16), (20, 20), (24, 24), (32, 32), (40, 40), (48, 48), (64, 64), (128, 128), (256, 256)])
    print("wrote", os.path.relpath(ico, ROOT))

    # Web.
    save(seal_icon(64, .04), "web", "favicon.png")
    for n in (192, 512):
        save(seal_icon(n), "web", "icons", f"Icon-{n}.png")
        full = Image.new("RGBA", (n, n), SEAL)
        full.alpha_composite(glyph_only(n, .62))
        save(full, "web", "icons", f"Icon-maskable-{n}.png")

    # Android: legacy square icons plus an adaptive icon (seal colour behind 印).
    res = os.path.join(ROOT, "android", "app", "src", "main", "res")
    if os.path.isdir(res):
        for name, px in {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}.items():
            save(seal_icon(px, .08), "android", "app", "src", "main", "res", f"mipmap-{name}", "ic_launcher.png")
            fg = px * 108 // 48
            save(glyph_only(fg, .42), "android", "app", "src", "main", "res", f"mipmap-{name}", "ic_launcher_foreground.png")
        adaptive = os.path.join(res, "mipmap-anydpi-v26")
        os.makedirs(adaptive, exist_ok=True)
        with open(os.path.join(adaptive, "ic_launcher.xml"), "w", encoding="utf-8") as f:
            f.write('<?xml version="1.0" encoding="utf-8"?>\n'
                    '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
                    '    <background android:drawable="@color/ic_launcher_background"/>\n'
                    '    <foreground android:drawable="@mipmap/ic_launcher_foreground"/>\n'
                    '    <monochrome android:drawable="@mipmap/ic_launcher_foreground"/>\n'
                    '</adaptive-icon>\n')
        values = os.path.join(res, "values")
        os.makedirs(values, exist_ok=True)
        with open(os.path.join(values, "ic_launcher_background.xml"), "w", encoding="utf-8") as f:
            f.write('<?xml version="1.0" encoding="utf-8"?>\n<resources>\n'
                    '    <color name="ic_launcher_background">#D9573B</color>\n</resources>\n')
        print("wrote android adaptive icon")


if __name__ == "__main__":
    main()
