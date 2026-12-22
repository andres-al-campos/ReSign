# /// script
# requires-python = ">=3.11"
# dependencies = ["resvg_py"]
# ///
"""Draw the app icon: a pen nib partway through drawing a circle, a build being signed again.

Run it with `uv run dev/icon/draw.py`. Everything is drawn on a 90-unit tile with corners of 20,
Apple's icon shape near enough. 

- The circle starts at 12 o'clock and runs clockwise to the pen's tip, the way a progress ring
  does. A round line end sticks out past where the line starts, so the start is turned by the
  cap's own angle: what you see begins on the center line.
- The pen lies on top of the line with its tip on the line's end, at 45°.
- The nib's slit and hole are cut out, right through the tip.
- Up to 32 px the line is thicker and the slit wider, so neither blurs away.
"""
import json, math, pathlib
import resvg_py

TILE = 90


def tile(top, bottom):
    return (f'<defs><linearGradient id="tile" x2="0" y2="1"><stop stop-color="{top}"/>'
            f'<stop offset="1" stop-color="{bottom}"/></linearGradient></defs>'
            f'<rect width="{TILE}" height="{TILE}" rx="20" fill="url(#tile)"/>')


BLUE = ("#2F6FEB", "#173FA8")
SLIT = "#2153C4"                    # the blue behind the pen, so the line never shows through the slit
PEN_LIGHT, PEN_SHADE = "#E8F0FF", "#BFD3FA"
LINE_LIGHT, LINE_DEEP = "#7BF5B8", "#2BBF77"   # deepens toward the pen, like fresh ink
RADIUS, TIP_ANGLE = 31, 135         # degrees clockwise from 3 o'clock
LEFT = "M-2 0C-4-9-15-17-15-31C-15-37-10-41-8.5-46H0V0Z"
RIGHT = "M2 0C4-9 15-17 15-31C15-37 10-41 8.5-46H0V0Z"
SMALL_UP_TO = 32


def on_circle(angle):
    a = math.radians(angle)
    return TILE / 2 + RADIUS * math.cos(a), TILE / 2 + RADIUS * math.sin(a)


def icon(line, slit, hole):
    cap = math.degrees(math.asin(line / 2 / RADIUS))
    (x0, y0), (x1, y1), (tx, ty) = on_circle(270 + cap), on_circle(TIP_ANGLE - 2), on_circle(TIP_ANGLE)
    return (tile(*BLUE)
        + f'<defs><linearGradient id="line" x1="1" y1="0" x2="0" y2="1"><stop stop-color="{LINE_LIGHT}"/>'
          f'<stop offset="1" stop-color="{LINE_DEEP}"/></linearGradient>'
          f'<mask id="cut" maskUnits="userSpaceOnUse" x="-30" y="-60" width="60" height="70">'
          f'<rect x="-30" y="-60" width="60" height="70" fill="#fff"/>'
          f'<path d="M{-slit} 3V-26H{slit}V3Z" fill="#000"/><circle cy="-28" r="{hole}" fill="#000"/></mask></defs>'
        + f'<path d="M{x0:.2f} {y0:.2f}A{RADIUS} {RADIUS} 0 1 1 {x1:.2f} {y1:.2f}" fill="none" '
          f'stroke="url(#line)" stroke-width="{line}" stroke-linecap="round"/>'
        + f'<g transform="translate({tx:.2f} {ty:.2f}) rotate(45) scale(.92)">'
          f'<path d="{LEFT}{RIGHT}" fill="{SLIT}"/>'
          f'<g mask="url(#cut)"><path d="{LEFT}" fill="{PEN_LIGHT}"/><path d="{RIGHT}" fill="{PEN_SHADE}"/></g>'
          f'<rect x="-10" y="-53" width="20" height="6.5" rx="2.2" fill="{PEN_LIGHT}"/></g>')


BIG = icon(line=5.5, slit=1.05, hole=4.2)
SMALL = icon(line=7, slit=1.5, hole=4.6)


def svg(body, size, margin=100):
    """The tile on Apple's grid: an 824 body centered on 1024."""
    k = (1024 - 2 * margin) / TILE
    text = (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024">'
            f'<g transform="translate({margin} {margin}) scale({k:.4f})">{body}</g></svg>')
    return bytes(resvg_py.svg_to_bytes(svg_string=text, width=size, height=size))


out = pathlib.Path(__file__).resolve().parents[2] / "Sources/Assets.xcassets/AppIcon.appiconset"
out.mkdir(parents=True, exist_ok=True)
images = []
for pt in (16, 32, 128, 256, 512):
    for scale in (1, 2):
        name = f"icon_{pt}x{pt}{'@2x' if scale == 2 else ''}.png"
        (out / name).write_bytes(svg(BIG if pt * scale > SMALL_UP_TO else SMALL, pt * scale))
        images.append({"idiom": "mac", "size": f"{pt}x{pt}", "scale": f"{scale}x", "filename": name})
(out / "Contents.json").write_text(json.dumps({"images": images, "info": {"author": "xcode", "version": 1}}, indent=2) + "\n")
print(f"wrote {len(images)} sizes to {out.name}")
