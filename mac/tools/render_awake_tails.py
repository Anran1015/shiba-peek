"""Bake small replacement patches from visible curl pixels in registered walk/climb artwork.

Usage: python3 tools/render_awake_tails.py WALK_SOURCE.zip CLIMB_SVG_DIR
The climb directory has crest/black/000.svg through 104 and wall/black/105.svg through 128.
PIL and PyMuPDF are authoring dependencies. The release contains only PNG patches and their locations.
"""
import argparse
import base64
from copy import deepcopy
import io
import json
from math import cos, hypot, radians, sin
from pathlib import Path
import re
from tempfile import TemporaryDirectory
import xml.etree.ElementTree as ET
import zipfile

import fitz
from PIL import Image, ImageChops, ImageDraw, ImageFilter

HEADS = Path(__file__).resolve().parents[1] / 'Sources/ShibaPeek/Heads'
COATS = ('black', 'golden', 'white')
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


def patches(images, silhouette, root):
    band = silhouette.point(lambda a:255 if a else 0).filter(ImageFilter.MaxFilter(7))
    base = images[0]
    # Foreground pixels, including the head, feet, and back crossing the tail, are immutable.
    hold = Image.new('L',base.size)
    hold.putdata([255 if p[3] and not (m and tail_ink(p)) else 0 for p,m in zip(base.getdata(),band.getdata())])
    # A marginally translucent boundary protects the antialiased torso seam, too.
    hold = hold.filter(ImageFilter.MaxFilter(3))
    avoid_edge = Image.new('L',base.size,0)
    d=ImageDraw.Draw(avoid_edge); d.rectangle((3,3,base.width-4,base.height-4),fill=255)
    avoid_edge=avoid_edge.filter(ImageFilter.GaussianBlur(1.0))
    out=[[] for _ in images]; boxes=[]
    for angle in ANGLES:
        turned_hold = hold.rotate(angle, Image.Resampling.BILINEAR, center=root)
        safe = ImageChops.invert(ImageChops.lighter(hold,turned_hold).filter(ImageFilter.MaxFilter(3)))
        # Feather inside the permissible region, never over the protected body.
        safe=ImageChops.multiply(safe,safe.filter(ImageFilter.GaussianBlur(1)))
        region=ImageChops.lighter(band,band.rotate(angle,Image.Resampling.BILINEAR,center=root))
        safe=ImageChops.multiply(ImageChops.multiply(safe,region),avoid_edge)
        for j,im in enumerate(images):
            target=Image.composite(im.rotate(angle,Image.Resampling.BICUBIC,center=root),im,safe)
            delta=ImageChops.difference(im,target); diff=delta.getchannel('A')
            for ch in delta.convert('RGB').split(): diff=ImageChops.lighter(diff,ch)
            assert ImageChops.multiply(diff,hold).getbbox() is None
            b=diff.getbbox(); assert b is not None, (angle,root,im.size)
            boxes.append(b); out[j].append(target)
    crop=(min(b[0] for b in boxes),min(b[1] for b in boxes),max(b[2] for b in boxes),max(b[3] for b in boxes))
    return crop, [[im.crop(crop) for im in variants] for variants in out]


