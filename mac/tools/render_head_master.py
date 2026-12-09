"""Render the open face (or the same face without eyes) at sprite-master resolution on macOS."""
from copy import deepcopy
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
import xml.etree.ElementTree as ET
from PIL import Image
from render_wag import ASSETS, COAT_HEADS, ROOT, SVG


def render_portrait(svg, crop, *, bare=False):
    root = deepcopy(svg)
    if bare:
        face = root.find(f"{SVG}g[@id='face']")
        for eye in face.findall(SVG + 'g'):
            face.remove(eye)
        outline = root.find(f"{SVG}g[@id='eye-outline']")
        if outline is not None:
            root.remove(outline)
    # The system renderer preserves the coat, blush and beret gradients. Match
    # the 5x registration used by the blink/gaze/standing eye layers.
    root.set('width', str(5 * int(root.get('width'))))
    root.set('height', str(5 * int(root.get('height'))))
    with TemporaryDirectory() as tmp:
        drawing = Path(tmp) / 'face.svg'
        image = drawing.with_suffix('.png')
        ET.ElementTree(root).write(drawing, encoding='utf-8')
        subprocess.run(['sips', '-s', 'format', 'png', drawing, '--out', image],
                       stdout=subprocess.DEVNULL, check=True)
        with Image.open(image) as result:
            return result.convert('RGBA').crop(crop)


if __name__ == '__main__':
    from render_blink import raster
    for drawing, master in COAT_HEADS.values():
        svg = ET.parse(ROOT / 'Artwork' / drawing).getroot()
        render_portrait(svg, raster(svg).getbbox()).save(ASSETS / master, optimize=True)
