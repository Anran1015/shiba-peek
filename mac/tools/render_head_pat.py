"""Bake the native and site head-pat faces. Run after render_head_master and render_blink on macOS."""
import argparse
from bisect import bisect_left
from copy import deepcopy
from io import BytesIO
from math import ceil, cos, hypot, pi, radians, sin
from pathlib import Path
import re
from tempfile import TemporaryDirectory
import xml.etree.ElementTree as ET

from PIL import Image
from render_blink import CLOSED_LIDS
from render_head_master import render_portrait
from render_wag import ASSETS, COAT_HEADS, RESAMPLE, ROOT, SVG, DogDrawing, FPS, frame_size, asset_prefix, smooth

# Sprite order is indexed by the shipping motion clock (including its reduced-motion pose).
EXPRESSIONS = ((0, 0), (0, 1), (0, 3), (1, 4), (1, 5), (2, 6), (3, 6), (4, 6), (5, 6),
               (6, 6), (7, 6), (8, 6), (4, 5), (3, 5), (2, 4), (1, 3), (0, 2))
EAR_FOLDS = (0, .12, .26, .42, .58, .73, .85, .95, 1)
BLINK_CELLS = (None, 4, 0, 3, 1, 2, 2)
EXPRESSION_RECT = (8, 0, 184, 154)
SHAKE_RECT = (10, 0, 180, 152)
YAW = ((0, 0), (69, 10), (141, -42), (215, 40), (283, -32), (349, 22),
       (409, -12), (472, 5), (529, -1.2), (566, 0))
SQUEEZE = ((0, 0), (60, .12), (105, .84), (320, .87), (397, .65), (480, .18), (535, 0))
# Control points in the source SVG's 220 x 202 coordinate system. The coat SVG
# supplies the open shape, colors, gradients, brows, nose, blush and smile.
FOLDED_TOP = 'M34 71 C24 69 14 58 11 49 C8 40 42 32 72 39 C89 32 121 32 148 39 C173 31 201 36 208 42 C211 49 197 62 186 69 '
FOLDED_LINING = (
    'M32 63 C26 62 19 55 18 51 C16 47 37 42 54 40 Q41 49 32 63 Z',
    'M162 41 C178 38 192 40 199 43 C204 45 196 53 187 61 Q178 48 162 41 Z',
    'M31 60 Q25 55 23 51 L43 44 Q36 51 31 60 Z M174 42 L195 45 Q193 50 186 55 Z',
)
# The front-to-profile rig's positive yaw keys, with one cubic per front cheek segment.
PROFILE = ('M35 73 C35 53 34 31 43 20 C51 16 70 31 83 42 C105 36 129 38 146 43 '
           'C151 34 158 24 166 27 C172 30 169 49 167 60 C172 68 180 104 193 114 '
           'C198 123 195 133 187 140 C174 154 158 175 134 182 C126 184 116 185 105 184 '
           'C79 183 55 174 41 160 C28 147 22 132 23 115 C23 99 30 84 35 73 Z')
PROFILE_BIB = ('M22 119 C27 118 33 115 40 115 C47 115 54 122 66 126 C80 131 95 132 110 128 '
               'C123 124 134 119 145 117 C155 115 166 113 176 113 C184 113 189 115 194 117 '
               'C197 119 204 120 209 121 C212 120 217 121 224 120 C231 120 240 118 244 117')
PROFILE_LIP = 'M187 127 Q187 131 181 135 M161 137 C166 143 176 141 181 135 C185 133 189 131 190 129'
PAIR = re.compile(r'(-?[\d.]+)\s+(-?[\d.]+)')


def points(path):
    return [tuple(map(float, pair)) for pair in PAIR.findall(path)]


def coordinates(path, values):
    values = iter(values)
    def replace(_):
        x, y = next(values)
        return f'{x:.4f} {y:.4f}'
    return PAIR.sub(replace, path)


def morph(path, target, progress, arc=False):
    result = []
    origin = points(path)
    if len(origin) != len(target):
        raise ValueError('Mismatched control points in head-pat pose')
    for (x, y), (tx, ty) in zip(origin, target):
        dx, dy = tx-x, ty-y
        bend = sin(pi*progress)*hypot(dx, dy) if arc else 0
        result.append((x + dx*progress + (-.1 if x < 110 else .1)*bend, y + dy*progress - .11*bend))
    return coordinates(path, result)


