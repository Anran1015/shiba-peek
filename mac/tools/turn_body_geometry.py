"""Project a fixed torso and its four legs into the fetch game's body-only turn tiles.

The native side drawing supplies the spine, belly, standing feet and coat markings.
Shapely 2 joins the projected contours before inking. Only the baked images ship.
"""

import math
import re
import xml.etree.ElementTree as ET

import numpy as np
import shapely
from shapely.geometry import LineString, Point, Polygon
from shapely.ops import nearest_points
from turn_body_legs import TurnLegs, crossings

OPEN = '<svg xmlns="http://www.w3.org/2000/svg" width="696" height="536" viewBox="-87 -128 174 134">'
ET.register_namespace('', 'http://www.w3.org/2000/svg')


def curves(data):
    """Read the absolute M/L/Q/C/Z commands in the game's painted profile art."""
    tokens = re.findall(r'[MLCQZ]|[-+]?(?:\d*\.\d+|\d+)', data)
    paths, current = [], []
    i = 0
    while i < len(tokens):
        command = tokens[i]
        i += 1
        if command == 'Z':
            current.append(current[0])
            continue
        count = {'M': 1, 'L': 1, 'Q': 2, 'C': 3}[command]
        points = np.array(tokens[i : i + 2 * count], dtype=float).reshape(count, 2)
        i += 2 * count
        if command == 'M':
            if current:
                paths.append(current)
            current = [points[0]]
        else:
            controls = np.vstack((current[-1], points))
            length = np.linalg.norm(np.diff(controls, axis=0), axis=1).sum()
            t = np.linspace(0, 1, max(3, math.ceil(length / 0.32)))[1:, None, None]
            curve = controls[None, :, :]
            while curve.shape[1] > 1:
                curve = curve[:, :-1] * (1 - t) + curve[:, 1:] * t
            current.extend(curve[:, 0])
    return [np.asarray(p) - [120, 180] for p in paths + [current]]


def path_data(points, closed=True):
    return 'M' + ' '.join(f'{x:.2f},{y:.2f}' for x, y in points) + ('Z' if closed else '')


def geometry_path(geometry):
    parts = shapely.get_parts(geometry.simplify(0.065, preserve_topology=True))
    return ''.join(
        path_data(ring.coords)
        for poly in parts
        if isinstance(poly, Polygon)
        for ring in [poly.exterior, *poly.interiors]
    )


def polygon(points):
    return Polygon(points).buffer(0)


def fair_joints(surface, depth):
    """Round skin across the shoulder and stifle without moving spine or paws."""
    if depth < 0.06:
        return surface
    length = surface.exterior.length
    count = math.ceil(length / 0.38)
    ring = np.asarray(surface.exterior.coords)
    distance = np.r_[0, np.cumsum(np.linalg.norm(np.diff(ring, axis=0), axis=1))]
    along = np.arange(count) * length / count
    points = np.column_stack([np.interp(along, distance, axis) for axis in ring.T])
    reach = max(1, math.ceil(3 * 5.5 * depth * count / length))
    offsets = np.arange(-reach, reach + 1)
    kernel = np.exp(-0.5 * (offsets * length / (count * 5.5 * depth)) ** 2)
    rolled = np.pad(points, ((reach, reach), (0, 0)), mode='wrap')
    rounded = np.column_stack(
        [np.convolve(axis, kernel / kernel.sum(), mode='valid') for axis in rolled.T]
    )
    y = points[:, 1]
    amount = np.clip((y + 70) / 14, 0, 1) * np.clip((-21 - y) / 10, 0, 1)
    return Polygon(
        points + (rounded - points) * amount[:, None], [r.coords for r in surface.interiors]
    ).buffer(0)


def bridge(points):
    a, b, c, d = np.asarray(points, dtype=float)
    t = np.linspace(0, 1, 44)[:, None]
    return (1 - t) ** 3 * a + 3 * (1 - t) ** 2 * t * b + 3 * (1 - t) * t * t * c + t**3 * d


class Trunk:
    def __init__(self, profile):
        def at(point):
            return np.argmin(np.sum((profile - point) ** 2, axis=1))

        # Complete just the underside hidden behind the near shoulder and thigh.
        # The spine, rump, chest and visible abdominal arch remain the source curves.
        a, b, c, d = [at(p) for p in [(-29.8, -34.7), (14, -42.28), (30, -51.5), (76, -51)]]
        edge = np.vstack(
            (
                profile[:a],
                bridge([profile[a], (-14, -33), (3, -38), profile[b]]),
                profile[b + 1 : c],
                bridge([profile[c], (43, -60), (63, -34), profile[d]]),
                profile[d + 1 :],
            )
        )
        x = np.linspace(edge[:, 0].min() + 0.0001, edge[:, 0].max() - 0.0001, 181)
        cuts = [crossings(edge, k, 0) for k in x]
        top = np.array([v.min() for v in cuts])
        bottom = np.array([v.max() for v in cuts])
        radius = (bottom - top) / 2
        # Each station along the dog has a fixed elliptical rib section. Turning
        # only changes its horizontal projection. Its dorsal and ventral heights stay put.
        phi = np.linspace(0, 2 * math.pi, 65)
        self.x = x[:, None]
        self.z = (0.82 * radius)[:, None] * np.cos(phi)
        self.y = ((top + bottom) / 2)[:, None] + radius[:, None] * np.sin(phi)

    def outline(self, side, depth):
        rings = np.stack((self.x * side + self.z * depth, self.y), axis=-1)
        # The convex hull of adjacent cross sections covers the surface between ribs.
        pairs = np.concatenate((rings[:-1], rings[1:]), axis=1)
        slices = shapely.convex_hull(shapely.multipoints(pairs))
        surface = shapely.union_all(slices)
        # Skin rounds the shallow notch where the haunch crosses the shoulder.
        rounding = 18 * depth**2
        return surface.buffer(rounding).buffer(-rounding).simplify(0.035)


