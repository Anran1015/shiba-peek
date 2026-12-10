"""Render the coats from current faces/masters and the original articulated pose sources.

python3 tools/render_locomotion.py round-brow-walk-assets.zip climb-072
Add --sesame-only to reuse the shipped placements and write just the sesame PNGs.
climb-072 contains crest/{coat}/000..104.svg and wall/{coat}/105..128.svg.
Requires Pillow, PyMuPDF and Node Playwright with Chromium (or set CHROMIUM_EXECUTABLE).
Run render_head_master.py first. Walk blink generation shares its macOS portrait renderer.
"""
import argparse
from copy import deepcopy
import io
import json
from pathlib import Path
import re
import shutil
import subprocess
from tempfile import TemporaryDirectory
import xml.etree.ElementTree as ET
import zipfile

from PIL import Image, ImageChops, ImageFilter
from render_wag import ASSETS, COAT_HEADS, ROOT, SVG
from render_walk_blink import WALK_CROP, WALK_NAMES, register as render_blinks, register_head, source_coat
from sesame import PALETTE, recolor

# The rig turns a clipped cheek towards this profile. Its nine cubic segments
# correspond to the canonical frontal cheek's upper boundary.
PROFILE_CHEEK = ('M22 119 C27 118 33 115 40 115 C47 115 54 122 66 126 '
                 'C80 131 95 132 110 128 C123 124 134 119 145 117 '
                 'C155 115 166 113 176 113 C184 113 189 115 194 117 '
                 'C197 119 204 120 209 121 C212 120 217 121 224 120 C231 120 240 118 244 117 '
                 'L250 118 L250 211 L-20 211 L-20 118 Z')
NUMBER = re.compile(r'[-+]?(?:\d*\.\d+|\d+)')


def numbers(data):
    return [float(s) for s in NUMBER.findall(data)]


def path_with(template, values):
    values = list(values)
    if len(values) != len(NUMBER.findall(template)):
        raise ValueError(f'Unexpected path topology: {template[:45]}')
    coords = iter(values)
    return NUMBER.sub(lambda _: f'{next(coords):.4f}', template)


def registered_face(head, canonical, original):
    """Keep the rig's pitch, yaw, parallax and far-eye fade. Change its frontal art."""
    nodes = {e.get('id'): e for e in head.iter() if e.get('id')}
    paths = canonical.findall(SVG + 'path')
    source_paths = original.findall(SVG + 'path')
    head[0] = deepcopy(canonical.find(SVG + 'defs'))
    ears = nodes['earPattern']
    # The rig translates the near ear by 6 * yaw fraction and scales the far ear.
    turn = numbers(ears[0].get('transform'))[0] / 6
    if not 0 <= turn <= 1:
        raise ValueError('Invalid head turn')
    for ear, new in zip(ears, paths[1:4]):
        ear.set('d', new.get('d'))
        ear.set('fill', new.get('fill'))

    old_contour = numbers(source_paths[0].get('d'))
    new_contour = numbers(paths[0].get('d'))
    contour = nodes['contour'].get('d')
    posed = numbers(contour)
    # First five cubics span both ears. The profile rig adds an extra cubic at
    # the cheek, so address the closing point from the end of each path.
    for i in [*range(32), -2, -1]:
        far_ear_scale = (1 - .46 * turn, 1 - .17 * turn)[i % 2] if i >= 18 else 1
        posed[i] += (new_contour[i] - old_contour[i]) * far_ear_scale
    for name in ('contour', 'contourLine', 'clipContour'):
        nodes[name].set('d', path_with(contour, posed))

    front = 'C'.join(paths[4].get('d').split('C')[:10]).rstrip() + ' L245 115 L245 210 L-20 210 L-20 116 Z'
    side = numbers(PROFILE_CHEEK)
    if len(numbers(front)) != len(side):
        raise ValueError('Cheek front and profile must have matching segments')
    nodes['cheek'].set('d', path_with(front, (a + turn * (b-a) for a,b in zip(numbers(front), side))))

    face = canonical.find(f"{SVG}g[@id='face']")
    outline = canonical.find(f"{SVG}g[@id='eye-outline']")
    blush = canonical.findall(SVG + 'ellipse')
    for eye in head.findall(".//*[@data-eye]"):
        i = int(eye.get('data-eye'))
        eye[:] = []  # Keep the outer per-eye turn and opacity.
        if blush:
            eye.append(deepcopy(blush[i]))
        if outline is not None:
            rim = ET.SubElement(eye, SVG+'g', {k:v for k,v in outline.attrib.items() if k != 'id'})
            rim.append(deepcopy(outline[i]))
        group = ET.SubElement(eye, SVG+'g', {'transform': face.get('transform')})
        group.append(deepcopy(face.findall(SVG+'path')[i]))
        group.append(deepcopy(face.findall(SVG+'g')[i]))

    # Apply the canonical smile to the posed lip, keeping the nose connection
    # and foreshortening each half around its projected center.
    def lip(root):
        return next(p for p in root.iter(SVG+'path') if p.get('d', '').startswith('M110 139'))
    neutral = numbers(lip(original).get('d'))
    approved = numbers(lip(canonical).get('d'))
    template = nodes['lip'].get('d')
    mouth = numbers(template)
    half_scales = [(mouth[k] - mouth[4]) / (neutral[k] - neutral[4]) for k in (6, 18)]
    for i in range(len(mouth)):
        if i % 2:
            scale = 1 - .12 * turn
        else:
            scale = half_scales[0 if i <= 12 else 1]
        mouth[i] += (approved[i] - neutral[i]) * scale
    nodes['lip'].set('d', path_with(template, mouth))