def curve(keys, time):
    """Monotone cubic Hermite interpolation used by the original head shake."""
    i = bisect_left([key[0] for key in keys], time)
    if i == 0:
        return keys[0][1]
    if i == len(keys):
        return keys[-1][1]
    slopes = [(b-a)/(end-start) for (start, a), (end, b) in zip(keys, keys[1:])]
    def tangent(j):
        if j == 0 or j == len(keys)-1 or slopes[j-1]*slopes[j] <= 0:
            return 0
        return 2*slopes[j-1]*slopes[j]/(slopes[j-1]+slopes[j])
    (start, a), (end, b) = keys[i-1:i+1]
    u = (time-start)/(end-start)
    v = 1-u
    return a*v*v*(1+2*u) + b*u*u*(3-2*u) + (end-start)*u*v*(tangent(i-1)*v-tangent(i)*u)


def render(root):
    # Same native master crop and two resizes as the resting portrait, with 149
    # extra master pixels on either side for the moving ears (59 intermediate pixels).
    master = render_portrait(root, (-48, 9, 1144, 938)).resize((472, 368), RESAMPLE)
    canvas = Image.new('RGBA', (988, 624))
    canvas.paste(master, (13, 145))
    padded = Image.new('RGBA', (378, 189))
    padded.paste(canvas.crop((2, 126, 988, 624)).resize((374, 189), RESAMPLE), (2, 0))
    return padded


def expression_frames(source, coat):
    ears = []
    for amount in EAR_FOLDS:
        root = deepcopy(source)
        outer, left, right, tips, _, border = root.findall(SVG+'path')[:6]
        shell = outer.get('d')
        folded = points(FOLDED_TOP) + points(shell)[len(points(FOLDED_TOP)):-1] + [(34, 71)]
        for path in (outer, border):
            path.set('d', morph(shell, folded, amount, arc=True))
        for path, target in zip((left, right, tips), FOLDED_LINING):
            path.set('d', morph(path.get('d'), points(target), amount, arc=True))
        ears.append(render(root))
    with Image.open(ASSETS / (asset_prefix(coat)+'full-blink.png')) as atlas:
        if atlas.size != (5*330, 189):
            raise ValueError(f'Unexpected blink atlas layout for {coat}')
        for ear, lid in EXPRESSIONS:
            head = ears[ear].copy()
            cell = BLINK_CELLS[lid]
            if cell is not None:
                head.alpha_composite(atlas.crop((330*cell, 0, 330*(cell+1), 189)).convert('RGBA'), (24, 0))
            yield head.crop(EXPRESSION_RECT)


def wrap(parent, child, transform):
    group = ET.Element(SVG+'g', {'transform': transform})
    parent.insert(list(parent).index(child), group)
    parent.remove(child)
    group.append(child)
    return group


def eye_pose(root, coat, angle, squeeze):
    face = root.find(f"{SVG}g[@id='face']")
    outline = root.find(f"{SVG}g[@id='eye-outline']")
    turn = abs(angle)/75
    blend = max(0, min(1, (squeeze-.4)/.4))
    brows, eyes = face.findall(SVG+'path'), face.findall(SVG+'g')
    if len(brows) != 2 or len(eyes) != 2:
        raise ValueError('The head-pat rig needs a separate brow and eye for each side')
    for i, (brow, eye) in enumerate(zip(brows, eyes)):
        x, y = ((80, 107), (140, 106))[i]
        far = (angle < 0 and i == 0) or (angle > 0 and i == 1)
        nx = 110+(x-110)*cos(radians(angle))+50*sin(radians(angle))
        ny = y-turn*(7 if far else 4)
        width = 1-turn*(.83 if far else .09)
        layer = ET.Element(SVG+'g', {'transform': f'translate({nx} {ny}) scale({width} {1-.12*turn}) translate({-x} {-y})'})
        root.insert(list(root).index(face), layer)
        if far:
            layer.set('opacity', str(1-smooth((turn-.53)/.34)))
        ET.SubElement(layer, SVG+'g', {'transform': face.get('transform')}).append(brow)
        eyelid = ET.SubElement(layer, SVG+'g', {'opacity': str(1-blend), 'transform': f'translate(0 109) scale(1 {1-squeeze}) translate(0 -109)'})
        if outline is not None:
            rim = ET.SubElement(eyelid, SVG+'g', {k:v for k,v in outline.attrib.items() if k != 'id'})
            rim.append(outline[i])
        ET.SubElement(eyelid, SVG+'g', {'transform': face.get('transform')}).append(eye)
        if blend:
            lid = ET.SubElement(layer, SVG+'g', {'opacity': str(blend), 'fill': 'none', 'stroke-linecap': 'round'})
            if outline is not None and coat != 'white':
                ET.SubElement(lid, SVG+'path', {'d': CLOSED_LIDS[i], 'stroke': outline.get('stroke'), 'opacity': '.6', 'stroke-width': str(2.8+float(outline.get('stroke-width'))/2)})
            ET.SubElement(lid, SVG+'path', {'d': CLOSED_LIDS[i], 'stroke': eye.find(SVG+'path').get('fill'), 'stroke-width': '2.8'})
    root.remove(face)
    if outline is not None:
        root.remove(outline)


