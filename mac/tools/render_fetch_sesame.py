"""Rebuild the embedded Sesame game art and its website copy (Pillow, NumPy, Shapely 2, Node and sharp).

Run after generating the native Sesame portrait, eyelids, underlay and wag atlas.
Windows packages the Mac game directly. The website sync copies the same HTML.
"""
import base64
from io import BytesIO
from pathlib import Path
import tempfile
import xml.etree.ElementTree as ET

from PIL import Image, ImageChops

from render_turn_body import bake_atlas, game_bytes, replace_if_unchanged, split_game
from sesame import CREAM, FUR, INK, recolor

MAC = Path(__file__).resolve().parents[1]
HEADS = MAC / 'Sources/ShibaPeek/Heads'
GAME = MAC / 'Sources/ShibaPeek/Games/shiba-fetch.html'
SITE = MAC.parent / 'docs/games/fetch.html'
ET.register_namespace('', 'http://www.w3.org/2000/svg')


def data_url(mime, data):
    return f'data:image/{mime};base64,' + base64.b64encode(data).decode('ascii')


def encode(image, fmt, **options):
    buffer = BytesIO()
    image.save(buffer, fmt, **options)
    return data_url(fmt, buffer.getvalue())


def vector(fragment):
    root = ET.fromstring('<svg>' + fragment + '</svg>')
    return ''.join(ET.tostring(child, encoding='unicode') for child in recolor(root))


def tail_frames():
    underlay = Image.open(HEADS / 'sesame-curious-underlay.png').convert('RGBA')
    wag = Image.open(HEADS / 'sesame-wag-atlas.png').convert('RGBA')
    w, h = underlay.size
    cols = wag.width // w
    neutral = wag.crop((0, 0, w, h))
    frames = []
    # The game's four increasing signed wag strengths use these native poses.
    for index in (11, 22, 27, 16):
        x, y = index % cols * w, index // cols * h
        tile = wag.crop((x, y, x + w, y + h))
        bounds = ImageChops.difference(neutral, tile).getbbox(alpha_only=False)
        if not bounds:
            raise ValueError(f'Native wag frame {index} has no tail motion')
        body = underlay.copy()
        body.paste(tile.crop(bounds), bounds)
        frames.append(encode(body, 'png', optimize=True))
    return frames


def main():
    sources = {path: path.read_bytes() for path in (GAME, SITE)}
    golden = split_game(sources[GAME])[1]['golden']
    sesame = dict(lowerForeleg=golden['lowerForeleg'], body=vector(golden['body']),
                  head=vector(golden['head']), fur=FUR, edge=INK, far=FUR,
                  paw=CREAM, mouth=golden['mouth'])
    for key, name in [('restBody', 'full'), ('restBlinks', 'full-blink'),
                      ('restUnderlay', 'curious-underlay'), ('restHead', 'curious-head')]:
        sesame[key] = data_url('png', (HEADS / f'sesame-{name}.png').read_bytes())
    sesame['restTails'] = tail_frames()
    with tempfile.TemporaryDirectory() as directory:
        sesame['pivotImage'] = data_url('webp', bake_atlas(sesame, Path(directory)))
    if sesame.keys() != golden.keys():
        raise ValueError('Update the Sesame generator for the new game art fields')
    for path, source in sources.items():
        prefix, art, suffix = split_game(source)
        art['sesame'] = sesame
        art['white'] = art.pop('white')
        replace_if_unchanged(path, source, game_bytes(prefix, art, suffix))


if __name__ == '__main__':
    main()