def matched_bib(profile):
    if np.ptp(profile[:, 1]) < 22:
        side = [
            (-51, -76),
            (-42, -67),
            (-30, -64),
            (-21, -65),
            (-13, -70),
            (-21, -62),
            (-31, -59),
            (-43, -61),
            (-51, -67),
        ]
        front = [
            (-21, -72),
            (-12, -68),
            (0, -66),
            (12, -68),
            (21, -72),
            (13, -64),
            (0, -61),
            (-13, -64),
            (-21, -68),
        ]
    else:
        side = [
            (-51, -80),
            (-42, -77),
            (-32, -77),
            (-22, -78),
            (-13, -82),
            (-14, -71),
            (-19, -60),
            (-28, -52),
            (-31, -49),
            (-32, -54),
            (-37, -49),
            (-39, -55),
            (-45, -60),
            (-50, -68),
        ]
        front = [
            (-22, -82),
            (-12, -79),
            (0, -78),
            (12, -79),
            (22, -82),
            (20, -73),
            (13, -65),
            (7, -60),
            (4, -61),
            (0, -56),
            (-4, -61),
            (-7, -60),
            (-13, -65),
            (-20, -73),
        ]
    points = profile[:-1]
    indices = [np.argmin(np.sum((points - p) ** 2, axis=1)) for p in side]
    front = np.array(front)
    front_points = np.empty_like(points)
    for i, start in enumerate(indices):
        count = (indices[(i + 1) % len(indices)] - start) % len(points)
        span = np.arange(start, start + count + 1) % len(points)
        distance = np.r_[0, np.cumsum(np.linalg.norm(np.diff(points[span], axis=0), axis=1))]
        t = (distance / distance[-1])[:, None]
        a, b = front[i], front[(i + 1) % len(indices)]
        prev, nxt = front[i - 1], front[(i + 2) % len(indices)]
        mid = np.linalg.norm(b - a)
        tangent_a = (b - prev) * mid / (mid + np.linalg.norm(a - prev))
        tangent_b = (nxt - a) * mid / (mid + np.linalg.norm(nxt - b))
        front_points[span] = (
            (2 * t**3 - 3 * t**2 + 1) * a
            + (t**3 - 2 * t**2 + t) * tangent_a
            + (-2 * t**3 + 3 * t**2) * b
            + (t**3 - t**2) * tangent_b
        )
    return points, front_points


def paw_markings(clip, offset):
    return {'sock': curves(clip[offset].get('d'))[0], 'toes': curves(clip[offset + 1].get('d'))}