def turn_shell(root, angle, drag):
    turn = abs(angle)/75
    outer, left, right, tips, bib, border = root.findall(SVG+'path')[:6]
    shell = points(PROFILE)
    markings = points(PROFILE_BIB)
    if angle < 0:
        # Reverse cubic handles as well as endpoints. Start at the other ear root (fifth cubic).
        ring = shell[:-1]
        shell = [(220-x, y) for x, y in (ring[(15-i) % len(ring)] for i in range(len(shell)))]
        markings = [(220-x, y) for x, y in reversed(markings)]
    def flex(x, y):
        weight = max(0, min(1, (69-y)/44))*max(0, min(1, (abs(x-110)-39)/24))
        return x+weight*drag, y+weight*abs(drag)*.82
    shape = morph(outer.get('d'), shell, turn)
    shape = coordinates(shape, (flex(x,y) for x,y in points(shape)))
    for path in (outer, border):
        path.set('d', shape)
    for i, ear in enumerate((left, right)):
        far = i == int(angle > 0)
        if far:
            pivot = 170 if i else 50
            dx = (pivot*.46 + (-3 if i else 3))*turn
            ear.set('transform', f'translate({dx} {7*turn}) scale({1-.46*turn} {1-.17*turn})')
        else:
            ear.set('transform', f'translate({(-6 if i else 6)*turn} {2*turn})')
    for ear in (left, right, tips):
        ear.set('d', coordinates(ear.get('d'), (flex(x,y) for x,y in points(ear.get('d')))))
    tips.set('opacity', str(1-turn))
    # Extend the lower fill past the outline and clip it to the turning silhouette.
    # Keep the original bottom edge's y range to preserve its vertical gradient.
    top = bib.get('d').split('C')[:10]
    bib.set('d', morph('C'.join(top), markings, turn) + ' L250 186 L-30 186 Z')
    clip = ET.SubElement(root.find(SVG+'defs'), SVG+'clipPath', {'id':'pat-cheek-clip'})
    ET.SubElement(clip, SVG+'path', {'d':shape})
    bib.set('clip-path','url(#pat-cheek-clip)')
    for blush in root.findall(SVG+'ellipse'):
        x = float(blush.get('cx'))
        nx = 110+(x-110)*cos(radians(angle))+50*sin(radians(angle))
        wrap(root, blush, f'translate({nx} {-3*turn}) scale({1-.25*turn} 1) translate({-x} 0)')


def turn_muzzle(root, angle):
    turn, side = abs(angle)/75, angle/75
    lip = next(p for p in root.iter(SVG+'path') if p.get('d','').startswith('M110 139'))
    target = points(PROFILE_LIP)
    if angle < 0:
        # The vertical philtrum keeps its order, the two smile cubics exchange ends.
        target = [(220-x, y) for x,y in target[:3]+list(reversed(target[3:]))]
    lip.set('d', morph(lip.get('d'), target, turn))
    parent = next(el for el in root.iter() if lip in list(el))
    noses = [p for p in parent.findall(SVG+'path') if p is not lip]
    if parent is root:
        noses = noses[6:]  # Shell, three ear linings, bib and border precede the nose.
    for nose in noses:
        wrap(parent, nose, f'translate({110+77*side} {132-11*turn}) rotate({-6*side}) scale({1-.16*turn} {1-.06*turn}) translate(-110 -132)')


