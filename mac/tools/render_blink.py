"""Bake the hover preview's five eyelid poses over the approved, open-eye master sprites."""
from copy import deepcopy
import io
import xml.etree.ElementTree as ET

import fitz
from PIL import Image, ImageChops, ImageFilter
from render_wag import ASSETS, COAT_HEADS, CROP, RESAMPLE, ROOT, SAMPLE_SCALE, SVG, asset_prefix, edge_head, frame_size, place_head

OPENNESS = (.64, .24, 0, .37, .75)
CLOSED_LIDS = ('M66.9 106.5 C72.4 110.6 81.5 113.0 92.5 110.8',
               'M129.8 110.4 C136.6 112.3 144.1 110.0 150.3 105.5')


def raster(svg):
    with fitz.open(stream=ET.tostring(svg), filetype='svg') as document:
        pixels = document[0].get_pixmap(matrix=fitz.Matrix(5, 5), alpha=True)
        return Image.open(io.BytesIO(pixels.tobytes('png'))).convert('RGBA')


def eye_layer(svg, outline, eyes, coat, openness):
    root = ET.Element(svg.tag, svg.attrib)
    if openness:
        squint = ET.SubElement(root, SVG+'g', {'transform': f'translate(0 109) scale(1 {openness}) translate(0 -109)'})
        if outline is not None:
            squint.append(deepcopy(outline))
        pupils = deepcopy(eyes)
        for dot in pupils.iter(SVG+'circle'):
            dot.set('opacity', str(max(0, (openness-.3)/.7)))
        squint.append(pupils)
    else:
        ink = next(eyes.iter(SVG+'path')).get('fill')
        for curve in CLOSED_LIDS:
            style = {'d':curve, 'fill':'none', 'stroke-linecap':'round'}
            if outline is not None and coat != 'white':
                rim_width = 2.8 + float(outline.get('stroke-width')) / 2
                ET.SubElement(root, SVG+'path', dict(style, stroke=outline.get('stroke'), opacity='.6', **{'stroke-width':str(rim_width)}))
            ET.SubElement(root, SVG+'path', dict(style, stroke=ink, **{'stroke-width':'2.8'}))
    return raster(root)


def poses(head):
    canvas = Image.new('RGBA', (CROP[2]*SAMPLE_SCALE, CROP[3]*SAMPLE_SCALE))
    place_head(canvas, head)
    full = canvas.crop(tuple(n*SAMPLE_SCALE for n in CROP)).resize(frame_size(), RESAMPLE)
    return {'rest':edge_head(head,10), 'hover':edge_head(head,6), 'full':full}


def generate(coat, drawing, master):
    prefix = asset_prefix(coat)
    svg = ET.parse(ROOT/'Artwork'/drawing).getroot()
    crop = raster(svg).getbbox()
    source = Image.open(ASSETS/master).convert('RGBA')
    assert (crop[2]-crop[0],crop[3]-crop[1]) == source.size
    outline = svg.find(f"{SVG}g[@id='eye-outline']")
    face = next(g for g in svg.findall(SVG+'g') if g.get('transform','').startswith('translate(48.5'))
    eyes = ET.Element(face.tag, face.attrib)
    eyes.extend(deepcopy(face.findall(SVG+'g')))
    # Erase only the original eye ink, including its antialiased edge.
    old_eyes = eye_layer(svg,outline,eyes,coat,1).crop(crop).getchannel('A')
    erase = old_eyes.point(lambda a: 255 if a else 0).filter(ImageFilter.MaxFilter(5))
    clean = source.copy()
    clean.paste(svg.find(SVG+'path').get('fill'), (0,0,*source.size), erase)
    opened = poses(source)
    sheets = {name:Image.new('RGBA',(im.width*len(OPENNESS),im.height)) for name,im in opened.items()}
    for i,openness in enumerate(OPENNESS):
        head = clean.copy()
        head.alpha_composite(eye_layer(svg,outline,eyes,coat,openness).crop(crop))
        for name,changed in poses(head).items():
            box = ImageChops.difference(changed.convert('RGB'),opened[name].convert('RGB')).getbbox()
            left,top,right,bottom = box
            box = (left-2,top-2,right+2,bottom+2)
            patch = changed.crop(box)
            assert patch.getchannel('A').getextrema() == (255,255)
            sheets[name].paste(patch,(i*changed.width+box[0],box[1]))
    for name,sheet in sheets.items():
        sheet.save(ASSETS/(prefix+name+'-blink.png'),optimize=True)
    mask = Image.new('RGBA',opened['full'].size,'white')
    mask.putalpha(opened['full'].getchannel('A'))
    mask.save(ASSETS/(prefix+'full-face-mask.png'),optimize=True)


if __name__ == '__main__':
    for coat, (drawing, master) in COAT_HEADS.items():
        generate(coat, drawing, master)

