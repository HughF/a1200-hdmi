"""The four signal bundles and the short hops to the resistor arrays, drawn exactly instead of autorouted.

  prewire = plan('build/placed.kicad_pcb')        for boardgen.build(prewire=...)

Everything here is on F.Cu and nothing crosses: lisa.py puts the signals in the order that makes the bundles planar.
Within a bundle the tracks keep one pitch, on the straight and on the diagonal. The diagonals therefore sit pitch x sqrt(2)
apart along an axis and all the corners of a turn fall on one straight line (the mitre, 22.5 degrees off the normal).
Coordinates are relative to the centre of Lisa, as in placement.py. Pad positions are read from the board.
"""
import math
import pcbnew
from placement import LX, LY

W = 0.15
PITCH = 0.31                               # every bundle, centre to centre
R2 = math.sqrt(2)
BLUE = ['BLANK', 'ZD', 'B0', 'B1', 'B2', 'B3', 'B4', 'B5', 'B6', 'B7', 'G0', 'G1', 'G2', 'G3']
RED = ['C28OUT', 'G4', 'G5', 'G6', 'G7', 'R0', 'R1', 'R2', 'R3', 'R4', 'R5', 'R6', 'R7']
DATA = ['D%d' % n for n in range(31, 15, -1)]
ADDR = ['CCK', 'RGA8', 'RGA7', 'RGA6', 'RGA5', 'RGA4', 'RGA3', 'RGA2', 'RGA1', 'RST_']


def plan(path):
    b = pcbnew.LoadBoard(path)
    at = {}                                                      # (net, U/RN/J) -> pad centre
    half = {}                                                    # (net, U/RN/J) -> half the pad's longer side
    for f in b.GetFootprints():
        for p in f.Pads():
            q, bb = p.GetPosition(), p.GetBoundingBox()
            half[p.GetNetname().split('/')[-1], f.GetReference().rstrip('0123456789')] = pcbnew.ToMM(
                max(bb.GetWidth(), bb.GetHeight())) / 2
            at[p.GetNetname().split('/')[-1], f.GetReference().rstrip('0123456789')] = (
                pcbnew.ToMM(q.x) - LX, pcbnew.ToMM(q.y) - LY)
    out, p = [], PITCH

    def draw(net, *pts):
        keep = [pts[0]]
        for p in pts[1:]:
            if math.dist(p, keep[-1]) > 1e-6:
                keep.append(p)
        for a, c in zip(keep, keep[1:]):
            dx, dy = abs(a[0] - c[0]), abs(a[1] - c[1])
            assert min(dx, dy) < 1e-6 or abs(dx - dy) < 1e-6, '%s: %s-%s is not on 45 degrees' % (net, a, c)
        out.append((net, 'F.Cu', W, [(x + LX, y + LY) for x, y in keep]))

    # ---- buffer pin -> array pad: straight out of the pin, one 45 degree step in the middle of the gap, straight into the pad
    for (net, kind), (x, y) in list(at.items()):
        if not net.endswith('_B') or kind != 'U':
            continue
        px, py = at[net, 'RN']
        if abs(px - x) > abs(py - y):                            # outputs to the right
            d, s = abs(py - y), math.copysign(1, px - x)
            e = (x + s * half[net, 'U'] + px - s * half[net, 'RN'] + s * d) / 2      # where the step ends
            draw(net, (x, y), (e - s * d, y), (e, py), (px, py))
        else:
            d, s = abs(px - x), math.copysign(1, py - y)
            e = (y + s * half[net, 'U'] + py - s * half[net, 'RN'] + s * d) / 2
            draw(net, (x, y), (x, e - s * d), (px, e), (px, py))

    # ---- D16-D31: U3 -> front row of J3, passing in front of it
    x0 = at['D31', 'RN'][0] + 0.5                                # D31 turns first
    c = at['D31', 'RN'][1] - x0                                  # diagonals are y = x + c
    for k, n in enumerate(DATA):
        (x, y), (jx, jy) = at[n, 'RN'], at[n, 'J']
        ck = c + k * p * R2
        lane = jy + 1.11 + (k - 1) * p if k else jy
        draw(n, (x, y), (y - ck, y), (lane - ck, lane), (jx - (lane - jy), lane), (jx, jy))

    # ---- RGA1-8, CCK, RST_: U4 -> rear row of J3; CAS_ drops straight in
    (x, y), (jx, jy) = at['CAS_', 'RN'], at['CAS_', 'J']
    draw('CAS_', (x, y), (x, jy - 1.2 - abs(jx - x)), (jx, jy - 1.2), (jx, jy))
    x0 = at['RST_', 'RN'][0] + 0.55
    c = min(at[n, 'RN'][1] + k * p * R2 for k, n in enumerate(ADDR)) - x0
    for k, n in enumerate(ADDR):
        (x, y), (jx, jy) = at[n, 'RN'], at[n, 'J']
        ck = c - k * p * R2
        lane = jy - 1.11 - k * p
        if lane - ck > jx - (jy - lane):                         # the bundle is already past this pin: one diagonal, straight in
            draw(n, (x, y), (y - jy + jx, y), (jx, jy))
            continue
        draw(n, (x, y), (y - ck, y), (lane - ck, lane), (jx - (jy - lane), lane), (jx, jy))

    # ---- clock, green high, red: U1 -> over the empty rear edge -> rear row of J2
    c = min(-15.5 + at[n, 'RN'][0] + k * p * R2 for k, n in enumerate(RED))         # diagonals up: y = -x + c
    c = min(c, -16.45 + (at['R3', 'RN'][0] + at['R4', 'RN'][0]) / 2 + 9 * p * R2)   # over the capacitor vias
    top = c - at['C28OUT', 'RN'][0] - 0.3
    d = -29.15                                                   # diagonals down: y = x + d, clear of the board's inner corner
    for k, n in enumerate(RED):
        (x, y), (jx, jy) = at[n, 'RN'], at[n, 'J']
        ck, dk, hi, lo = c - k * p * R2, d - k * p * R2, top - k * p, jy - 1.1 - k * p
        draw(n, (x, y), (x, ck - x), (ck - hi, hi), (hi - dk, hi), (lo - dk, lo), (jx - (jy - lo), lo), (jx, jy))
    tx, ty = at['C28OUT', 'TP']
    draw('C28OUT', (tx, ty), (ty - d, ty))                       # test point beside the clock track

    # ---- blue, green low, BLANK, ZD: U2 -> between the ring and U4 -> front row of J2
    e = 14.2                                                     # diagonals up: y = -x + e
    for k, n in enumerate(BLUE):
        (x, y), (jx, jy) = at[n, 'RN'], at[n, 'J']
        lo, hi = 1.7 + k * p, jy + 0.79 + k * p
        ck = (k - 13) * p * R2                                   # G3's diagonal is y = x, clear of D31
        turn = min(x + ck, lo - 0.4)                             # as far down as the bundle allows
        ek = e + k * p * R2
        draw(n, (x, y), (x, turn), (x + lo - turn, lo), (ek - lo, lo), (ek - hi, hi), (jx - (hi - jy), hi), (jx, jy))
    return out
