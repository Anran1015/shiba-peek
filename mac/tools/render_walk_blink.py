"""Transfer the existing blink artwork onto the heads in the original walk SVG archive."""
import argparse
import json
from pathlib import Path
import xml.etree.ElementTree as ET
import zipfile

from PIL import Image, ImageChops, ImageFilter
from render_blink import OPENNESS, eye_layer, raster
from render_wag import ASSETS, COAT_HEADS, ROOT, SVG
from copy import deepcopy


def approved_lids(coat):
    # Use the same eye groups, lid curves and five poses that generated full-blink.
    svg=ET.parse(ROOT/'Artwork'/COAT_HEADS[coat][0]).getroot()
    crop=raster(svg).getbbox()
    outline=svg.find(f"{SVG}g[@id='eye-outline']")
    face=next(g for g in svg.findall(SVG+'g') if g.get('transform','').startswith('translate(48.5'))
    eyes=ET.Element(face.tag,face.attrib)
    eyes.extend(deepcopy(face.findall(SVG+'g')))
    opened=eye_layer(svg,outline,eyes,coat,1).crop(crop).getchannel('A')
    phases=[]
    for openness in OPENNESS:
        lids=eye_layer(svg,outline,eyes,coat,openness).crop(crop)
        ink=ImageChops.lighter(opened,lids.getchannel('A'))
        mask=ink.point(lambda a:255 if a else 0).filter(ImageFilter.MaxFilter(11))
        patch=Image.new('RGBA',lids.size,svg.find(SVG+'path').get('fill'))
        patch.alpha_composite(lids);patch.putalpha(mask);phases.append(patch)
    return phases


def register(walk_archive):
    atlas_rows = {coat: [] for coat in COAT_HEADS}
    offsets = []
    names = ['stand'] + [f'walk-{i:02}' for i in range(24)]
    with zipfile.ZipFile(walk_archive) as source:
        lids = {coat: approved_lids(coat) for coat in COAT_HEADS}
        for name in names:
            boxes, row = [], {}
            for coat, (_, master) in COAT_HEADS.items():
                head = ET.fromstring(source.read(f'{coat}/{name}.svg')).find('{http://www.w3.org/2000/svg}image')
                assert head is not None and not head.get('transform')
                with Image.open(ASSETS / master) as original:
                    master_w, master_h = original.size
                # The registered walk render is 2x, cropped at (77,51).
                x,y,w,h = [2*float(head.get(key)) for key in ('x','y','width','height')]
                sx,sy = master_w/w, master_h/h
                matrix = (sx/3,0,(77-x)*sx,0,sy/3,(51-y)*sy)
                with Image.open(ASSETS / f'{coat}-{name}.png') as sprite:
                    size = sprite.size
                large = (size[0]*3, size[1]*3)
                phases = [im.transform(large, Image.Transform.AFFINE, matrix, Image.Resampling.BICUBIC)
                          .resize(size, Image.Resampling.LANCZOS) for im in lids[coat]]
                row[coat] = phases
                boxes += [im.getbbox() for im in phases]
            box=(min(b[0] for b in boxes),min(b[1] for b in boxes),max(b[2] for b in boxes),max(b[3] for b in boxes))
            offsets.append(box[:2])
            for coat, phases in row.items(): atlas_rows[coat].append([im.crop(box) for im in phases])
    tile_w=max(tile.width for phase in atlas_rows['black'] for tile in phase)
    tile_h=max(tile.height for phase in atlas_rows['black'] for tile in phase)
    for coat, rows in atlas_rows.items():
        sheet=Image.new('RGBA',(5*tile_w,len(names)*tile_h))
        for j, phases in enumerate(rows):
            for i, tile in enumerate(phases): sheet.paste(tile,(i*tile_w,j*tile_h))
        sheet.save(ASSETS/f'{coat}-walk-blink.png',optimize=True)
    (ASSETS/'walk-blink-offsets.json').write_text(json.dumps(offsets,separators=(',',':'))+chr(10))
    print(f'{len(names)} poses per coat; 5 phases, {tile_w}×{tile_h} per tile')


if __name__ == '__main__':
    parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('walk_source',type=Path)
    register(parser.parse_args().walk_source)
