# /// script
# requires-python = ">=3.12"
# dependencies = ["numpy", "pillow"]
# ///
"""Draws Hitchhiker's icons and the portal, white on transparent, into Hitchhiker/Media/ (the addon tints them).

uv run tools/textures.py
"""

import math
import struct
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

MEDIA = Path(__file__).resolve().parent.parent / "Hitchhiker" / "Media"
ICON = 64  # pixels
GRID = 24  # the icons are drawn on a 24-unit grid, like most icon sets
OVER = 8  # supersampling
STROKE = 2.2  # grid units


def save(name: str, alpha: np.ndarray) -> None:
    """An uncompressed 32-bit TGA, top row first, white with `alpha` (0..1)."""
    h, w = alpha.shape
    bgra = np.full((h, w, 4), 255, dtype=np.uint8)
    bgra[..., 3] = np.clip(alpha * 255 + 0.5, 0, 255).astype(np.uint8)
    header = struct.pack("<BBBHHBHHHHBB", 0, 0, 2, 0, 0, 0, 0, 0, w, h, 32, 0x28)
    (MEDIA / f"{name}.tga").write_bytes(header + bgra.tobytes())


class Pen:
    """Strokes with round ends on the icon grid."""

    def __init__(self) -> None:
        self.scale = ICON * OVER / GRID
        self.image = Image.new("L", (ICON * OVER, ICON * OVER), 0)
        self.draw = ImageDraw.Draw(self.image)

    def dot(self, x: float, y: float, r: float, ink: int = 255) -> None:
        s = self.scale
        self.draw.ellipse([(x - r) * s, (y - r) * s, (x + r) * s, (y + r) * s], fill=ink)

    def line(self, *points: tuple[float, float], width: float = STROKE) -> None:
        for (x1, y1), (x2, y2) in zip(points, points[1:]):
            steps = max(2, int(math.hypot(x2 - x1, y2 - y1) * 12))
            for i in range(steps + 1):
                t = i / steps
                self.dot(x1 + (x2 - x1) * t, y1 + (y2 - y1) * t, width / 2)

    def arc(self, cx: float, cy: float, rx: float, ry: float, start: float, end: float, width: float = STROKE) -> None:
        """Degrees, clockwise from the right."""
        steps = 160
        points = []
        for i in range(steps + 1):
            a = math.radians(start + (end - start) * i / steps)
            points.append((cx + rx * math.cos(a), cy + ry * math.sin(a)))
        self.line(*points, width=width)

    def save(self, name: str) -> None:
        small = self.image.resize((ICON, ICON), Image.LANCZOS)
        save(name, np.asarray(small, dtype=np.float32) / 255)


