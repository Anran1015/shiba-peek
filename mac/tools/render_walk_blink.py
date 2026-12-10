"""Register the portrait renderer's five eyelid poses on the standing and walking heads."""
import argparse
from copy import deepcopy
import json
from pathlib import Path
import xml.etree.ElementTree as ET
import zipfile

from PIL import Image, ImageChops
from render_blink import OPENNESS, eye_layer, raster
from render_head_master import render_portrait
from render_wag import ASSETS, COAT_HEADS, ROOT, SVG

WALK_NAMES = ['stand'] + [f'walk-{i:02}' for i in range(24)]
WALK_CROP = (77, 51, 405, 365)
WALK_SIZE = (328, 314)


def source_coat(coat):
    return 'golden' if coat == 'sesame' else coat


def register_head(head, placement):
    """The archive's image rectangle is in SVG units. Runtime crops a 2× render."""
    if placement.get('transform'):
        raise ValueError('Expected an axis-aligned walk head')
    x, y, w, h = [2 * float(placement.get(key)) for key in ('x', 'y', 'width', 'height')]
    sx, sy = head.width / w, head.height / h
    matrix = (sx / 3, 0, (WALK_CROP[0] - x) * sx, 0, sy / 3, (WALK_CROP[1] - y) * sy)
    large = head.transform(tuple(3 * d for d in WALK_SIZE), Image.Transform.AFFINE,
                           matrix, Image.Resampling.BICUBIC)
    return large.resize(WALK_SIZE, Image.Resampling.LANCZOS)


def blink_heads(coat, drawing):
    svg = ET.parse(ROOT / 'Artwork' / drawing).getroot()
    crop = raster(svg).getbbox()
    clean = render_portrait(svg, crop, bare=True)
    outline = svg.find(f"{SVG}g[@id='eye-outline']")
    face = svg.find(f"{SVG}g[@id='face']")
    eyes = ET.Element(face.tag, face.attrib)
    eyes.extend(deepcopy(face.findall(SVG + 'g')))
    return [Image.alpha_composite(clean, eye_layer(svg, outline, eyes, coat, v).crop(crop))
            for v in OPENNESS]


def register(walk_archive, output=ASSETS, *, sesame_only=False):
    rows = {coat: [] for coat in (('sesame',) if sesame_only else COAT_HEADS)}
    offsets = []
    if sesame_only:
        offsets = json.loads((ASSETS / 'walk-blink-offsets.json').read_text())
        with Image.open(ASSETS / 'golden-walk-blink.png') as reference:
            tile_w, tile_h = reference.width // len(OPENNESS), reference.height // len(WALK_NAMES)
    with zipfile.ZipFile(walk_archive) as source:
        heads = {coat: [Image.open(ASSETS / master).convert('RGBA'), *blink_heads(coat, drawing)]
                 for coat, (drawing, master) in COAT_HEADS.items() if coat in rows}
        for row, name in enumerate(WALK_NAMES):
            poses = {}
            boxes = []
            for coat, variants in heads.items():
                drawing = ET.fromstring(source.read(f'{source_coat(coat)}/{name}.svg'))
                placement = drawing.find(SVG + 'image')
                opened, *phases = [register_head(head, placement) for head in variants]
                patches = []
                for phase in phases:
                    r, g, b = ImageChops.difference(opened.convert('RGB'), phase.convert('RGB')).split()
                    mask = ImageChops.lighter(r, ImageChops.lighter(g, b)).point(lambda p: 255 if p else 0)
                    box = mask.getbbox()
                    if box is None or phase.getchannel('A').crop(box).getextrema() != (255, 255):
                        raise ValueError(f'Blink escaped the face in {coat}-{name}')
                    phase.putalpha(mask)
                    if coat != 'sesame':
                        boxes.append(box)
                    patches.append(phase)
                poses[coat] = patches
            if sesame_only:
                x, y = offsets[row]
                box = (x, y, x + tile_w, y + tile_h)
            else:
                box = (min(b[0] for b in boxes), min(b[1] for b in boxes),
                       max(b[2] for b in boxes), max(b[3] for b in boxes))
                offsets.append(box[:2])
            for coat, patches in poses.items():
                for patch in patches:
                    l, t, r, b = patch.getbbox()
                    if l < box[0] or t < box[1] or r > box[2] or b > box[3]:
                        raise ValueError(f'Blink exceeds registered placement in {coat}-{name}')
                rows[coat].append([p.crop(box) for p in patches])
    if not sesame_only:
        tile_w = max(row[0].width for row in rows['black'])
        tile_h = max(row[0].height for row in rows['black'])
    for coat, poses in rows.items():
        sheet = Image.new('RGBA', (len(OPENNESS) * tile_w, len(WALK_NAMES) * tile_h))
        for j, phases in enumerate(poses):
            for i, patch in enumerate(phases):
                # Discard RGB beneath zero-alpha pixels so the atlas compresses well.
                sheet.alpha_composite(patch, (i * tile_w, j * tile_h))
        sheet.save(output / f'{coat}-walk-blink.png', optimize=True)
    if not sesame_only:
        (output / 'walk-blink-offsets.json').write_text(json.dumps(offsets, separators=(',', ':')) + '\n')
    print(f'{len(WALK_NAMES)} registered walking blink rows, {len(OPENNESS)} phases, {tile_w}×{tile_h} tiles')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('walk_source', type=Path)
    parser.add_argument('--sesame-only', action='store_true')
    args = parser.parse_args()
    register(args.walk_source, sesame_only=args.sesame_only)
