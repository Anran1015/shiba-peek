"""Render each coat from the artist's approved faces and two-layer tail drawing."""
from copy import deepcopy
from pathlib import Path
import bisect
import io
import math
import re
import xml.etree.ElementTree as ET

import fitz
from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
ASSETS = ROOT / 'Sources/ShibaPeek/Heads'
COAT_HEADS = {'black': ('shiba-fine-outline.svg', 'icon-master.png'),
              'golden': ('golden-head.svg', 'golden-master.png'),
              'sesame': ('sesame-head.svg', 'sesame-master.png'),
              'white': ('white-shiba-brown-eyes.svg', 'white-master.png')}
SVG = '{http://www.w3.org/2000/svg}'
ET.register_namespace('', SVG[1:-1])
SAMPLE_SCALE = 3
FPS = 25
FRAME_COUNT = 145
COLUMNS = 12
CROP = (20, 42, 310, 208)
POINTS_PER_UNIT = 44.8 / 118
WHITE_COAT = {'#414144': '#ffffff', '#353639': '#ffffff', '#48372f': '#77695d',
              '#e7dfd4': '#ffffff', '#fbf7f0': '#ffffff', '#b4a99e': '#bcafa5',
              '#584f49': '#b3aaa4', '#4e4b4d': '#ffffff', '#30282a': '#77695d'}
RESAMPLE = Image.Resampling.LANCZOS
KEYS = [(0,0),(.07,-2.8),(.23,14.4),(.42,-11.8),(.64,16.0),(.83,-7.8),(1.02,6.2),(1.24,-1.7),
        (1.43,.8),(1.62,0),(1.84,0),(1.98,-6.8),(2.14,12.5),(2.31,-14.5),(2.50,16.4),
        (2.68,-10.7),(2.88,12.2),(3.10,-7.6),(3.32,4.2),(3.50,-1.5),(3.71,.6),(3.92,0),
        (4.11,0),(4.25,8.2),(4.43,-12.1),(4.66,15.2),(4.86,-9.6),(5.10,7.3),(5.35,-2.7),
        (5.52,1.1),(5.69,0),(5.8,0)]
TIMES = [time for time, angle in KEYS]
PAIRS = re.compile(r'(-?[0-9]+(?:[.][0-9]+)?)[ ]+(-?[0-9]+(?:[.][0-9]+)?)')


def smooth(value):
    value = max(0, min(1, value))
    return value * value * (3 - 2 * value)


def angle_at(time):
    time %= FRAME_COUNT / FPS
    index = min(len(KEYS)-2, bisect.bisect_right(TIMES, time)-1)
    t0, a0 = KEYS[index]
    t1, a1 = KEYS[index+1]
    u = (time-t0) / (t1-t0)
    u += (.10 if a1 > a0 else -.10) * u * (1-u)
    return a0 + (a1-a0) * smooth(u)


def rotate(x, y, px, py, angle):
    angle = math.radians(angle)
    dx, dy = x-px, y-py
    return px+math.cos(angle)*dx-math.sin(angle)*dy, py+math.sin(angle)*dx+math.cos(angle)*dy


def render(element):
    with fitz.open(stream=ET.tostring(element), filetype='svg') as document:
        pixels = document[0].get_pixmap(matrix=fitz.Matrix(SAMPLE_SCALE, SAMPLE_SCALE), alpha=True)
        return Image.open(io.BytesIO(pixels.tobytes('png'))).convert('RGBA')


def edge_head(head, angle):
    tilted = head.rotate(angle, resample=Image.Resampling.BICUBIC, expand=True)
    tilted = tilted.crop(tilted.getbbox())
    return tilted.resize((134, round(134*tilted.height/tilted.width)), RESAMPLE)


