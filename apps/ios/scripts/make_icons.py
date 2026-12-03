"""Renders the iOS app icons from TachiyomiJ2K's launcher resources.

The glyph comes from J2K's monochrome adaptive-icon vector (drawable/ic_tachi_monochrome_launcher.xml),
whose path data is flattened to polygons here and rasterised with 4x supersampling. The glyph fill
texture is J2K's ic_launcher_background.png.

usage: python3 -I make_icons.py <j2k res dir> <asset catalog> <preview folder> <contact sheet png>
"""

import math
import re
import sys
import xml.etree.ElementTree as ET

from PIL import Image, ImageChops, ImageDraw, ImageFilter

RES, OUT, PREVIEW = sys.argv[1], sys.argv[2], sys.argv[3]
SIZE = 1024
SS = 4  # supersampling
NAVY = (4, 38, 77)
J2K_BLUE = (70, 137, 236)
ANDROID = "{http://schemas.android.com/apk/res/android}"


def tokens(d):
    for match in re.finditer(r"[MmLlHhVvCcSsZz]|-?\d*\.?\d+(?:e-?\d+)?", d):
        yield match.group(0)


def cubic(p0, p1, p2, p3, steps=24):
    pts = []
    for i in range(1, steps + 1):
        t = i / steps
        u = 1 - t
        pts.append((
            u**3 * p0[0] + 3 * u * u * t * p1[0] + 3 * u * t * t * p2[0] + t**3 * p3[0],
            u**3 * p0[1] + 3 * u * u * t * p1[1] + 3 * u * t * t * p2[1] + t**3 * p3[1],
        ))
    return pts


def parse_path(d):
    """Returns a list of polygons (subpaths) in viewport units."""
    toks = list(tokens(d))
    i = 0
    polys, cur = [], []
    x = y = 0.0
    start = (0.0, 0.0)
    last_ctrl = None
    cmd = None

    def num():
        nonlocal i
        v = float(toks[i])
        i += 1
        return v

    while i < len(toks):
        if re.fullmatch(r"[A-Za-z]", toks[i]):
            cmd = toks[i]
            i += 1
        rel = cmd.islower()
        c = cmd.upper()
        if c == "Z":
            if cur:
                polys.append(cur)
            cur = []
            x, y = start
            last_ctrl = None
            continue
        ox, oy = (x, y) if rel else (0.0, 0.0)
        if c == "M":
            x, y = ox + num(), oy + num()
            if cur:
                polys.append(cur)
            cur = [(x, y)]
            start = (x, y)
            cmd = "l" if rel else "L"
            last_ctrl = None
        elif c == "L":
            x, y = ox + num(), oy + num()
            cur.append((x, y))
            last_ctrl = None
        elif c == "H":
            x = ox + num()
            cur.append((x, y))
            last_ctrl = None
        elif c == "V":
            y = (y if rel else 0.0) + num()
            cur.append((x, y))
            last_ctrl = None
        elif c == "C":
            p1 = (ox + num(), oy + num())
            p2 = (ox + num(), oy + num())
            p3 = (ox + num(), oy + num())
            cur.extend(cubic((x, y), p1, p2, p3))
            last_ctrl = p2
            x, y = p3
        elif c == "S":
            p1 = (2 * x - last_ctrl[0], 2 * y - last_ctrl[1]) if last_ctrl else (x, y)
            p2 = (ox + num(), oy + num())
            p3 = (ox + num(), oy + num())
            cur.extend(cubic((x, y), p1, p2, p3))
            last_ctrl = p2
            x, y = p3
    if cur:
        polys.append(cur)
    return polys


def glyph_polygons():
    tree = ET.parse(f"{RES}/drawable/ic_tachi_monochrome_launcher.xml")
    polys = []
    for path in tree.getroot().iter("path"):
        polys.extend(parse_path(path.get(ANDROID + "pathData")))
    return polys


POLYS = glyph_polygons()
XS = [p[0] for poly in POLYS for p in poly]
YS = [p[1] for poly in POLYS for p in poly]
BBOX = (min(XS), min(YS), max(XS), max(YS))


def glyph_mask(width_fraction):
    """The glyph as an L mask, centred, its width a fraction of the canvas."""
    big = SIZE * SS
    gw, gh = BBOX[2] - BBOX[0], BBOX[3] - BBOX[1]
    scale = big * width_fraction / gw
    ox = (big - gw * scale) / 2 - BBOX[0] * scale
    oy = (big - gh * scale) / 2 - BBOX[1] * scale
    mask = Image.new("L", (big, big), 0)
    draw = ImageDraw.Draw(mask)
    for poly in POLYS:
        draw.polygon([(ox + px * scale, oy + py * scale) for px, py in poly], fill=255)
    return mask.resize((SIZE, SIZE), Image.LANCZOS)


