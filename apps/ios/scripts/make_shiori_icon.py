"""Draws the Shiori app icon: a white bookmark ribbon with 栞 knocked out, on plum.
usage: python3.11 -I shiori_icon.py <NotoSansJP variable ttf> <out dir>"""
import sys
from PIL import Image, ImageDraw, ImageFont, ImageFilter, ImageChops

FONT, OUT = sys.argv[1], sys.argv[2]
S = 1024
K = 4
W = S * K
TOP, BOTTOM = (0xA1, 0x4B, 0xB3), (0x76, 0x2C, 0x88)

def ribbon_mask():
    m = Image.new("L", (W, W), 0)
    d = ImageDraw.Draw(m)
    left, right = int(W * 0.285), int(W * 0.715)
    top, bottom, notch = int(W * 0.13), int(W * 0.88), int(W * 0.155)
    r = int(W * 0.045)
    cx = W // 2
    d.rounded_rectangle([left, top, right, bottom], radius=r, fill=255)
    # V notch at the bottom
    d.polygon([(left - 2, bottom + 2), (cx, bottom - notch), (right + 2, bottom + 2)], fill=0)
    return m

def glyph_mask():
    font = ImageFont.truetype(FONT, int(W * 0.33))
    try:
        font.set_variation_by_axes([900])
    except Exception:
        pass
    m = Image.new("L", (W, W), 0)
    d = ImageDraw.Draw(m)
    box = d.textbbox((0, 0), "栞", font=font)
    gw, gh = box[2] - box[0], box[3] - box[1]
    x = (W - gw) / 2 - box[0]
    y = W * 0.435 - gh / 2 - box[1]
    d.text((x, y), "栞", font=font, fill=255)
    return m

def gradient():
    g = Image.new("RGB", (1, 256))
    for i in range(256):
        t = i / 255
        g.putpixel((0, i), tuple(round(a + (b - a) * t) for a, b in zip(TOP, BOTTOM)))
    return g.resize((W, W))

ribbon = ribbon_mask()
glyph = glyph_mask()
mark = ImageChops.subtract(ribbon, glyph)

def down(img):
    return img.resize((S, S), Image.LANCZOS)

# Default: plum background, soft shadow, white ribbon with the kanji cut out.
bg = gradient().convert("RGBA")
shadow = Image.new("RGBA", (W, W), (40, 0, 50, 0))
shadow.putalpha(ribbon.filter(ImageFilter.GaussianBlur(W * 0.02)).point(lambda v: v * 0.35))
shadow = ImageChops.offset(shadow, 0, int(W * 0.012))
bg.alpha_composite(shadow)
white = Image.new("RGBA", (W, W), (255, 255, 255, 255))
white.putalpha(mark)
bg.alpha_composite(white)
down(bg.convert("RGB")).save(f"{OUT}/AppIcon.png")

# iOS dark: no background (iOS draws a dark one), ribbon in light plum.
dark = Image.new("RGBA", (W, W), (0, 0, 0, 0))
plum = Image.new("RGBA", (W, W), (0xD9, 0x9A, 0xE6, 255))
plum.putalpha(mark)
dark.alpha_composite(plum)
down(dark).save(f"{OUT}/AppIcon-Dark.png")

# iOS tinted: greyscale on black; iOS applies the user's tint.
tint = Image.new("RGB", (W, W), (0, 0, 0))
tint.paste((255, 255, 255), mask=mark)
down(tint).save(f"{OUT}/AppIcon-Tinted.png")

# Preview sheet: rounded icon at three sizes on light and dark.
sheet = Image.new("RGB", (1200, 520), (236, 238, 245))
dk = Image.new("RGB", (600, 520), (20, 22, 34))
sheet.paste(dk, (600, 0))
icon = Image.open(f"{OUT}/AppIcon.png")
for base in (0, 600):
    for size, x in ((300, 40), (120, 380), (58, 520)):
        im = icon.resize((size, size), Image.LANCZOS)
        mask = Image.new("L", (size * 4, size * 4), 0)
        ImageDraw.Draw(mask).rounded_rectangle([0, 0, size * 4 - 1, size * 4 - 1], radius=int(size * 4 * 0.2237), fill=255)
        sheet.paste(im, (base + x, 110 + (300 - size)), mask.resize((size, size), Image.LANCZOS))
sheet.save(f"{OUT}/preview.png")
print("ok")