def place_head(canvas, head):
    width = 118*SAMPLE_SCALE
    scaled = head.resize((width, round(head.height*width/head.width)), RESAMPLE)
    canvas.alpha_composite(scaled, (83*SAMPLE_SCALE-width//2, 171*SAMPLE_SCALE-scaled.height))


def frame_size():
    return (round((CROP[2]-CROP[0])*POINTS_PER_UNIT*3), round((CROP[3]-CROP[1])*POINTS_PER_UNIT*3))


def asset_prefix(coat):
    return '' if coat == 'black' else coat + '-'


class DogDrawing:
    def __init__(self, coat, shorten=18.75, artwork=None):
        self.shorten = shorten
        self.coat = coat
        if artwork is None:
            body_file = f'{coat}-body.svg' if coat in ('golden', 'sesame') else 'body.svg'
            artwork = ROOT / 'Artwork' / body_file
        drawing = ET.parse(artwork).getroot()
        if coat == 'white':
            for shape in drawing.iter():
                for key in ('fill', 'stroke'):
                    color = shape.get(key)
                    if color in WHITE_COAT:
                        shape.set(key, WHITE_COAT[color])
        self.tails = [drawing.find(f"{SVG}g[@id='tail-{name}']") for name in ('back','front')]
        for tail in self.tails:
            drawing.remove(tail)
        # Shorten only the midsection, keeping the paws and the rounded rump rigid.
        def shorten_body(match):
            x, y = map(float, match.groups())
            return f'{x - shorten*smooth((x-144)/74):.3f} {y:.3f}'
        if shorten:
            for path in drawing.iter(SVG+'path'):
                path.set('d', PAIRS.sub(shorten_body, path.get('d')))
        self.underlay = render(drawing)
        self.body = self.underlay.copy()
        self.head = Image.open(ASSETS / COAT_HEADS[coat][1]).convert('RGBA')
        place_head(self.body, self.head)
        self.canvas = ET.Element(drawing.tag, drawing.attrib)

    def frame(self, index, *, include_head=True, tail_angle=angle_at):
        time = index/FPS
        base, mid, tip = (tail_angle(time-delay) for delay in (0,.032,.072))
        def bend(match):
            x, y = map(float, match.groups())
            reach = smooth((138-y)/37)
            fold = reach*smooth((290-x)/63)
            x,y = rotate(x,y,267,95,(tip-mid)*.75*fold)
            x,y = rotate(x,y,269,118,(mid-base)*.92*reach)
            x,y = rotate(x,y,253.8,136,base)
            return f'{x-self.shorten:.3f} {y:.3f}'
        layers = []
        for tail in self.tails:
            svg = deepcopy(self.canvas)
            group = deepcopy(tail)
            for path in group:
                path.set('d', PAIRS.sub(bend,path.get('d')))
            svg.append(group)
            layers.append(render(svg))
        animal = Image.alpha_composite(layers[0], self.body if include_head else self.underlay)
        animal.alpha_composite(layers[1])
        crop = tuple(n*SAMPLE_SCALE for n in CROP)
        left, top, right, bottom = animal.getbbox()
        assert crop[0] <= left and crop[1] <= top and crop[2] >= right and crop[3] >= bottom
        return animal.crop(crop)

    def save_sprites(self):
        prefix = asset_prefix(self.coat)
        for name, angle in [('rest',10), ('hover',6)]:
            edge_head(self.head, angle).save(ASSETS/(prefix+name+'.png'))
        width, height = frame_size()
        underlay = self.frame(0, include_head=False).resize((width, height), RESAMPLE)
        underlay.save(ASSETS / (prefix + 'curious-underlay.png'), optimize=True)
        atlas = Image.new('RGBA',(width*COLUMNS,height*math.ceil(FRAME_COUNT/COLUMNS)))
        for index in range(FRAME_COUNT):
            frame = self.frame(index).resize((width,height),RESAMPLE)
            atlas.paste(frame, (index%COLUMNS*width,index//COLUMNS*height))
            if index == 0:
                frame.save(ASSETS/(prefix+'full.png'))
        atlas.save(ASSETS/(prefix+'wag-atlas.png'))


if __name__ == '__main__':
    for coat in COAT_HEADS:
        DogDrawing(coat).save_sprites()

