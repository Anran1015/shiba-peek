"""Render the sleep overlays used by both desktop apps. Requires Pillow."""
import math
from pathlib import Path
from PIL import Image, ImageDraw

TILE = 80
SCALE = 4
COLUMNS = 12
TRACK = 96          # 20 introductory frames and a 76-frame loop at 20 fps
EMISSIONS = (0, 18, 36)
LIFE = 52


def smooth(value):
    t = max(0, min(1, value))
    return t * t * (3 - 2 * t)


def letter(age, slot, reduced, mirrored):
    progress = age / LIFE
    opacity = smooth((age + 1) / 8) * smooth((LIFE - age) / 22)
    position = (0.18, 0.50, 0.82)[slot] if reduced else progress
    # Coordinates are local to the 80 px tile at (136, 3) on the 330 x 189 artwork.
    x = 12 + 48 * position + 2.2 * math.sin(position * math.pi * 1.5)
    y = 65 - 49 * position
    size = 8.0 + 7.5 * position
    tilt = math.radians(-8 + 10 * position)
    points = []
    for u, v in [(-0.49, -0.5), (0.49, -0.5), (-0.49, 0.5), (0.49, 0.5)]:
        dx = size * (u * math.cos(tilt) - v * math.sin(tilt))
        dy = size * (u * math.sin(tilt) + v * math.cos(tilt))
        points.append((round(SCALE * (x + (-dx if mirrored else dx))), round(SCALE * (y + dy))))
    image = Image.new('RGBA', (TILE * SCALE, TILE * SCALE))
    draw = ImageDraw.Draw(image)
    for color, thickness in [('#fff8ea', 4.1 + 1.0 * position), ('#614734', 2.0 + 0.7 * position)]:
        width = round(thickness * SCALE)
        draw.line(points, fill=color, width=width, joint='curve')
        for px, py in points:
            r = width / 2
            draw.ellipse((px-r, py-r, px+r, py+r), fill=color)
    image.putalpha(image.getchannel('A').point(lambda alpha: round(alpha * opacity)))
    return image


def render(mirrored):
    atlas = Image.new('RGBA', (COLUMNS * TILE, TRACK * 2 // COLUMNS * TILE))
    for frame in range(TRACK * 2):
        tick = frame % TRACK
        tile = Image.new('RGBA', (TILE * SCALE, TILE * SCALE))
        for slot, start in enumerate(EMISSIONS):
            if tick < start:
                continue
            age = (tick - start) % 76
            if age < LIFE:
                tile.alpha_composite(letter(age, slot, frame >= TRACK, mirrored))
        cell = tile.resize((TILE, TILE), Image.Resampling.LANCZOS)
        atlas.paste(cell, (frame % COLUMNS * TILE, frame // COLUMNS * TILE))
    return atlas


if __name__ == '__main__':
    heads = Path(__file__).resolve().parents[1] / 'Sources/ShibaPeek/Heads'
    for mirrored in (False, True):
        name = 'sleep-marks-left.png' if mirrored else 'sleep-marks.png'
        render(mirrored).save(heads / name, optimize=True)
