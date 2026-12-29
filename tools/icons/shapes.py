"""Drawing primitives for snippet's icons: a 24-unit grid, y pointing down."""
import math


def f(v):
    s = f'{v:.3f}'.rstrip('0').rstrip('.')
    return '0' if s == '-0' else s


def P(x, y):
    return f'{f(x)} {f(y)}'


def circle(cx, cy, r):
    return (f'M{f(cx-r)} {f(cy)}A{f(r)} {f(r)} 0 1 0 {f(cx+r)} {f(cy)}'
            f'A{f(r)} {f(r)} 0 1 0 {f(cx-r)} {f(cy)}Z')


def line(*pts):
    return 'M' + 'L'.join(f'{f(x)} {f(y)}' for x, y in pts)


def dot(x, y, r=1.3):
    """A solid dot: the set's mark for the point that matters."""
    return ('f', circle(x, y, r))


def pebble(x, y, w, h, k=0.9):
    """Squircle frame with continuous corners, like snippet's pebble mascots."""
    cx, cy, a, b = x + w / 2, y + h / 2, w / 2 * k, h / 2 * k
    return (f'M{P(cx, y)}C{P(cx+a, y)} {P(x+w, cy-b)} {P(x+w, cy)}'
            f'C{P(x+w, cy+b)} {P(cx+a, y+h)} {P(cx, y+h)}'
            f'C{P(cx-a, y+h)} {P(x, cy+b)} {P(x, cy)}'
            f'C{P(x, cy-b)} {P(cx-a, y)} {P(cx, y)}Z')


def arc(cx, cy, r, a0, a1, sweep=1):
    """Arc from angle a0 to a1 in degrees."""
    x0, y0 = cx + r * math.cos(math.radians(a0)), cy + r * math.sin(math.radians(a0))
    x1, y1 = cx + r * math.cos(math.radians(a1)), cy + r * math.sin(math.radians(a1))
    span = (a1 - a0) % 360 if sweep else (a0 - a1) % 360
    return f'M{P(x0, y0)}A{f(r)} {f(r)} 0 {1 if span > 180 else 0} {sweep} {P(x1, y1)}'