def shake_frames(source, coat):
    for i in range(35):
        root = deepcopy(source)
        t = i*1000/60
        angle = curve(YAW, t)
        if angle:
            turn_shell(root, angle, .115*(curve(YAW, t-18)-angle))
            eye_pose(root, coat, angle, curve(SQUEEZE, t))
            turn_muzzle(root, angle)
        cap_angle = curve(YAW, t-17)/75
        if cap_angle:
            cap = next(g for g in root.findall(SVG+'g') if g.get('transform','').startswith('rotate('))
            turn = abs(cap_angle)
            wrap(root, cap, f'translate({108+5*cap_angle} {41+2*turn}) scale({1-.23*turn} {1+.045*turn}) skewY({-4*cap_angle}) translate(-108 -41)')
        yield render(root).crop(SHAKE_RECT)


def sheet(frames, columns):
    frames = list(frames)
    w, h = frames[0].size
    atlas = Image.new('RGBA', (columns*w, ceil(len(frames)/columns)*h))
    for i, frame in enumerate(frames):
        atlas.paste(frame, (i%columns*w, i//columns*h))
    output = BytesIO()
    atlas.save(output, format='WEBP', lossless=True, exact=True, method=6)
    return output.getvalue()


# Two damped flicks from the shared head-pat clock. The wag rig adds its own tip delay.
PAT_TAIL_KEYS = ((0, 0), (.073, 7.8), (.164, -6.1), (.214, 0), (.280, 5.2), (.357, -3.4), (.423, 0))


def pat_tail_angle(seconds):
    if seconds <= 0 or seconds >= PAT_TAIL_KEYS[-1][0]:
        return 0
    for (start, a), (end, b) in zip(PAT_TAIL_KEYS, PAT_TAIL_KEYS[1:]):
        if seconds <= end:
            return a + (b - a) * smooth((seconds - start) / (end - start))


def tail_frames(coat):
    dog = DogDrawing(coat)
    rate = 50
    count = ceil((PAT_TAIL_KEYS[-1][0] + .072) * rate) + 1
    for i in range(count):
        frame = dog.frame(FPS * i / rate, tail_angle=pat_tail_angle)
        yield frame.resize(frame_size(), RESAMPLE).crop((188, 10, 306, 120))


def sync_windows_sheets():
    # WPF can open PNGs without installing an optional WebP codec.
    folder = ROOT.parent / 'windows' / 'Heads'
    with TemporaryDirectory(dir=folder, prefix='head-pat-stage-') as stage:
        for coat in COAT_HEADS:
            for pose in ('expression', 'shake', 'tail'):
                stem = f'head-pat-{coat}-{pose}'
                target = folder / (stem + '.png')
                staged = Path(stage) / target.name
                with Image.open(ASSETS / (stem + '.webp')) as source:
                    source.convert('RGBA').save(staged, optimize=True)
                if not target.is_file() or target.read_bytes() != staged.read_bytes():
                    staged.replace(target)


def main():
    outputs = {}
    for coat, (drawing, _) in COAT_HEADS.items():
        source = ET.parse(ROOT/'Artwork'/drawing).getroot()
        outputs[f'head-pat-{coat}-expression.webp'] = sheet(expression_frames(source, coat), 6)
        outputs[f'head-pat-{coat}-shake.webp'] = sheet(shake_frames(source, coat), 7)
        outputs[f'head-pat-{coat}-tail.webp'] = sheet(tail_frames(coat), 9)
    # Stage beside each consumer so a renderer can never read a half-written WebP.
    for folder in (ASSETS, ROOT.parent/'docs/assets/pet/pat'):
        with TemporaryDirectory(dir=folder, prefix='head-pat-stage-') as stage:
            for name, data in outputs.items():
                target = folder/name
                if target.is_file() and target.read_bytes() == data:
                    continue
                staged = Path(stage)/name
                staged.write_bytes(data)
                staged.replace(target)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--sync-windows', action='store_true',
                        help='Only convert the existing head-pat atlases for WPF.')
    if not parser.parse_args().sync_windows:
        main()
    sync_windows_sheets()
