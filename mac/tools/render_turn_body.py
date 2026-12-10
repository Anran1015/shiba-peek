"""Rebuild the four lossless body-turn atlases in the desktop and web games.

Requires Pillow, NumPy, Shapely 2 and Node with sharp. Use --preview-dir
to write just the WebP files for inspection without updating either game.
"""
import argparse
import base64
from io import BytesIO
import json
from pathlib import Path
import shutil
import subprocess
import tempfile

from PIL import Image

from turn_body_geometry import PivotBody

TOOLS = Path(__file__).resolve().parent
GAME = TOOLS.parent / 'Sources/ShibaPeek/Games/shiba-fetch.html'
SITE = TOOLS.parent.parent / 'docs/games/fetch.html'
COATS = ('black', 'golden', 'sesame', 'white')
TILE = (348, 268)
GRID = 9
LAST_FRAME = GRID * GRID - 1
ATLAS = (GRID * TILE[0], GRID * TILE[1])
PREFIX = 'data:image/webp;base64,'


def frame_box(frame):
    x = frame % GRID * TILE[0]
    y = frame // GRID * TILE[1]
    return x, y, x + TILE[0], y + TILE[1]


def bake_atlas(art, directory):
    body = PivotBody(art)
    for frame in range(LAST_FRAME + 1):
        (directory / f'{frame:03}.svg').write_text(body.svg(frame), encoding='utf-8')
    subprocess.run(['node', str(TOOLS / 'rasterize_turn_body.cjs'), str(directory),
                    str(TILE[0]), str(TILE[1])], check=True)

    atlas = Image.new('RGBA', ATLAS)
    for frame in range(LAST_FRAME + 1):
        with Image.open(directory / f'{frame:03}.png') as rendered:
            tile = rendered.convert('RGBA')
        bounds = tile.getchannel('A').getbbox()
        if tile.size != TILE or not bounds or min(bounds[0], bounds[1],
                TILE[0] - bounds[2], TILE[1] - bounds[3]) == 0:
            raise ValueError(f'Empty, clipped or incorrectly sized pivot frame {frame}')
        atlas.paste(tile, frame_box(frame))

    result = BytesIO()
    atlas.save(result, 'WEBP', lossless=True, exact=True, method=4)
    return result.getvalue()


def replace_if_unchanged(path, previous, updated):
    if previous == updated:
        return
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as handle:
        staged = Path(handle.name)
    try:
        staged.write_bytes(updated)
        shutil.copymode(path, staged)
        if path.read_bytes() != previous:
            raise RuntimeError(f'{path} changed during the bake; rerun with the current art')
        staged.replace(path)
    finally:
        staged.unlink(missing_ok=True)


def split_game(source):
    html = source.decode('utf-8')
    marker = 'const ART='
    start = html.index(marker) + len(marker)
    art, length = json.JSONDecoder().raw_decode(html[start:])
    return html[:start], art, html[start+length:]


def game_bytes(prefix, art, suffix):
    return (prefix + json.dumps(art, separators=(',', ':')) + suffix).encode('utf-8')


def main(game, site, preview_dir):
    sources = {game: game.read_bytes()}
    if not preview_dir:
        sources[site] = site.read_bytes()
    art = split_game(sources[game])[1]
    assets = {}
    with tempfile.TemporaryDirectory() as temp:
        for coat in COATS:
            directory = Path(temp) / coat
            directory.mkdir()
            assets[coat] = bake_atlas(art[coat], directory)

    if preview_dir:
        preview_dir.mkdir(parents=True, exist_ok=True)
        for coat, data in assets.items():
            (preview_dir / f'{coat}.webp').write_bytes(data)
        return

    urls = {coat: PREFIX + base64.b64encode(data).decode('ascii') for coat, data in assets.items()}
    for path, source in sources.items():
        prefix, destination, suffix = split_game(source)
        for coat, url in urls.items():
            destination[coat]['pivotImage'] = url
        replace_if_unchanged(path, source, game_bytes(prefix, destination, suffix))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--game', type=Path, default=GAME)
    parser.add_argument('--site', type=Path, default=SITE)
    parser.add_argument('--preview-dir', type=Path)
    args = parser.parse_args()
    main(args.game, args.site, args.preview_dir)
