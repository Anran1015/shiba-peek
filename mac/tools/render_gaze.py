"""Bake aperture, pupil and eyelid layers for the reclining pose, using its existing Retina alignment."""
from copy import deepcopy
import xml.etree.ElementTree as ET
from PIL import Image, ImageChops, ImageFilter
from render_blink import OPENNESS, eye_layer, raster
from render_wag import ASSETS, COAT_HEADS, CROP, ROOT, SVG, RESAMPLE, SAMPLE_SCALE, asset_prefix, frame_size, place_head


def full_layer(head):
    canvas = Image.new('RGBA',(CROP[2]*SAMPLE_SCALE,CROP[3]*SAMPLE_SCALE))
    place_head(canvas,head)
    return canvas.crop(tuple(n*SAMPLE_SCALE for n in CROP)).resize(frame_size(),RESAMPLE)


def generate(coat, drawing, master):
    prefix = asset_prefix(coat)
    svg = ET.parse(ROOT/'Artwork'/drawing).getroot()
    crop = raster(svg).getbbox()
    head = Image.open(ASSETS/master).convert('RGBA')
    outline = svg.find(f"{SVG}g[@id='eye-outline']")
    face = next(g for g in svg.findall(SVG+'g') if g.get('transform','').startswith('translate(48.5'))
    eyes = ET.Element(face.tag,face.attrib)
    eyes.extend(deepcopy(face.findall(SVG+'g')))
    erase = eye_layer(svg,outline,eyes,coat,1).crop(crop).getchannel('A').point(lambda a:255 if a else 0).filter(ImageFilter.MaxFilter(5))
    bare = head.copy()
    bare.paste(svg.find(SVG+'path').get('fill'),(0,0,*head.size),erase)
    w,h = frame_size()
    opened = full_layer(head)
    left,top,right,bottom = ImageChops.difference(full_layer(bare).convert('RGB'),opened.convert('RGB')).getbbox()
    region = (left-3,top-3,right+3,bottom+3)
    whites = deepcopy(eyes)
    for eye in whites:
        eye.find(SVG+'path').set('fill','#ccb6a7' if coat == 'white' else '#b6a99b')
        eye.remove(eye.find(SVG+'circle'))
    atlas = Image.new('RGBA',(6*w,3*h))
    for phase,level in enumerate((1,)+OPENNESS):
        if level == 0: continue  # The existing closed-lid frame covers the entire eye.
        backing = bare.copy()
        backing.alpha_composite(eye_layer(svg,outline,whites,coat,level).crop(crop))
        patch = full_layer(backing).crop(region)
        assert patch.getchannel('A').getextrema() == (255,255)
        atlas.paste(patch,(phase*w+region[0],region[1]))
        # The pupil layer contains just the two filled eyes and their catchlights.
        pupils = full_layer(eye_layer(svg, None, eyes,coat,level).crop(crop))
        atlas.paste(pupils,(phase*w,h))
        mask = Image.new('RGBA',(w,h),'white')
        mask.putalpha(pupils.getchannel('A'))
        atlas.paste(mask,(phase*w,2*h))
    atlas.save(ASSETS/(prefix+'full-gaze.png'),optimize=True)


if __name__ == '__main__':
    for coat, (drawing, master) in COAT_HEADS.items():
        generate(coat, drawing, master)

