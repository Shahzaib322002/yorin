"""Outlines the lockup subtitle "夜輪 · YOH-rin" into SVG path data, so the SVG lockups need no font.

夜輪 comes from Zen Kaku Gothic New (the site's subset), the rest from Outfit at weight 500, the same
fallback order as the apps' --font-jp. Letter-spacing 0.12em as in the desktop welcome screen.
Prints JSON: {"d": <path in em/1000 units, baseline at y=0>, "width": <advance>, "top": <cap top, negative>}.
Usage: python3 text2path.py <fonts dir>
"""
import json
import sys
from pathlib import Path

from fontTools.pens.recordingPen import DecomposingRecordingPen
from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.transformPen import TransformPen
from fontTools.ttLib import TTFont
from fontTools.varLib.instancer import instantiateVariableFont

fonts = Path(sys.argv[1])
zen = TTFont(fonts / "ZenKakuGothicNew-Medium-subset.woff")
outfit = instantiateVariableFont(TTFont(fonts / "Outfit-Variable.woff"), {"wght": 500})

TEXT = "夜輪 · YOH-rin"
SPACING = 120  # 0.12em at 1000 units/em

pen = SVGPathPen(None)
x = 0.0
for ch in TEXT:
    font = zen if ord(ch) in zen.getBestCmap() else outfit
    upm = font["head"].unitsPerEm
    scale = 1000 / upm
    name = font.getBestCmap()[ord(ch)]
    gs = font.getGlyphSet()
    glyph = gs[name]
    # Font units are y-up; SVG is y-down with the baseline at 0. Components are flattened per font.
    rec = DecomposingRecordingPen(gs)
    glyph.draw(rec)
    rec.replay(TransformPen(pen, (scale, 0, 0, -scale, x, 0)))
    x += glyph.width * scale + SPACING
x -= SPACING

cap = outfit["OS/2"].sCapHeight
print(json.dumps({"d": pen.getCommands(), "width": round(x, 2), "top": -cap}))
