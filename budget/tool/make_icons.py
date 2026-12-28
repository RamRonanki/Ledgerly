"""Ledgerly icon: a gold rupee coin with a sparkle on deep teal."""
import sys, os
from PIL import Image, ImageDraw, ImageFont, ImageFilter

ROOT = sys.argv[1]  # budget/
RES = os.path.join(ROOT, "android/app/src/main/res")
S = 2048  # master size (adaptive canvas = 108dp)

TEAL_TOP = (16, 122, 110)
TEAL_BOTTOM = (8, 74, 70)
GOLD_RIM = (196, 140, 28)
GOLD = (246, 196, 72)
GOLD_LIGHT = (255, 223, 128)
GLYPH = (128, 86, 10)
FONT = "C:/Windows/Fonts/segoeuib.ttf"


def background(size):
    img = Image.new("RGB", (size, size))
    d = ImageDraw.Draw(img)
    for y in range(size):
        t = y / (size - 1)
        c = tuple(round(a + (b - a) * t) for a, b in zip(TEAL_TOP, TEAL_BOTTOM))
        d.line([(0, y), (size, y)], fill=c)
    return img.convert("RGBA")


def star(d, cx, cy, r, fill, thin=0.22):
    """Four-point sparkle."""
    pts = []
    import math
    for i in range(8):
        ang = math.pi / 4 * i - math.pi / 2
        rad = r if i % 2 == 0 else r * thin
        pts.append((cx + rad * math.cos(ang), cy + rad * math.sin(ang)))
    d.polygon(pts, fill=fill)


def glyph(d, cx, cy, height, fill):
    font = ImageFont.truetype(FONT, int(height))
    box = d.textbbox((0, 0), "₹", font=font)
    w, h = box[2] - box[0], box[3] - box[1]
    d.text((cx - w / 2 - box[0], cy - h / 2 - box[1]), "₹", font=font, fill=fill)


def foreground(mono=False):
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    cx, cy = S * 0.48, S * 0.53
    r = S * 0.255  # inside the 66dp safe zone
    if mono:
        from PIL import ImageChops
        white = (255, 255, 255, 255)
        coin = Image.new("L", (S, S), 0)
        ImageDraw.Draw(coin).ellipse([cx - r, cy - r, cx + r, cy + r], fill=255)
        hole = Image.new("L", (S, S), 0)
        hd = ImageDraw.Draw(hole)
        hd.ellipse([cx - r * 0.80, cy - r * 0.80, cx + r * 0.80, cy + r * 0.80], outline=255, width=int(S * 0.012))
        glyph(hd, cx, cy, r * 1.05, 255)
        img = Image.new("RGBA", (S, S), white)
        img.putalpha(ImageChops.subtract(coin, hole))
        d = ImageDraw.Draw(img)
        star(d, cx + r * 0.80, cy - r * 0.86, S * 0.062, white)
        star(d, cx + r * 1.16, cy - r * 0.40, S * 0.026, white)
        return img
    # soft shadow
    sh = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    ImageDraw.Draw(sh).ellipse([cx - r, cy - r + S * 0.02, cx + r, cy + r + S * 0.02], fill=(0, 0, 0, 90))
    img.alpha_composite(sh.filter(ImageFilter.GaussianBlur(S * 0.02)))
    d = ImageDraw.Draw(img)
    d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=GOLD_RIM)
    ri = r * 0.88
    d.ellipse([cx - ri, cy - ri, cx + ri, cy + ri], fill=GOLD)
    # highlight on the upper-left of the face
    from PIL import ImageChops
    a = Image.new("L", (S, S), 0)
    ImageDraw.Draw(a).ellipse([cx - ri * 0.85, cy - ri * 0.9, cx + ri * 0.3, cy + ri * 0.05], fill=140)
    a = a.filter(ImageFilter.GaussianBlur(S * 0.03))
    mask = Image.new("L", (S, S), 0)
    ImageDraw.Draw(mask).ellipse([cx - ri, cy - ri, cx + ri, cy + ri], fill=255)
    hl = Image.new("RGBA", (S, S), GOLD_LIGHT + (255,))
    hl.putalpha(ImageChops.multiply(a, mask))
    img.alpha_composite(hl)
    d = ImageDraw.Draw(img)
    rr = r * 0.78
    d.ellipse([cx - rr, cy - rr, cx + rr, cy + rr], outline=GOLD_RIM, width=int(S * 0.008))
    glyph(d, cx, cy, r * 1.05, GLYPH)
    # sparkles
    star(d, cx + r * 0.80, cy - r * 0.86, S * 0.062, (255, 255, 255, 255))
    star(d, cx + r * 1.16, cy - r * 0.40, S * 0.026, (255, 244, 200, 255))
    return img


