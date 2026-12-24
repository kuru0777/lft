"""LFT simgesini tek geometriden üretir: Windows .ico, Android katmanları, kurulum görselleri.

Çalıştır:  python design/icons/make_icon.py
Aynı şekil arayüzde lib/ui/mark.dart içinde çizilir; oranları birlikte değiştir.
"""
import math
from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[2]
BLUE, CREAM, PEACH = "#2231E6", "#FFF6EE", "#FFB59E"

# Yarıçapa göre oranlar
CORNER, SHIFT, GAP, ANGLE = 0.15, -0.36, 0.13, 90.0


def half(sign, radius, cx, cy):
    """Köşeleri yumuşatılmış yarım daire. sign=+1 soldaki (aşağı kayan), -1 sağdaki (yukarı kayan)."""
    q = CORNER * radius
    xc = math.sqrt((radius - q) ** 2 - q**2)
    pts = []

    def arc(ox, oy, r, a0, a1, n=90):
        for i in range(n + 1):
            a = a0 + (a1 - a0) * i / n
            pts.append((ox + r * math.cos(a), oy + r * math.sin(a)))

    tip = math.atan2(q, xc)
    arc(xc, q, q, -math.pi / 2, tip)
    arc(0, 0, radius, tip, math.pi - tip, 360)
    arc(-xc, q, q, math.pi - tip, 1.5 * math.pi)
    a = math.radians(ANGLE)
    out = []
    for x, y in pts:
        x, y = sign * (x + SHIFT * radius), sign * (y + GAP * radius / 2)
        # y yukarı; ekrana çevirirken işaret değişir
        out.append((cx + x * math.cos(a) - y * math.sin(a), cy - (x * math.sin(a) + y * math.cos(a))))
    return out


def draw_mark(img, radius, colors, scale):
    d = ImageDraw.Draw(img)
    c = img.width / 2
    for sign, color in ((1, colors[0]), (-1, colors[1])):
        d.polygon(half(sign, radius * scale, c, c), fill=color)


def render(size, mark, background=None, corner=0.0, colors=(CREAM, PEACH)):
    s = 8 if size <= 256 else 4
    img = Image.new("RGBA", (size * s, size * s), (0, 0, 0, 0))
    if background:
        ImageDraw.Draw(img).rounded_rectangle(
            (0, 0, size * s - 1, size * s - 1), radius=corner * size * s, fill=background)
    draw_mark(img, mark * size, colors, s)
    return img.resize((size, size), Image.LANCZOS)


def vector(color_top, color_bottom, size=108, radius=20.5):
    """Android VectorDrawable. Varsayılan: 108 dp tuval, şekil 66 dp güvenli alanın içinde."""
    paths = []
    for sign, color in ((1, color_top), (-1, color_bottom)):
        pts = half(sign, radius, size / 2, size / 2)[::3]
        data = "M" + "L".join(f"{x:.2f},{y:.2f}" for x, y in pts) + "Z"
        paths.append(f'    <path android:fillColor="{color}" android:pathData="{data}"/>')
    return ('<?xml version="1.0" encoding="utf-8"?>\n'
            '<vector xmlns:android="http://schemas.android.com/apk/res/android"\n'
            f'    android:width="{size}dp" android:height="{size}dp"\n'
            f'    android:viewportWidth="{size}" android:viewportHeight="{size}">\n'
            + "\n".join(paths) + "\n</vector>\n")


def main():
    icons = ROOT / "design/icons"
    render(1024, 0.285, BLUE).convert("RGB").save(icons / "master/app-icon.png")

    # Windows: küçük boyutlarda şekil kareyi daha çok doldurur. Her ekran ölçeğinin
    # (%100-%300) kendi boyutu var; yoksa Windows küçültür ve kenarlar bulanıklaşır.
    sizes = [16, 20, 24, 28, 30, 32, 36, 40, 48, 60, 64, 72, 80, 96, 128, 256]
    frames = [render(n, 0.315 if n <= 32 else 0.295, BLUE, 0.24) for n in sizes]
    frames[-1].save(ROOT / "windows/runner/resources/app_icon.ico",
                    sizes=[(n, n) for n in sizes], append_images=frames[:-1])

    res = ROOT / "android/app/src/main/res"
    for name, n in dict(mdpi=48, hdpi=72, xhdpi=96, xxhdpi=144, xxxhdpi=192).items():
        folder = res / f"mipmap-{name}"
        render(n, 0.285, BLUE, 0.24).save(folder / "ic_launcher.png")
    (res / "drawable").mkdir(exist_ok=True)
    (res / "drawable/ic_mark.xml").write_text(vector(CREAM, PEACH), "utf-8")
    (res / "drawable/ic_mark_mono.xml").write_text(vector("#FFFFFF", "#FFFFFF"), "utf-8")
    (res / "drawable/ic_notification.xml").write_text(vector("#FFFFFF", "#FFFFFF", 24, 7.8), "utf-8")
    anydpi = res / "mipmap-anydpi-v26"
    anydpi.mkdir(exist_ok=True)
    (anydpi / "ic_launcher.xml").write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
        '    <background android:drawable="@color/brand"/>\n'
        '    <foreground android:drawable="@drawable/ic_mark"/>\n'
        '    <monochrome android:drawable="@drawable/ic_mark_mono"/>\n'
        '</adaptive-icon>\n', "utf-8")
    (res / "values/colors.xml").write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n<resources>\n'
        f'    <color name="brand">{BLUE}</color>\n</resources>\n', "utf-8")

    # Windows'un Paylaş penceresi
    share = ROOT / "windows/share"
    for name, n in {"Logo44": 176, "Logo150": 300}.items():
        render(n, 0.295, BLUE, 0.24).save(share / f"{name}.png")

    # Kurulum sihirbazı
    out = ROOT / "windows/installer"
    out.mkdir(exist_ok=True)
    side = Image.new("RGB", (410, 797), BLUE)
    big = Image.new("RGBA", (900 * 2, 900 * 2), (0, 0, 0, 0))
    draw_mark(big, 270, (CREAM, PEACH), 2)
    big = big.resize((900, 900), Image.LANCZOS)
    side.paste(big, (-60, 60), big)
    side.save(out / "wizard.png")
    render(159, 0.295, BLUE, 0.24).save(out / "wizard-small.png")


if __name__ == "__main__":
    main()
