"""Bake small replacement patches from visible curl pixels in registered walk/climb artwork.

Usage: python3 tools/render_awake_tails.py WALK_SOURCE.zip CLIMB_SVG_DIR
The climb directory has crest/black/000.svg through 104 and wall/black/105.svg through 128.
PIL and PyMuPDF are authoring dependencies. The release contains only PNG patches and their locations.
"""
import argparse
from copy import deepcopy
import io
import json
from math import cos, radians, sin
from pathlib import Path
import re
import xml.etree.ElementTree as ET
import zipfile

import fitz
from PIL import Image, ImageChops, ImageDraw, ImageFilter

HEADS = Path(__file__).resolve().parents[1] / 'Sources/ShibaPeek/Heads'
COATS = ('black', 'golden', 'white', 'sesame')
ANGLES = (-9, -4.5, 4.5, 9)
SVG = '{http://www.w3.org/2000/svg}'
ET.register_namespace('', SVG[1:-1])


def transform(point, operations):
    x, y = point
    for name, body in reversed(re.findall(r'(translate|rotate|scale)\(([^)]+)\)', operations)):
        v = list(map(float, re.findall(r'[-+]?(?:\d*\.\d+|\d+)', body)))
        if name == 'translate': x, y = x+v[0], y+(v[1] if len(v)>1 else 0)
        elif name == 'scale': x, y = x*v[0], y*v[-1]
        else:
            a = radians(v[0]); cx, cy = v[1:] if len(v)==3 else (0,0)
            x, y = cx+(x-cx)*cos(a)-(y-cy)*sin(a), cy+(x-cx)*sin(a)+(y-cy)*cos(a)
    return x, y


def guide(tail, extent, viewbox):
    root = ET.Element(SVG+'svg',{'width':str(extent[0]),'height':str(extent[1]),'viewBox':viewbox})
    root.append(deepcopy(tail))
    with fitz.open(stream=ET.tostring(root),filetype='svg') as doc:
        return Image.open(io.BytesIO(doc[0].get_pixmap(alpha=True).tobytes('png'))).getchannel('A')


def tail_ink(pixel):
    # Black is the geometry master for all coats. Both curve fills and their
    # antialiased junctions are on the same ink-to-fur RGB segment.
    r,g,b,a = pixel
    t = max(0,min(1,((r-48)*30+(g-40)*35+(b-42)*35)/3350))
    return a>0 and max(abs(r-48-30*t),abs(g-40-35*t),abs(b-42-35*t))<3.1


def patches(images, silhouette, root, coats, crop):
    band = silhouette.point(lambda a:255 if a else 0).filter(ImageFilter.MaxFilter(7))
    base = images['black']
    # Foreground pixels, including the head, feet, and back crossing the tail, are immutable.
    hold = Image.new('L',base.size)
    hold.putdata([255 if p[3] and not (m and tail_ink(p)) else 0 for p,m in zip(base.getdata(),band.getdata())])
    # A marginally translucent boundary protects the antialiased torso seam, too.
    hold = hold.filter(ImageFilter.MaxFilter(3))
    avoid_edge = Image.new('L',base.size,0)
    d=ImageDraw.Draw(avoid_edge); d.rectangle((3,3,base.width-4,base.height-4),fill=255)
    avoid_edge=avoid_edge.filter(ImageFilter.GaussianBlur(1.0))
    out = {coat: [] for coat in coats}
    boxes = []
    for angle in ANGLES:
        turned_hold = hold.rotate(angle, Image.Resampling.BILINEAR, center=root)
        safe = ImageChops.invert(ImageChops.lighter(hold,turned_hold).filter(ImageFilter.MaxFilter(3)))
        # Feather inside the permissible region, never over the protected body.
        safe=ImageChops.multiply(safe,safe.filter(ImageFilter.GaussianBlur(1)))
        region=ImageChops.lighter(band,band.rotate(angle,Image.Resampling.BILINEAR,center=root))
        safe=ImageChops.multiply(ImageChops.multiply(safe,region),avoid_edge)
        for coat in coats:
            im = images[coat]
            target=Image.composite(im.rotate(angle,Image.Resampling.BICUBIC,center=root),im,safe)
            delta=ImageChops.difference(im,target); diff=delta.getchannel('A')
            for ch in delta.convert('RGB').split(): diff=ImageChops.lighter(diff,ch)
            assert ImageChops.multiply(diff,hold).getbbox() is None
            b=diff.getbbox(); assert b is not None, (angle,root,im.size)
            if coat != 'sesame':
                boxes.append(b)
            out[coat].append(target)
    if crop is None:
        crop = (min(b[0] for b in boxes), min(b[1] for b in boxes),
                max(b[2] for b in boxes), max(b[3] for b in boxes))
    # Compare visible colors: unassociated RGB can vary on fully transparent edges.
    for turned in out.get('sesame', []):
        fringe = ImageChops.difference(images['sesame'].convert('RGBa'), turned.convert('RGBa'))
        fringe.paste((0, 0, 0, 0), crop)
        if any(hi > 1 for _, hi in fringe.getextrema()):
            raise ValueError(f'Tail motion exceeds its registered patch: {crop}')
    return crop, {coat: [im.crop(crop) for im in variants] for coat, variants in out.items()}


