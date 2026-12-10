"""Project the four painted profile legs through a front-facing turn."""

import math

import numpy as np


def mix(a, b, weight):
    return a + (b - a) * weight


def smooth(value):
    value = np.clip(value, 0, 1)
    return value * value * (3 - 2 * value)


def shade(far, near, weight):
    a = np.array(tuple(bytes.fromhex(far.lstrip('#'))))
    b = np.array(tuple(bytes.fromhex(near.lstrip('#'))))
    return '#' + bytes(np.rint(mix(a, b, weight)).astype(np.uint8)).hex()


def near_leg(core, first, last, root):
    """Split the two leg contours at their original meeting point under the belly."""
    i = np.argmin(np.sum((core - first) ** 2, axis=1))
    j = np.argmin(np.sum((core - last) ** 2, axis=1))
    indices = np.arange(i, j + 1 if j >= i else j + 1 + len(core)) % len(core)
    return np.vstack((core[indices], root))


def crossings(path, level, axis):
    start = path
    end = np.roll(path, -1, axis=0)
    active = (start[:, axis] <= level) != (end[:, axis] <= level)
    a, b = start[active], end[active]
    other = 1 - axis
    return a[:, other] + (b[:, other] - a[:, other]) * (level - a[:, axis]) / (b[:, axis] - a[:, axis])


def sample_line(path, count):
    length = np.r_[0, np.cumsum(np.linalg.norm(np.diff(path, axis=0), axis=1))]
    positions = np.linspace(0, length[-1], count)
    return np.column_stack([np.interp(positions, length, path[:, i]) for i in range(2)])


def paw_height(y, sole, lift):
    return y + lift * smooth((y - sole + 42) / 33)


class ProfileLeg:
    def __init__(self, path, paint):
        # A horizontal ellipse per height retains a paw's width when seen head-on.
        top, sole = np.min(path[:, 1]), np.max(path[:, 1])
        rows = np.linspace(top + 0.001, sole - 0.001, 149)
        section = [crossings(path, row, 1) for row in rows]
        left = np.array([hits.min() for hits in section])
        right = np.array([hits.max() for hits in section])
        self.y = rows
        self.center = (left + right) / 2
        self.radius = (right - left) / 2
        self.sole = sole

        sock = np.asarray(paint['sock'])
        sock_level = sock[:, 1].min()
        center = np.interp(sock_level, rows, self.center)
        radius = np.interp(sock_level, rows, self.radius)
        self.sock_q = np.linspace(-1.45, 1.45, 35)
        xs = np.clip(center + radius * self.sock_q, sock[:, 0].min() + 0.01, sock[:, 0].max() - 0.01)
        self.sock = np.array([crossings(sock, x, 0).min() for x in xs])
        self.toes = [sample_line(np.asarray(line), 9) for line in paint['toes']]