def climb_path(climbs, coat, i):
    return climbs / ('crest' if i < 105 else 'wall') / coat / f'{i:03}.svg'


def pose_sources(walk, climbs, coat):
    rig = source_coat(coat)
    drawing, _ = COAT_HEADS[coat]
    canonical = ET.parse(ROOT / 'Artwork' / drawing).getroot()
    original = ET.fromstring(walk.read(f'heads/{rig}.svg'))
    for name in WALK_NAMES:
        svg = ET.fromstring(walk.read(f'{rig}/{name}.svg'))
        svg.remove(svg.find(SVG+'image'))  # The head sits above all articulated body layers.
        if coat == 'sesame':
            recolor(svg)
        key = f'{coat}-{name}'
        yield key, svg, (480, 402)
    for i in range(129):
        svg = ET.parse(climb_path(climbs, rig, i)).getroot()
        if coat == 'sesame':
            recolor(svg)
            # The climb rig paints the body outline and joint creases with SVG filters.
            for flood in svg.iter(SVG + 'feFlood'):
                color = flood.get('flood-color')
                flood.set('flood-color', PALETTE['#b97e38' if color == '#986831' else color])
        registered_face(svg[-1], canonical, original)
        key = f'{coat}-climb-{i:03}'
        yield key, svg, (794, 644)


def rasterize(scratch, jobs):
    (scratch / 'jobs.json').write_text(json.dumps(jobs))
    subprocess.run(['node', Path(__file__).with_name('rasterize_locomotion.cjs'), scratch], check=True)


def render_sources(walk, climbs, scratch, coats):
    jobs = []
    for coat in coats:
        for key, svg, size in pose_sources(walk, climbs, coat):
            (scratch / f'{key}.svg').write_bytes(ET.tostring(svg))
            jobs.append((key, *size))
    rasterize(scratch, jobs)