def legacy_tails(walk_path, climbs, heads):
    climb_bounds=json.loads((heads/'ledge-bounds.json').read_text()); records=[]; pages=[]; x=y=row_h=0
    sheets=[Image.new('RGBA',(1024,1800)) for _ in COATS]
    with zipfile.ZipFile(walk_path) as walk:
        for i in range(25+129):
            if i<25:
                key='stand' if i==0 else f'walk-{i-1:02}'
                drawing=ET.fromstring(walk.read('black/'+key+'.svg')); tail=drawing[9]
                images=[Image.open(heads/(c+'-'+key+'.png')).convert('RGBA') for c in COATS]
                mask=guide(tail,(480,402),'0 0 240 201').crop((77,51,405,365))
                px,py=transform((253.8,136),tail.get('transform'));pivot=(2*px-77,2*py-51)
            else:
                frame=i-25; tile=frame%24; offsetX=398*(tile%6);offsetY=322*(tile//6)
                bx,by,bw,bh=climb_bounds[frame]
                drawing=ET.parse(climbs/('crest' if frame<105 else 'wall')/'black'/f'{frame:03}.svg').getroot();tail=drawing[3]
                assert tail.find('.//*[@id="tail-back"]') is not None
                mask=guide(tail,(397,322),'-213 -181 397 322').crop((bx,by,bx+bw,by+bh))
                px,py=transform(transform((253.8,136),tail[0].get('transform')),tail.get('transform'));pivot=(px+213-bx,py+181-by)
                if tile==0:
                    pages=[Image.open(heads/f'{c}-ledge-{frame//24}.png').convert('RGBA') for c in COATS]
                images=[p.crop((offsetX+bx,offsetY+by,offsetX+bx+bw,offsetY+by+bh)) for p in pages]
            crop,variants=patches(images,mask,pivot);w,h=crop[2]-crop[0],crop[3]-crop[1]
            if x+4*w>1024: x=0;y+=row_h;row_h=0
            if y+h>sheets[0].height:
                enlarged=[Image.new('RGBA',(1024,sheets[0].height+1200)) for _ in COATS]
                for a,b in zip(enlarged,sheets): a.paste(b)
                sheets=enlarged
            records.append([crop[0],crop[1],w,h,x,y]);row_h=max(row_h,h)
            for sheet,choices in zip(sheets,variants):
                for k,patch in enumerate(choices): sheet.paste(patch,(x+k*w,y))
            x+=4*w
    for coat,sheet in zip(COATS,sheets): sheet.crop((0,0,1024,y+row_h)).save(heads/f'{coat}-tail-twitch.png')
    (heads/'tail-twitch.json').write_text(json.dumps(records,separators=(',',':'))+'\n')
    print(len(records),'registered poses × 4 tail angles × 3 coats; body protection passed')


def bend_tail(tail, pivot, angle, scale):
    """Turn the curl about its root, easing displacement to zero at the shared patch edge."""
    width, height = tail.size
    cx, cy = pivot
    def source(x, y):
        dx, dy = x - cx, y - cy
        edge = min(x, y, width - x, height - y)
        travel = hypot(dx, dy) * abs(radians(angle))
        t = max(0, min(1, (edge - 3*scale) / max(10*scale, 2.5*travel)))
        a = radians(angle) * t*t*(3 - 2*t)
        return cx + dx*cos(a) - dy*sin(a), cy + dx*sin(a) + dy*cos(a)
    mesh = []
    step = 3*scale
    for top in range(0, height, step):
        for left in range(0, width, step):
            right, bottom = min(left + step, width), min(top + step, height)
            quad = (*source(left, top), *source(left, bottom), *source(right, bottom), *source(right, top))
            mesh.append(((left, top, right, bottom), quad))
    return tail.transform(tail.size, Image.Transform.MESH, mesh, Image.Resampling.BICUBIC)


def sesame_tails(walk, climbs, heads, layout, scratch):
    from render_locomotion import pose_sources, rasterize
    from render_walk_blink import WALK_CROP, WALK_NAMES

    records = json.loads((layout / 'tail-twitch.json').read_text())
    bounds = json.loads((layout / 'ledge-bounds.json').read_text())
    poses = list(pose_sources(walk, climbs, 'sesame'))
    if len(poses) != len(records):
        raise ValueError('Tail placement count differs from the articulated rig')
    jobs = []
    for i, (key, svg, size) in enumerate(poses):
        tail = svg[9 if i < len(WALK_NAMES) else 3]
        if tail.find('.//*[@id="tail-back"]') is None:
            raise ValueError(f'Missing curl in {key}')
        isolated = ET.Element(svg.tag, svg.attrib)
        isolated.append(tail)
        (scratch / f'{key}-curl.svg').write_bytes(ET.tostring(isolated))
        jobs.append((key + '-curl', *size))
    rasterize(scratch, jobs)
    jobs = []
    atlas_size = (1024, max(y + h for _, _, _, h, _, y in records))
    sheet = Image.new('RGBA', atlas_size)
    crops = []
    for i, ((key, svg, size), (x, y, w, h, tx, ty)) in enumerate(zip(poses, records)):
        walking = i < len(WALK_NAMES)
        index = 9 if walking else 3
        tail = svg[index]
        scale = 1 if walking else 2
        root = (253.8, 136)
        if walking:
            left, top = x + WALK_CROP[0], y + WALK_CROP[1]
            px, py = transform(root, tail.get('transform'))
            pivot = (2*px - left, 2*py - top)
        else:
            bx, by, _, _ = bounds[i - len(WALK_NAMES)]
            left, top = x + bx, y + by
            px, py = transform(transform(root, tail[0].get('transform')), tail.get('transform'))
            pivot = (2*(px + 213 - left), 2*(py + 181 - top))
        crop = (left, top, left + w, top + h)
        native = tuple(v * scale for v in crop)
        curl = Image.open(scratch / f'{key}-curl.png').convert('RGBA')
        # Put only the isolated curl back into its original SVG layer. Torso, socks and face
        # then occlude it with the original vector paths, including their antialiased edges.
        vx, vy, vw, vh = svg.get('viewBox').split()
        image = ET.Element(SVG+'image', x=vx, y=vy, width=vw, height=vh)
        svg[index] = image
        for k, angle in enumerate(ANGLES):
            turned = curl.copy()
            turned.paste(bend_tail(curl.crop(native), pivot, angle, scale), native)
            png = io.BytesIO()
            turned.save(png, format='PNG')
            image.set('{http://www.w3.org/1999/xlink}href', 'data:image/png;base64,' + base64.b64encode(png.getvalue()).decode('ascii'))
            name = f'{key}-twist-{k}'
            (scratch / f'{name}.svg').write_bytes(ET.tostring(svg))
            jobs.append((name, *size))
            crops.append((name, scale, crop, (tx + k*w, ty)))
    rasterize(scratch, jobs)
    for name, scale, crop, dest in crops:
        frame = Image.open(scratch / f'{name}.png').convert('RGBA')
        if scale == 2:
            frame = frame.resize((397, 322), Image.Resampling.LANCZOS)
        sheet.paste(frame.crop(crop), dest)
    sheet.save(heads / 'sesame-tail-twitch.png')


def main(walk_path, climbs, heads=HEADS, *, sesame_only=False):
    if not sesame_only:
        legacy_tails(walk_path, climbs, heads)
    with zipfile.ZipFile(walk_path) as walk, TemporaryDirectory() as temp:
        sesame_tails(walk, climbs, heads, HEADS if sesame_only else heads, Path(temp))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('walk_source', type=Path)
    parser.add_argument('climbs', type=Path)
    parser.add_argument('--sesame-only', action='store_true')
    args = parser.parse_args()
    main(args.walk_source, args.climbs, sesame_only=args.sesame_only)