def icons() -> None:
    p = Pen()  # a horseshoe: a ride
    p.arc(12, 10.5, 6.6, 7, 140, 400, width=3.4)
    p.line((6.9, 15), (8, 19.6), width=3.4)
    p.line((17.1, 15), (16, 19.6), width=3.4)
    p.save("ride")

    p = Pen()  # an upright portal, turning
    p.arc(12, 12, 6.8, 9.4, 0, 360)
    p.arc(12, 12, 3.1, 4.8, -100, 130, width=1.8)
    p.save("portal")

    p = Pen()  # three people pulling a fourth in: a summon
    for angle in (-90, 30, 150):
        a = math.radians(angle)
        p.dot(12 + 8.6 * math.cos(a), 12.8 + 8.6 * math.sin(a), 2.3)
        p.line(
            (12 + 5.2 * math.cos(a), 12.8 + 5.2 * math.sin(a)), (12 + 3.9 * math.cos(a), 12.8 + 3.9 * math.sin(a)),
            width=1.8,
        )
    p.dot(12, 12.8, 2.5)
    p.save("summon")

    p = Pen()  # a mug, steaming: food and water
    p.line((5.5, 9.5), (6.6, 20), (14.4, 20), (15.5, 9.5), (5.5, 9.5))
    p.arc(15.4, 14, 3.4, 3, -80, 95, width=1.9)
    p.line((8.6, 6.6), (8.6, 3.6), width=1.7)
    p.line((12.4, 6.6), (12.4, 3.6), width=1.7)
    p.save("food")

    p = Pen()  # a keep: a city
    p.line((5, 20), (5, 5), (8, 5), (8, 8), (10.5, 8), (10.5, 5), (13.5, 5), (13.5, 8), (16, 8), (16, 5), (19, 5), (19, 20),
           (5, 20))
    p.line((12, 20), (12, 15.5), width=3)
    p.save("place-city")

    p = Pen()  # wings: a flight point
    p.arc(7.2, 14.5, 4.9, 6, 190, 350)
    p.arc(16.8, 14.5, 4.9, 6, 190, 350)
    p.save("place-flight")

    p = Pen()  # an archway: a dungeon
    p.arc(12, 11, 6.5, 6.5, 180, 360)
    p.line((5.5, 11), (5.5, 20), (18.5, 20), (18.5, 11))
    p.line((12, 12), (12, 20), width=1.8)
    p.save("place-dungeon")

    p = Pen()  # hills: a zone
    p.line((3, 18.5), (9, 7.5), (13, 14.5))
    p.line((11, 18.5), (15.5, 10.5), (21, 18.5), (3, 18.5))
    p.save("place-zone")

    p = Pen()  # a clock: somewhere you went
    p.arc(12, 12, 8, 8, 0, 360)
    p.line((12, 7.5), (12, 12), (15.2, 13.8), width=1.9)
    p.save("place-recent")

    p = Pen()  # a map pin
    p.arc(12, 9.8, 6, 6, 150, 390)
    p.line((6.8, 12.8), (12, 20.6), (17.2, 12.8))
    p.dot(12, 9.8, 1.9)
    p.save("place-pin")

    p = Pen()
    p.arc(10.5, 10.5, 6, 6, 0, 360)
    p.line((15, 15), (20, 20), width=2.6)
    p.save("search")

    p = Pen()  # a steering wheel: driving
    p.arc(12, 12, 8.4, 8.4, 0, 360)
    p.dot(12, 12, 2.6)
    p.line((3.8, 11), (9.6, 11.6))
    p.line((20.2, 11), (14.4, 11.6))
    p.line((12, 14), (12, 20))
    p.save("wheel")

    p = Pen()  # three sliders: settings
    for y, x in ((6, 15.5), (12, 8), (18, 13.5)):
        p.line((4, y), (20, y), width=1.9)
        p.dot(x, y, 2.9)
    p.save("sliders")

    p = Pen()  # a prompt: debug
    p.line((5, 6.5), (10.5, 12), (5, 17.5), width=2.4)
    p.line((12.5, 18), (19.5, 18), width=2.4)
    p.save("terminal")

    p = Pen()
    p.line((12, 3.6), (19, 6.4), (19, 12), (16.6, 17), (12, 20.4), (7.4, 17), (5, 12), (5, 6.4), (12, 3.6))
    p.save("shield")

    p = Pen()  # two stacks of coins: who earns what
    for x, ys in ((7.6, (18.4, 14.6)), (16.4, (18.4, 14.6, 10.8, 7))):
        for y in ys:
            p.arc(x, y - 1.2, 3.9, 1.7, 0, 360, width=1.6)
        p.line((x - 3.9, ys[-1] - 1.2), (x - 3.9, ys[0] - 1.2), width=1.6)
        p.line((x + 3.9, ys[-1] - 1.2), (x + 3.9, ys[0] - 1.2), width=1.6)
    p.save("coins")

    p = Pen()
    p.line((9.5, 6), (15.5, 12), (9.5, 18), width=2.4)
    p.save("chevron")

    p = Pen()
    p.line((19, 12), (5, 12), (11, 6), width=2.4)
    p.line((5, 12), (11, 18), width=2.4)
    p.save("back")

    def heart(scale: float) -> list[tuple[float, float]]:
        out = []
        for i in range(121):
            t = math.tau * i / 120
            x = 16 * math.sin(t) ** 3
            y = 13 * math.cos(t) - 5 * math.cos(2 * t) - 2 * math.cos(3 * t) - math.cos(4 * t)
            out.append((12 + x * scale, 11.4 - y * scale))
        return out

    p = Pen()
    p.line(*heart(0.5), width=2)
    p.save("heart")
    p = Pen()
    p.line(*heart(0.5), width=2)
    p.draw.polygon([(x * p.scale, y * p.scale) for x, y in heart(0.5)], fill=255)
    p.save("heart-on")


def polar(size: int) -> tuple[np.ndarray, np.ndarray]:
    """Radius (1 at the edge) and angle of every pixel."""
    axis = (np.arange(size) + 0.5) / size * 2 - 1
    x, y = np.meshgrid(axis, axis)
    return np.hypot(x, y), np.arctan2(y, x)