def walking(walk, scratch, out, coats):
    for coat in coats:
        rig = source_coat(coat)
        _, master = COAT_HEADS[coat]
        current = Image.open(ASSETS / master).convert('RGBA')
        if coat != 'sesame':
            previous = Image.open(io.BytesIO(walk.read(f'heads/{rig}.png'))).convert('RGBA')
        for name in WALK_NAMES:
            key = f'{coat}-{name}'
            placement = ET.fromstring(walk.read(f'{rig}/{name}.svg')).find(SVG+'image')
            new_head = register_head(current, placement)
            body = Image.open(scratch / f'{key}.png').convert('RGBA').crop(WALK_CROP)
            body.alpha_composite(new_head)
            if coat == 'sesame':
                body.save(out / f'{key}.png')
                continue
            # The archive has hand-finished ankle pixels in its PNGs. Replace only
            # the combined footprint of the old/new head (including its resampling fringe).
            old_head = register_head(previous, placement)
            mask = ImageChops.lighter(old_head.getchannel('A'), new_head.getchannel('A'))
            mask = mask.point(lambda p: 255 if p else 0).filter(ImageFilter.MaxFilter(5))
            sprite = Image.open(io.BytesIO(walk.read(f'{coat}/{name}.png'))).convert('RGBA').crop(WALK_CROP)
            sprite.paste(body, mask=mask)
            sprite.save(out / f'{key}.png')


def union(boxes):
    return min(b[0] for b in boxes), min(b[1] for b in boxes), max(b[2] for b in boxes), max(b[3] for b in boxes)


def ledges(scratch, out, coats):
    bounds = [[] for _ in range(129)]
    sesame_boxes = []
    for coat in coats:
        for first in range(0, 129, 24):
            atlas = Image.new('RGBA', (398 * 6, 322 * 4))
            for i in range(first, min(129, first + 24)):
                image = Image.open(scratch / f'{coat}-climb-{i:03}.png').convert('RGBA')
                tile = image.resize((397, 322), Image.Resampling.LANCZOS)
                box = tile.getbbox()
                if not box or min(box[0], box[1], 397-box[2], 322-box[3]) < 5:
                    raise ValueError(f'Clipped ledge pose: {coat} frame {i}')
                if coat == 'sesame':
                    sesame_boxes.append(box)
                else:
                    bounds[i].append(box)
                atlas.paste(tile, (398 * (i % 6), 322 * ((i-first) // 6)))
            atlas.save(out / f'{coat}-ledge-{first // 24}.png')
    if bounds[0]:
        boxes = [union(pose) for pose in bounds]
        boxes[105:] = [union(boxes[105:])] * 24  # Stable wall anchor throughout the vertical stride.
        records = [[x,y,r-x,b-y] for x,y,r,b in boxes]
        (out / 'ledge-bounds.json').write_text(json.dumps(records, separators=(',', ':')))
    else:
        records = json.loads((ASSETS / 'ledge-bounds.json').read_text())
        boxes = [(x, y, x + w, y + h) for x, y, w, h in records]
    for i, box in enumerate(sesame_boxes):
        if union((box, boxes[i])) != boxes[i]:
            raise ValueError(f'Sesame ledge {i} extends beyond registered bounds: {box}, {boxes[i]}')


def main(walk_source, climbs, output, sesame_only=False):
    from render_awake_tails import main as render_tails

    coats = ('sesame',) if sesame_only else tuple(COAT_HEADS)
    with TemporaryDirectory() as temp, zipfile.ZipFile(walk_source) as walk:
        scratch = Path(temp)
        staged = scratch / 'heads'
        staged.mkdir()
        render_sources(walk, climbs, scratch, coats)
        walking(walk, scratch, staged, coats)
        ledges(scratch, staged, coats)
        render_blinks(walk_source, staged, sesame_only=sesame_only)
        render_tails(walk_source, climbs, staged, sesame_only=sesame_only)
        output.mkdir(exist_ok=True, parents=True)
        for sprite in staged.iterdir():
            shutil.copyfile(sprite, output / sprite.name)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('walk_source', type=Path)
    parser.add_argument('climbs', type=Path)
    parser.add_argument('--output', type=Path, default=ASSETS)
    parser.add_argument('--sesame-only', action='store_true')
    args = parser.parse_args()
    main(args.walk_source, args.climbs, args.output, args.sesame_only)
