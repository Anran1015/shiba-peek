"""Rebuild the embedded Sesame game art and its website copy (Python 3 + Pillow).

Run after generating the native Sesame portrait, eyelids, underlay and wag atlas.
Windows packages the Mac game directly. The website sync copies the same HTML.
"""
import base64
from functools import cache
from io import BytesIO
from itertools import combinations
import json
from pathlib import Path
import xml.etree.ElementTree as ET

from PIL import Image, ImageChops, ImageColor

from sesame import CREAM, FUR, INK, PALETTE, recolor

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


def pivot_image(art):
    # These two lossless body-only atlases have identical coverage. Each material's
    # pair of RGB values distinguishes a shaded leg from ink blended into fur.
    # Recover the two paints at antialiased edges and interpolate the Sesame paints.
    # Heads, berets, tails and balls are separate layers in the game.
    materials = [('#414144', '#f6bb4e'), ('#493b36', '#654731'),
                 ('#35363a', '#d99e43'), ('#544e49', '#b97e38'),
                 ('#fbf7f0', '#fbf7f0'), ('#e7dfd4', '#e7dfd4'),
                 ('#f4eee4', '#f4eee4'), ('#b4a99e', '#b4a99e')]
    paints = {ImageColor.getrgb(black) + ImageColor.getrgb(golden):
              ImageColor.getrgb(PALETTE.get(golden, golden)) for black, golden in materials}
    segments = []
    for a, b in combinations(paints, 2):
        direction = tuple(y - x for x, y in zip(a, b))
        length_squared = sum(d * d for d in direction)
        segments.append((a, b, direction, length_squared))

    @cache
    def pixel(black, golden):
        alpha = golden[3]
        if not alpha:
            return (0, 0, 0, 0)
        source = black[:3] + golden[:3]
        if source in paints:
            return (*paints[source], alpha)
        closest = float('inf')
        for a, b, delta, length_squared in segments:
            offset = [v - start for v, start in zip(source, a)]
            t = max(0, min(1, sum(v * d for v, d in zip(offset, delta)) / length_squared))
            distance = sum((v - t * d) ** 2 for v, d in zip(offset, delta))
            if distance < closest:
                closest = distance
                result = tuple(round(v + t * (w - v)) for v, w in zip(paints[a], paints[b]))
        return (*result, alpha)

    def atlas(coat):
        payload = art[coat]['pivotImage'].split(',', 1)[1]
        return Image.open(BytesIO(base64.b64decode(payload))).convert('RGBA')

    black, golden = atlas('black'), atlas('golden')
    if black.size != golden.size or ImageChops.difference(black.getchannel('A'), golden.getchannel('A')).getbbox():
        raise ValueError('The source pivot silhouettes differ')
    result = Image.new('RGBA', golden.size)
    # Work in strips to bound the number of pixel tuples resident at one time.
    for y in range(0, golden.height, 32):
        box = (0, y, golden.width, min(y + 32, golden.height))
        strip = golden.crop(box)
        strip.putdata(list(map(pixel, black.crop(box).getdata(), strip.getdata())))
        result.paste(strip, box)
    return encode(result, 'webp', lossless=True, exact=True, method=4)


def main():
    html = GAME.read_text()
    start = html.index('const ART=') + len('const ART=')
    art, length = json.JSONDecoder().raw_decode(html[start:])
    golden = art['golden']
    sesame = dict(lowerForeleg=golden['lowerForeleg'], body=vector(golden['body']),
                  head=vector(golden['head']), fur=FUR, edge=INK, far=FUR,
                  paw=CREAM, mouth=golden['mouth'])
    for key, name in [('restBody', 'full'), ('restBlinks', 'full-blink'),
                      ('restUnderlay', 'curious-underlay'), ('restHead', 'curious-head')]:
        sesame[key] = data_url('png', (HEADS / f'sesame-{name}.png').read_bytes())
    sesame['restTails'] = tail_frames()
    sesame['pivotImage'] = pivot_image(art)
    art['sesame'] = sesame
    if sesame.keys() != golden.keys():
        raise ValueError('Update the Sesame generator for the new game art fields')
    white = art.pop('white')
    art['white'] = white
    output = html[:start] + json.dumps(art, separators=(',', ':')) + html[start + length:]
    for path in (GAME, SITE):
        if path.read_text() != output:
            path.write_text(output)


if __name__ == '__main__':
    main()