fg = foreground()
mono = foreground(mono=True)
bg = background(S)
full = bg.copy()
full.alpha_composite(fg)


def save(img, path, size, mode="RGBA"):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    img.resize((size, size), Image.LANCZOS).convert(mode).save(path, optimize=True)


def legacy(size):
    # Launcher icon for old Android: the full adaptive art, cropped and circled
    crop = int(S * 0.16)
    art = full.crop((crop, crop, S - crop, S - crop))
    m = Image.new("L", art.size, 0)
    ImageDraw.Draw(m).ellipse([0, 0, art.size[0] - 1, art.size[1] - 1], fill=255)
    out = Image.new("RGBA", art.size, (0, 0, 0, 0))
    out.paste(art, (0, 0), m)
    return out.resize((size, size), Image.LANCZOS)


for dpi, legacy_size in [("mdpi", 48), ("hdpi", 72), ("xhdpi", 96), ("xxhdpi", 144), ("xxxhdpi", 192)]:
    adaptive = legacy_size * 108 // 48
    base = os.path.join(RES, "mipmap-" + dpi)
    save(bg, os.path.join(base, "ic_launcher_background.png"), adaptive, "RGB")
    save(fg, os.path.join(base, "ic_launcher_foreground.png"), adaptive)
    save(mono, os.path.join(base, "ic_launcher_monochrome.png"), adaptive)
    legacy(legacy_size).save(os.path.join(base, "ic_launcher.png"), optimize=True)

# Notification icon: white silhouette, tightly framed
crop = int(S * 0.15)
note = mono.crop((crop, crop, S - crop, S - crop))
for p in ["android/app/src/main/res/drawable/notification_icon_android2.png",
          "assets/icon/notification_icon_android2.png",
          "assets/icon/notification_icon_android.png"]:
    note.resize((128, 128), Image.LANCZOS).save(os.path.join(ROOT, p), optimize=True)

# In-app and web logos
rounded = legacy(1000)
rounded.save(os.path.join(ROOT, "assets/icon/icon.png"), optimize=True)
rounded.resize((200, 200), Image.LANCZOS).save(os.path.join(ROOT, "assets/icon/icon-small.png"), optimize=True)
for name, size in [("Icon.png", 1000), ("Icon-512.png", 512), ("Icon-192.png", 192)]:
    rounded.resize((size, size), Image.LANCZOS).save(os.path.join(ROOT, "web/icons", name), optimize=True)
rounded.resize((16, 16), Image.LANCZOS).save(os.path.join(ROOT, "web/favicon.png"))
# iOS icons: opaque squares (iOS rounds them itself), at the sizes Xcode lists
import glob
c = int(S * 0.16)
square = full.crop((c, c, S - c, S - c)).convert("RGB")
for p in glob.glob(os.path.join(ROOT, "ios/Runner/Assets.xcassets/AppIcon.appiconset/*.png")):
    size = Image.open(p).size
    square.resize(size, Image.LANCZOS).save(p, optimize=True)
for p in glob.glob(os.path.join(ROOT, "ios/Runner/Assets.xcassets/LaunchImage.imageset/*.png")):
    size = Image.open(p).size
    side = min(size)
    canvas = Image.new("RGBA", size, (0, 0, 0, 0))
    canvas.paste(rounded.resize((side, side), Image.LANCZOS), ((size[0] - side) // 2, (size[1] - side) // 2))
    canvas.save(p, optimize=True)
# Preview for the person
prev = Image.new("RGBA", (1200, 420), (245, 245, 245, 255))
prev.alpha_composite(legacy(360), (30, 30))
sq = full.resize((360, 360), Image.LANCZOS)
m = Image.new("L", (360, 360), 0)
ImageDraw.Draw(m).rounded_rectangle([0, 0, 359, 359], radius=80, fill=255)
prev.paste(sq, (420, 30), m)
dark = Image.new("RGBA", (360, 360), (30, 30, 30, 255))
dark.alpha_composite(mono.resize((360, 360), Image.LANCZOS))
prev.paste(dark, (810, 30))
prev.convert("RGB").save(sys.argv[2])
print("ok")