class PivotBody:
    def __init__(self, art):
        root = ET.fromstring('<g>' + art['body'] + '</g>')
        root.remove(next(n for n in root if 'data-tail' in n.attrib))
        self.native = ET.tostring(root, encoding='unicode')
        self.colors = {k: art[k] for k in ('fur', 'edge', 'far', 'paw')}
        clips = {
            n.get('clip-path'): list(n)
            for n in root
            if n.get('clip-path') and 'data-throat' not in n.attrib
        }
        far_front = clips['url(#far-front)']
        far_hind = clips['url(#far-hind)']
        near = clips['url(#near)']
        self.colors.update(farPaw=far_front[0].get('fill'), toe=near[1].get('stroke'))
        markings = {
            'nearFront': paw_markings(near, 0),
            'nearHind': paw_markings(near, 2),
            'farFront': paw_markings(far_front, 0),
            'farHind': paw_markings(far_hind, 0),
        }

        def leg(name):
            return curves(
                next(n for n in root if n.get('data-leg') == name and n.get('fill') != 'none').get('d')
            )[0]

        core = leg('near')
        self.legs = TurnLegs(core, leg('farFront'), leg('farHind'), markings, self.colors)
        self.trunk = Trunk(core)
        fold = next(n for n in root if n.get('data-leg') == 'near' and n.get('stroke-width') == '1.25')
        self.folds = curves(fold.get('d'))
        self.fold_color = fold.get('stroke')
        throat = next(n for n in root if 'data-throat' in n.attrib)
        bib = throat[0]
        self.bib = curves(bib.get('d'))[0]
        self.bib_color = bib.get('fill')
        self.side_bib, self.front_bib = matched_bib(self.bib)

    def bib_path(self, side):
        weight = (1 - abs(side)) ** 2
        # Keep the original bib's tufts at the sides and match their positions on
        # the frontal bib. Its far half is a mirror of its near half.
        center = (self.bib[:, 0].min() + self.bib[:, 0].max()) / 2
        blend = self.side_bib * (1 - weight) + self.front_bib * weight
        blend[:, 0] = center * side + math.copysign(1, side) * (blend[:, 0] - center * (1 - weight))
        return path_data(blend)

    def scene(self, layers, trunk, side, depth, prefix, merged):
        edge = self.colors['edge']
        parts = []

        def paw(j, layer):
            domain = geometry_path(layer['geometry'])
            key = f'{prefix}paw{j}'
            parts.append(
                f'<clipPath id="{key}"><path d="{domain}"/></clipPath><g clip-path="url(#{key})">'
            )
            parts.append(f'<path d="{path_data(layer["sock"])}" fill="{layer["sock_color"]}"/>')
            for toe in layer['toes']:
                parts.append(
                    f'<path d="{path_data(toe, False)}" stroke="{self.colors["toe"]}" stroke-width="1" fill="none"/>'
                )
            parts.append('</g>')

        for j, layer in enumerate(layers):
            if j in merged:
                continue
            d = geometry_path(layer['geometry'])
            parts.append(f'<path d="{d}" fill="{layer["paint"]}"/>')
            paw(j, layer)
            parts.append(f'<path d="{d}" fill="none" stroke="{edge}" stroke-width="{layer["ink"]:.2f}"/>')
        body = shapely.union_all([trunk, *(layers[j]['geometry'] for j in sorted(merged))])
        blend_radius = 2 * depth**2
        body = fair_joints(body.buffer(blend_radius).buffer(-blend_radius), depth)
        outline = geometry_path(body)
        key = prefix + 'body'
        parts.append(
            f'<clipPath id="{key}"><path d="{outline}"/></clipPath><path d="{outline}" fill="{self.colors["fur"]}"/>'
        )
        for j in sorted(merged):
            paw(j, layers[j])
        parts.append(f'<path d="{self.bib_path(side)}" clip-path="url(#{key})" fill="{self.bib_color}"/>')
        # Ink the lower foreleg only where it actually covers a hind paw. The
        # upper joint stays inside the continuous torso silhouette.
        for j in sorted(merged):
            leg = layers[j]
            if leg['kind'] != 'front':
                continue
            behind = [layers[k]['geometry'] for k in merged if layers[k]['kind'] == 'hind' and k < j]
            if not behind:
                continue
            overlap = (
                leg['geometry']
                .boundary.intersection(shapely.union_all(behind))
                .difference(trunk.buffer(1))
            )
            for line in shapely.get_parts(overlap):
                if isinstance(line, LineString) and line.length > 1:
                    parts.append(
                        f'<path d="{path_data(line.coords, False)}" stroke="{edge}" stroke-width="2" fill="none"/>'
                    )
        # Each crease grows from the actual exposed leg-to-belly boundary. As the
        # far side of the hip is covered, its surface detail disappears with it.
        visibility = max(0, 1 - (depth / 0.46) ** 2) ** 2
        if visibility > 0.002:
            for fold, stance in zip(self.folds, (12.5, 16)):
                start = fold[0]
                z = math.copysign(stance, side)
                root = Point(start[0] * side + z * depth, start[1])
                socket = np.asarray(nearest_points(root, body.boundary)[1].coords)[0]
                local = (fold - start) * [side, 1]
                parts.append(
                    f'<path d="{path_data(socket + local, False)}" clip-path="url(#{key})" fill="none" stroke="{self.fold_color}" stroke-width="1.25" opacity="{visibility:.3f}"/>'
                )
        parts.append(f'<path d="{outline}" fill="none" stroke="{edge}" stroke-width="2.35"/>')
        return ''.join(parts)

    def svg(self, frame):
        angle = math.pi * frame / 80
        side, depth = -math.cos(angle), math.sin(angle)
        if frame in (0, 80):
            return (
                OPEN + f'<g transform="scale({side:.0f} 1) translate(-120 -180)">{self.native}</g></svg>'
            )
        trunk = self.trunk.outline(side, depth)
        layers = self.legs.layers(side, depth, np.asarray(trunk.exterior.coords))
        for leg in layers:
            leg['geometry'] = polygon(leg['path'])
        near = {j for j, leg in enumerate(layers) if leg['merge_weight'] >= 1}
        crossing = [j for j, leg in enumerate(layers) if 0 < leg['merge_weight'] < 1]
        scene = self.scene(layers, trunk, side, depth, 'back', near)
        for j in crossing:
            near.add(j)
            mix = layers[j]['merge_weight']
            scene += (
                f'<g opacity="{mix:.4f}">'
                + self.scene(layers, trunk, side, depth, 'front' + str(j), near)
                + '</g>'
            )
        return OPEN + '<g stroke-linecap="round" stroke-linejoin="round">' + scene + '</g></svg>'