def portal() -> None:
    size = 256
    r, a = polar(size * 2)
    # Three arms winding in to the middle, with finer streaks riding on them.
    wind = 5.2 * np.log(np.maximum(r, 0.02))
    arms = 0.5 + 0.5 * np.cos(3 * a + 3 * wind * 0.62)
    streaks = 0.5 + 0.5 * np.cos(11 * a + 11 * wind * 0.62 + 1.3 * np.cos(3 * a))
    body = arms**2.2 * (0.62 + 0.38 * streaks)
    edge = np.clip((0.97 - r) / 0.12, 0, 1)
    middle = np.exp(-((r / 0.2) ** 2)) * 0.85
    alpha = np.clip(body * edge * (0.45 + 0.55 * r) + middle, 0, 1)
    shrink(alpha, size, "portal-swirl")

    r, _ = polar(256)
    glow = np.clip(1 - r, 0, 1) ** 2.2
    shrink(glow, 128, "portal-glow")

    r, _ = polar(512)
    burst = np.exp(-(((r - 0.86) / 0.035) ** 2)) + 0.35 * np.exp(-(((r - 0.78) / 0.09) ** 2))
    shrink(np.clip(burst * np.clip((1 - r) / 0.03, 0, 1), 0, 1), 256, "portal-burst")


def shrink(alpha: np.ndarray, size: int, name: str) -> None:
    image = Image.fromarray((alpha * 255).astype(np.uint8)).resize((size, size), Image.LANCZOS)
    save(name, np.asarray(image, dtype=np.float32) / 255)


def save_color(name: str, image: Image.Image) -> None:
    """An uncompressed 32-bit TGA, top row first, in full colour."""
    rgba = np.asarray(image.convert("RGBA"))
    h, w = rgba.shape[:2]
    header = struct.pack("<BBBHHBHHHHBB", 0, 0, 2, 0, 0, 0, 0, 0, w, h, 32, 0x28)
    (MEDIA / f"{name}.tga").write_bytes(header + rgba[..., [2, 1, 0, 3]].tobytes())


INK, GOLD, SHADE, SHINE = (24, 14, 8), (214, 160, 62), (92, 58, 18), (255, 236, 170)


def pins() -> None:
    """The maps' markers: a gold rim, the dark well a portal turns in, and the price tag behind them."""

    def ramp(lo: float, hi: float, v: np.ndarray) -> np.ndarray:
        t = np.clip((v - lo) / (hi - lo), 0, 1)
        return t * t * (3 - 2 * t)

    def band(r: np.ndarray, lo: float, hi: float) -> np.ndarray:
        return ramp(lo - 0.012, lo + 0.012, r) * (1 - ramp(hi - 0.012, hi + 0.012, r))

    r, a = polar(512)
    # A bevel lit from the top left: the outer slope shines there, the inner one opposite.
    slope = (r - 0.8775) / 0.0775
    light = 0.5 + 0.5 * np.clip(-(np.cos(a) * 0.55 + np.sin(a) * 0.83) * slope, -1, 1)
    ink, gold, shade, shine = (np.array(c, dtype=np.float32) for c in (INK, GOLD, SHADE, SHINE))
    light = light[..., None]
    metal = np.where(light < 0.5, shade + (gold - shade) * light * 2, gold + (shine - gold) * (light - 0.5) * 2)
    rgb = ink + (metal - ink) * band(r, 0.80, 0.955)[..., None]
    rim = np.dstack([rgb, band(r, 0.755, 0.985) * 255]).clip(0, 255).astype(np.uint8)
    save_color("pin-rim", Image.fromarray(rim).resize((128, 128), Image.LANCZOS))

    # White, for the addon to tint: brighter in the middle, where the light comes through.
    glow = (0.19 + 0.34 * np.exp(-((r / 0.62) ** 2))) * 255
    well = np.dstack([glow, glow, glow, (1 - ramp(0.80, 0.86, r)) * 255]).astype(np.uint8)
    save_color("pin-well", Image.fromarray(well).resize((128, 128), Image.LANCZOS))

    # A capsule 17 high in a 27-high strip (the rest is its shadow), drawn 128 x 64 and cut in three by the addon.
    k = 64 / 27 * OVER
    size = (128 * OVER, 64 * OVER)
    left, top, right, bottom = 5 * k, 4 * k, size[0] - 5 * k, 21 * k
    shadow = Image.new("L", size, 0)
    ImageDraw.Draw(shadow).rounded_rectangle((left, top + 2 * k, right, bottom + 2 * k), 8.5 * k, fill=150)
    shadow = shadow.filter(ImageFilter.GaussianBlur(1.7 * k))
    tag = Image.merge("RGBA", (*(Image.new("L", size, 0) for _ in range(3)), shadow))
    for inset, color in ((0, INK), (0.8, (190, 140, 56)), (1.8, (30, 20, 16))):
        layer = Image.new("RGBA", size, (*color, 0))
        i = inset * k
        ImageDraw.Draw(layer).rounded_rectangle((left + i, top + i, right - i, bottom - i), 8.5 * k - i,
                                                fill=(*color, 255))
        tag = Image.alpha_composite(tag, layer)
    save_color("pin-tag", tag.resize((128, 64), Image.LANCZOS))


icons()
portal()
pins()