def vertical_gradient(top, bottom):
    img = Image.new("RGB", (SIZE, SIZE))
    draw = ImageDraw.Draw(img)
    for row in range(SIZE):
        t = row / (SIZE - 1)
        draw.line([(0, row), (SIZE, row)], fill=tuple(round(a + (b - a) * t) for a, b in zip(top, bottom)))
    return img


def texture():
    tex = Image.open(f"{RES}/mipmap-xxxhdpi/ic_launcher_background.png").convert("RGB")
    return tex.resize((SIZE, SIZE), Image.BICUBIC).filter(ImageFilter.GaussianBlur(1.2))


def shadow(mask, opacity=0.35, blur=18, dy=10):
    sh = Image.new("L", mask.size, 0)
    sh.paste(mask, (0, dy))
    sh = sh.filter(ImageFilter.GaussianBlur(blur))
    return sh.point(lambda v: round(v * opacity))


def compose(background, fill, mask, with_shadow=True):
    img = background.convert("RGB")
    if with_shadow:
        img = Image.composite(Image.new("RGB", img.size, (0, 0, 0)), img, shadow(mask))
    return Image.composite(fill.convert("RGB"), img, mask)


def save(img, name, folder):
    import os

    os.makedirs(folder, exist_ok=True)
    img.save(f"{folder}/{name}.png", optimize=True)


GLYPH_WIDTH = 0.56
mask = glyph_mask(GLYPH_WIDTH)
tex = texture()

# Default: textured glyph on a full-bleed navy background.
dark_bg = vertical_gradient((10, 54, 104), (3, 28, 58))
default = compose(dark_bg, tex, mask)

# iOS 18 dark appearance: the glyph alone on transparency; the system draws the dark backdrop.
dark_variant = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
dark_variant.paste(tex.convert("RGBA"), (0, 0), mask)

# iOS 18 tinted appearance: greyscale glyph on black.
tinted = Image.composite(Image.new("RGB", (SIZE, SIZE), (255, 255, 255)), Image.new("RGB", (SIZE, SIZE), (0, 0, 0)), mask)

# Alternate: light.
light = compose(vertical_gradient((255, 255, 255), (232, 238, 247)), Image.new("RGB", (SIZE, SIZE), NAVY), mask, False)

# Alternate: blue (J2K's launcher blue) with a white glyph.
blue = compose(vertical_gradient((92, 156, 245), (38, 104, 214)), Image.new("RGB", (SIZE, SIZE), (255, 255, 255)), mask)

# Alternate: the classic J2K adaptive launcher icon, full bleed (background + foreground layers).
classic = Image.open(f"{RES}/mipmap-xxxhdpi/ic_launcher_background.png").convert("RGBA")
classic.alpha_composite(Image.open(f"{RES}/mipmap-xxxhdpi/ic_launcher_foreground.png").convert("RGBA"))
# Crop the adaptive 108dp canvas to its 72dp safe zone's outer 90dp, as launchers do.
inset = round(432 * 9 / 108)
classic = classic.crop((inset, inset, 432 - inset, 432 - inset)).resize((SIZE, SIZE), Image.LANCZOS).convert("RGB")

save(default, "AppIcon", f"{OUT}/AppIcon.appiconset")
save(dark_variant, "AppIcon-Dark", f"{OUT}/AppIcon.appiconset")
save(tinted, "AppIcon-Tinted", f"{OUT}/AppIcon.appiconset")
save(light, "AppIconLight", f"{OUT}/AppIconLight.appiconset")
save(blue, "AppIconBlue", f"{OUT}/AppIconBlue.appiconset")
save(classic, "AppIconClassic", f"{OUT}/AppIconClassic.appiconset")

# Small previews for the in-app picker (alternate icons can't be read back from the bundle).
for name, img in [("Default", default), ("Light", light), ("Blue", blue), ("Classic", classic)]:
    save(img.resize((180, 180), Image.LANCZOS), f"IconPreview{name}", f"{PREVIEW}/IconPreview{name}.imageset")

# A contact sheet with iOS's rounded mask for visual checking.
sheet = Image.new("RGB", (5 * 300 + 60, 360), (40, 40, 40))
radius = round(256 * 0.2237)
rmask = Image.new("L", (256, 256), 0)
ImageDraw.Draw(rmask).rounded_rectangle((0, 0, 255, 255), radius=radius, fill=255)
dark_preview = compose(vertical_gradient((40, 40, 46), (12, 12, 14)), tex, mask, False)
for idx, img in enumerate([default, dark_preview, light, blue, classic]):
    sheet.paste(img.resize((256, 256), Image.LANCZOS), (30 + idx * 300, 50), rmask)
sheet.save(sys.argv[4])
print("bbox", BBOX, "polys", len(POLYS))
