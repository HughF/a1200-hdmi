"""Stubs and vias that join every GND and +3V3 pad to its plane, worked out from the placed board.

  prewire, previas = plan('build/placed.kicad_pcb')      for boardgen.build(prewire=..., previas=...)

Drawn before the signals are routed. The router's own plane step came last and could not reach the ground pins between
the resistor arrays; here each buffer power pin goes straight inwards and gets its own via under the chip body, where
nothing else needs to be. No via is on a pad. Header pins are through-hole and meet the planes directly.
"""
import math
import pcbnew
from placement import LY

PLANES = ('GND', '+3V3')
VIA = (0.5, 0.3)
DEEP = (2.35, 1.65)          # distance of the via from the buffer's centre line; neighbours alternate
W_PIN, W_PAD = 0.2, 0.4
RING = 12.75                 # U3 overhangs the socket's front pads (underside): vias stay this side of them, from Lisa's centre


def plan(path):
    b = pcbnew.LoadBoard(path)
    mm = pcbnew.ToMM
    wires, vias = [], []

    def pads(ref):
        f = b.FindFootprintByReference(ref)
        c = f.GetPosition()
        return (mm(c.x), mm(c.y)), [(p.GetNumber(), p.GetNetname(), mm(p.GetPosition().x), mm(p.GetPosition().y),
                                     mm(p.GetBoundingBox().GetWidth()), mm(p.GetBoundingBox().GetHeight())) for p in f.Pads()]

    def go(net, layer, width, pts, via=True):
        wires.append((net, layer, width, [(round(x, 4), round(y, 4)) for x, y in pts]))
        if via:
            vias.append((net, wires[-1][3][-1]) + VIA)

    vcc = []                                                     # (x, y) of every buffer VCC pin, for the capacitors
    for u in ('U1', 'U2', 'U3', 'U4'):
        (cx, cy), pp = pads(u)
        flat = abs(pp[0][3] - cy) > 3 and abs(pp[0][3] - pp[1][3]) < 0.01       # pin rows run left to right
        last = {}
        for num, net, x, y, _, _ in sorted(pp, key=lambda p: (p[2], p[3])):
            if net not in PLANES:
                continue
            side = (y > cy) if flat else (x > cx)
            along = x if flat else y
            prev = last.get(side)
            d = 1 - prev[1] if prev and along - prev[0] < 0.9 else 0
            last[side] = (along, d)
            s = DEEP[d] if side else -DEEP[d]
            over = y - (LY + RING)
            if u == 'U3' and over > 0:                           # inwards, then 45 degrees towards the rear
                if over > 1.5:
                    s = math.copysign(2.8, s)                    # the outermost pair would meet in the middle otherwise
                go(net, 'F.Cu', W_PIN, [(x, y), (cx + s, y), (cx + s - math.copysign(over, s), y - over)])
            else:
                go(net, 'F.Cu', W_PIN, [(x, y), (x, cy + s) if flat else (cx + s, y)])
            if net == '+3V3':
                vcc.append((x, y))
    for f in b.GetFootprints():
        ref = f.GetReference()
        if ref[0] == 'U' and ref != 'U5' or ref in ('J1', 'J2', 'J3', 'J4') or ref.startswith('RN'):
            continue
        (cx, cy), pp = pads(ref)
        for num, net, x, y, w, h in pp:
            if net not in PLANES:
                continue
            if ref.startswith('TP'):
                go(net, 'F.Cu', W_PAD, [(x, y), (x, y + 1.6)])
                continue
            horiz = abs(x - cx) > abs(y - cy)                    # leave the part along its own axis, outwards
            ux, uy = (math.copysign(1, x - cx), 0) if horiz else (0, math.copysign(1, y - cy))
            half = (w if horiz else h) / 2
            small = min(w, h) < 0.7
            near = min(vcc, key=lambda q: math.dist(q, (x, y)))
            if ref[0] == 'C' and net == '+3V3' and math.dist(near, (x, y)) < 2:
                (px, py) = near                                  # the capacitor's supply pad joins its VCC pin
                if horiz:
                    j = abs(y - py)
                    pts = [(px, py), (x - 0.35 * (1 if x > px else -1) - j * (1 if x > px else -1), py),
                           (x - 0.35 * (1 if x > px else -1), y), (x, y)]
                else:
                    j = abs(x - px)
                    pts = [(px, py), (px, y - (0.35 + j) * (1 if y > py else -1)), (x, y - 0.35 * (1 if y > py else -1)), (x, y)]
                go(net, 'F.Cu', W_PIN, pts if j > 0.01 else [(px, py), (x, y)], via=False)
                continue
            r = half + VIA[0] / 2 + 0.25
            go(net, 'F.Cu', W_PIN if small else W_PAD, [(x, y), (x + ux * r, y + uy * r)])
    (cx, cy), pp = pads('J1')                                     # Lisa's ground pins: out from the socket
    for num, net, x, y, w, h in pp:
        if net in PLANES:
            ux, uy = (0, math.copysign(1, y - cy)) if h > w else (math.copysign(1, x - cx), 0)
            r = max(w, h) / 2 + 0.6
            go(net, 'B.Cu', W_PAD, [(x, y), (x + ux * r, y + uy * r)])
    return wires, vias
