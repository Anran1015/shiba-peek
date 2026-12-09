"""Bake curious head and both eight-frame nap transitions after render_blink.py."""
from math import floor
from PIL import Image
from render_gaze import full_layer
from render_wag import ASSETS, COAT_HEADS, asset_prefix, frame_size


def bake(coat, master):
    prefix = asset_prefix(coat)
    width, height = frame_size()
    head = full_layer(Image.open(ASSETS / master).convert('RGBA'))
    head.save(ASSETS / (prefix + 'curious-head.png'), optimize=True)
    body = Image.open(ASSETS / (prefix + 'curious-underlay.png')).convert('RGBA')
    lids = Image.open(ASSETS / (prefix + 'full-blink.png')).convert('RGBA')
    # Nap progressively closes the same five lids as the awake blink; the two
    # facing directions have opposite neck rotations before the runtime flip.
    phases = (4, 0, 3, 1, 2)
    for suffix, sign in (('full-nap', -1), ('full-nap-left', 1)):
        atlas = Image.new('RGBA', (4 * width, 2 * height))
        for i in range(8):
            t = (i + 1) / 8
            eased = t * t * (3 - 2 * t)
            step = floor(eased * 5 + .5)
            face = head.copy()
            if step:
                left = width * phases[step - 1]
                face.alpha_composite(lids.crop((left, 0, left + width, height)))
            tilted = face.rotate(sign * 8 * eased, Image.Resampling.BICUBIC, center=(76, 132))
            atlas.paste(Image.alpha_composite(body, tilted), (i % 4 * width, i // 4 * height))
        atlas.save(ASSETS / (prefix + suffix + '.png'), optimize=True)


if __name__ == '__main__':
    for coat, (_, master) in COAT_HEADS.items():
        bake(coat, master)