def main(walk_path, climbs, heads=HEADS, *, sesame_only=False):
    coats = ('sesame',) if sesame_only else COATS
    inputs = {coat: heads for coat in coats}
    layout = HEADS if sesame_only else heads
    placements = None
    if sesame_only:
        inputs['black'] = HEADS  # Occlusion guide for the rig shared by every coat.
        placements = json.loads((layout / 'tail-twitch.json').read_text())
    climb_bounds = json.loads((layout / 'ledge-bounds.json').read_text())
    records = []
    x = y = row_h = 0
    sheets = {coat: Image.new('RGBA', (1024, 1800)) for coat in coats}
    with zipfile.ZipFile(walk_path) as walk:
        for i in range(25 + 129):
            if i < 25:
                key = 'stand' if i == 0 else f'walk-{i-1:02}'
                drawing = ET.fromstring(walk.read('black/' + key + '.svg'))
                tail = drawing[9]
                images = {c: Image.open(path / f'{c}-{key}.png').convert('RGBA') for c, path in inputs.items()}
                mask = guide(tail, (480, 402), '0 0 240 201').crop((77, 51, 405, 365))
                px, py = transform((253.8, 136), tail.get('transform'))
                pivot = (2 * px - 77, 2 * py - 51)
            else:
                frame = i - 25
                tile = frame % 24
                bx, by, bw, bh = climb_bounds[frame]
                drawing = ET.parse(climbs / ('crest' if frame < 105 else 'wall') / 'black' / f'{frame:03}.svg').getroot()
                tail = drawing[3]
                assert tail.find('.//*[@id="tail-back"]') is not None
                mask = guide(tail, (397, 322), '-213 -181 397 322').crop((bx, by, bx + bw, by + bh))
                px, py = transform(transform((253.8, 136), tail[0].get('transform')), tail.get('transform'))
                pivot = (px + 213 - bx, py + 181 - by)
                if tile == 0:
                    pages = {c: Image.open(path / f'{c}-ledge-{frame//24}.png').convert('RGBA') for c, path in inputs.items()}
                left = 398 * (tile % 6) + bx
                top = 322 * (tile // 6) + by
                images = {c: page.crop((left, top, left + bw, top + bh)) for c, page in pages.items()}
            crop = None
            if placements is not None:
                left, top, w, h, _, _ = placements[i]
                crop = (left, top, left + w, top + h)
            crop, variants = patches(images, mask, pivot, coats, crop)
            w, h = crop[2] - crop[0], crop[3] - crop[1]
            if x + 4*w > 1024:
                x = 0
                y += row_h
                row_h = 0
            for coat, choices in variants.items():
                sheet = sheets[coat]
                if y + h > sheet.height:
                    sheets[coat] = Image.new('RGBA', (1024, sheet.height + 1200))
                    sheets[coat].paste(sheet)
                for k, patch in enumerate(choices):
                    sheets[coat].paste(patch, (x + k*w, y))
            records.append([crop[0], crop[1], w, h, x, y])
            row_h = max(row_h, h)
            x += 4*w
    if placements is not None and records != placements:
        raise ValueError('Tail atlas placement differs from the shipped layout')
    for coat, sheet in sheets.items():
        sheet.crop((0, 0, 1024, y + row_h)).save(heads / f'{coat}-tail-twitch.png')
    if not sesame_only:
        (heads / 'tail-twitch.json').write_text(json.dumps(records, separators=(',', ':')) + '\n')
    print(f'{len(records)} registered poses × {len(ANGLES)} tail angles × {len(coats)} coat(s); body protection passed')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('walk_source', type=Path)
    parser.add_argument('climbs', type=Path)
    parser.add_argument('--sesame-only', action='store_true')
    args = parser.parse_args()
    main(args.walk_source, args.climbs, sesame_only=args.sesame_only)
