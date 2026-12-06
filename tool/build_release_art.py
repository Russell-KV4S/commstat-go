
"""Render CommStat Go's radio-tower app icon and Play listing art."""
import argparse
import json
import os
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parents[1]
RES = ROOT / "android" / "app" / "src" / "main" / "res"
PLAY = ROOT / "release-assets" / "play"
INK = "#D7FAEE"
ACCENT = "#BDE978"


def gradient(width, height):
    start, stop = (22, 63, 71), (15, 32, 44)
    canvas = Image.new("RGB", (width, height))
    pixels = canvas.load()
    for y in range(height):
        for x in range(width):
            ratio = (x / width + y / height) / 2
            pixels[x, y] = tuple(round(a + (b - a) * ratio) for a, b in zip(start, stop))
    return canvas


def radio(canvas, x, y, size):
    draw = ImageDraw.Draw(canvas)
    unit = size / 1024

    def point(px, py):
        return x + px * unit, y + py * unit

    def stroke(points, width, color=INK):
        mapped = [point(px, py) for px, py in points]
        scaled = max(1, round(width * unit))
        draw.line(mapped, fill=color, width=scaled, joint="curve")
        radius = scaled / 2
        for px, py in (mapped[0], mapped[-1]):
            draw.ellipse((px - radius, py - radius, px + radius, py + radius), fill=color)

    for radius, width in [(126, 35), (213, 35), (299, 36)]:
        bounds = [*point(512 - radius, 424 - radius), *point(512 + radius, 424 + radius)]
        draw.arc(bounds, start=147, end=213, width=max(1, round(width * unit)), fill=INK)
        draw.arc(bounds, start=-33, end=33, width=max(1, round(width * unit)), fill=INK)
    stroke([(512, 497), (411, 722)], 38)
    stroke([(512, 497), (613, 722)], 38)
    stroke([(449, 638), (575, 638)], 32)
    draw.ellipse([*point(465, 377), *point(559, 471)], fill=ACCENT)


def store_font(font_path):
    if font_path:
        return Path(font_path)
    windows = Path(os.environ.get("WINDIR", "C:/Windows")) / "Fonts" / "segoeuib.ttf"
    for path in [windows, Path("/System/Library/Fonts/Supplemental/Arial Bold.ttf"),
                 Path("/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf")]:
        if path.is_file():
            return path
    raise FileNotFoundError("Specify a sans-serif TTF with --font")


def render(font_path):
    launcher = gradient(1024, 1024)
    radio(launcher, 0, 30, 1024)
    for density, size in {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}.items():
        path = RES / f"mipmap-{density}" / "ic_launcher.png"
        launcher.resize((size, size), Image.Resampling.LANCZOS).save(path, optimize=True)

    foreground_path = RES / "drawable-nodpi" / "launcher_foreground.png"
    foreground_path.parent.mkdir(parents=True, exist_ok=True)
    foreground = Image.new("RGBA", (1024, 1024))
    radio(foreground, 0, 30, 1024)
    foreground.resize((432, 432), Image.Resampling.LANCZOS).save(foreground_path, optimize=True)

    ios = ROOT / "ios" / "Runner" / "Assets.xcassets" / "AppIcon.appiconset"
    for item in json.loads((ios / "Contents.json").read_text(encoding="utf-8"))["images"]:
        size = round(float(item["size"].split("x")[0]) * int(item["scale"][0]))
        launcher.resize((size, size), Image.Resampling.LANCZOS).save(ios / item["filename"], optimize=True)

    PLAY.mkdir(parents=True, exist_ok=True)
    launcher.resize((512, 512), Image.Resampling.LANCZOS).convert("RGBA").save(PLAY / "icon.png", optimize=True)
    graphic = gradient(1024, 500)
    g = ImageDraw.Draw(graphic)
    for x in range(590, 1024, 60):
        g.line((x, 0, x, 500), fill="#23454F")
    for y in range(40, 500, 60):
        g.line((570, y, 1024, y), fill="#23454F")
    radio(graphic, 603, 56, 360)
    bold = store_font(font_path)
    g.text((68, 168), "CommStat Go", font=ImageFont.truetype(str(bold), 68), fill="#F3FBF9")
    g.text((72, 271), "JS8Call field companion", font=ImageFont.truetype(str(bold), 30), fill="#BDE4DB")
    graphic.save(PLAY / "feature-graphic.png", optimize=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--font", help="TrueType font for the Play feature graphic")
    render(parser.parse_args().font)