class TurnLegs:
    def __init__(self, core, far_front, far_hind, markings, colors):
        core = np.asarray(core)
        front = near_leg(core, (-49, -54), (14, -42.3), [(9, -62), (-15, -81), (-39, -74)])
        hind = near_leg(core, (30, -51.5), (76, -51), [(65, -76), (45, -78), (30, -65)])
        self.pairs = {
            'Front': (
                ProfileLeg(front, markings['nearFront']),
                ProfileLeg(np.asarray(far_front), markings['farFront']),
            ),
            'Hind': (
                ProfileLeg(hind, markings['nearHind']),
                ProfileLeg(np.asarray(far_hind), markings['farHind']),
            ),
        }
        self.colors = colors

    def layers(self, side, depth, trunk=None):
        layers = []
        angle = math.degrees(math.acos(np.clip(abs(side), 0, 1)))
        if trunk is not None:
            rows = np.arange(math.ceil(trunk[:, 1].min()) + 0.01, trunk[:, 1].max(), 0.6)
            sections = [crossings(trunk, y, 1) for y in rows]
            chest_left = np.array([s.min() for s in sections])
            chest_right = np.array([s.max() for s in sections])
        for kind, (near, far) in self.pairs.items():
            for handedness in (-1, 1):
                front = kind == 'Front'
                # The near and far profiles capture opposite steps of the same stance.
                # Hand them over continuously as the other flank comes towards the viewer.
                weight = (1 + side * handedness) / 2
                ys = mix(far.y, near.y, weight)
                center = mix(far.center, near.center, weight)
                radius = mix(far.radius, near.radius, weight)
                sole = mix(far.sole, near.sole, weight)
                z = handedness * (16 if front else 12.5)
                xs = side * center + depth * z
                lateral = np.minimum(12, radius * 0.77)
                if front:
                    # The broad sagittal shoulder tapers into the shin in side view;
                    # its narrower transverse section does not repeat that elbow bump.
                    height = sole - ys
                    arm = 6.8 + 5.2 * smooth((height - 15) / 44)
                    lateral = mix(lateral, arm, smooth((height - 10) / 13))
                width = np.hypot(side * radius, depth * lateral)
                # The shoulder is anchored inside the ribcage; only the lower
                # part of a far foreleg can emerge past the chest silhouette.
                if front:
                    upper = smooth((-ys - 24) / 26)
                    tuck = depth * (1 - weight) * upper
                    xs += (side * 8 - z * 0.60) * tuck
                    width *= 1 - 0.18 * tuck
                    if trunk is not None:
                        anchor = smooth(angle / 10) * smooth((-ys - 43) / 10)
                        left = np.interp(ys, rows, chest_left) + 2.5
                        right = np.maximum(left, np.interp(ys, rows, chest_right) - 2.5)
                        inner = mix(xs - width, np.clip(xs - width, left, right), anchor)
                        outer = mix(xs + width, np.clip(xs + width, left, right), anchor)
                        xs, width = (inner + outer) / 2, (outer - inner) / 2
                # A shallow shuffle only affects the lower shin and toes; shoulders
                # stay inside the trunk. The rear pair sit further back on the ground.
                gait = math.acos(np.clip(-side, -1, 1)) * 2
                beat = 0.38 if (front == (handedness > 0)) else math.pi + 0.38
                lift = -1.7 * (2 * side * depth) ** 2 * max(0, math.sin(gait + beat))
                level = lift + depth**2 * (0.9 if front else -1.8)

                draw_y = paw_height(ys, sole, level)
                outline = np.vstack(
                    (np.column_stack((xs - width, draw_y)), np.column_stack((xs + width, draw_y))[::-1])
                )
                q = near.sock_q
                # Sample the original cuff on the visible side, then roll its curve
                # around the paw. The actual outline clips the excess on both ends.
                sample_q = q * side
                sock_y = mix(np.interp(sample_q, q, far.sock), np.interp(sample_q, q, near.sock), weight)
                sock_y = (
                    sole
                    + (sock_y - sole) * (1 - 0.19 * depth**2)
                    + 0.75 * depth**2 * (1 - np.minimum(1, q * q))
                )
                sock_x = np.interp(sock_y, ys, xs) + q * np.interp(sock_y, ys, width)
                sock = np.vstack(
                    (
                        np.column_stack((sock_x, paw_height(sock_y, sole, level))),
                        [xs.max() + width.max() + 5, paw_height(sole, sole, level) + 4],
                        [xs.min() - width.max() - 5, paw_height(sole, sole, level) + 4],
                    )
                )
                toes = []
                for j, (far_toe, near_toe) in enumerate(zip(far.toes, near.toes)):
                    original = mix(far_toe, near_toe, weight)
                    toe_x = side * original[:, 0] + depth * (z + (j - 0.5) * 4.6)
                    toes.append(np.column_stack((toe_x, paw_height(original[:, 1], sole, level))))
                # At the front, the forelegs are in front of the haunches. At each
                # profile, the limbs on the camera side regain the original body ink.
                distance = side * z - depth * (-23 if front else 47)
                camera_side = side * handedness > 0 if side else handedness > 0
                if front:
                    merge = float(smooth((distance + 5) / 10))
                    light = float(smooth((distance + 12) / 13))
                elif camera_side:
                    # The outside thigh belongs to the flank until the foreleg
                    # actually occludes it late in the turn.
                    merge = 1 - float(smooth((angle - 60) / 15))
                    light = 1 - float(smooth((angle - 64) / 19))
                else:
                    merge = light = 0.0
                layers.append(
                    {
                        'path': outline,
                        'paint': shade(self.colors['far'], self.colors['fur'], light),
                        'sock': sock,
                        'toes': toes,
                        'sock_color': shade(self.colors['farPaw'], self.colors['paw'], light),
                        'ink': mix(1.95 if front else 1.9, 2.35, light),
                        'merge_weight': merge,
                        'distance': distance,
                        'kind': kind.lower(),
                    }
                )
        return sorted(layers, key=lambda layer: layer['distance'])
