
import io
import json
import math
import urllib.request
from pathlib import Path

from PIL import Image, ImageDraw

SOURCE = (
    "https://raw.githubusercontent.com/nvkelso/natural-earth-vector/"
    "v5.1.2/geojson/ne_110m_admin_0_countries.geojson"
)
OUTPUT = Path(__file__).resolve().parents[1] / "assets" / "basemap"
TILE_SIZE = 256
MAX_ZOOM = 3
WORLD_SIZE = TILE_SIZE << MAX_ZOOM


def project(lon, lat):
    lat = math.radians(max(-85.05112878, min(85.05112878, lat)))
    return (
        round((lon + 180) * WORLD_SIZE / 360),
        round((1 - math.asinh(math.tan(lat)) / math.pi) * WORLD_SIZE / 2),
    )


def build():
    with urllib.request.urlopen(SOURCE, timeout=30) as response:
        features = json.load(io.TextIOWrapper(response, encoding="utf-8"))["features"]

    world = Image.new("RGB", (WORLD_SIZE, WORLD_SIZE), "#152e38")
    draw = ImageDraw.Draw(world)
    for feature in features:
        geometry = feature["geometry"]
        polygons = geometry["coordinates"]
        if geometry["type"] == "Polygon":
            polygons = [polygons]
        for polygon in polygons:
            for index, ring in enumerate(polygon):
                draw.polygon(
                    [project(lon, lat) for lon, lat, *_ in ring],
                    fill="#152e38" if index else "#314640",
                    outline="#597168",
                    width=2,
                )

    OUTPUT.mkdir(parents=True, exist_ok=True)
    for zoom in range(MAX_ZOOM + 1):
        edge = TILE_SIZE << zoom
        level = world.resize((edge, edge), Image.Resampling.LANCZOS)
        for x in range(1 << zoom):
            for y in range(1 << zoom):
                tile = level.crop(
                    (x * TILE_SIZE, y * TILE_SIZE, (x + 1) * TILE_SIZE, (y + 1) * TILE_SIZE)
                )
                tile.save(OUTPUT / f"{zoom}_{x}_{y}.webp", lossless=True, method=4)

    print(f"Wrote global offline tiles at zooms 0–{MAX_ZOOM} to {OUTPUT}")


if __name__ == "__main__":
    build()

