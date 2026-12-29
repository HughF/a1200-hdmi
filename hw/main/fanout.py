"""Everything drawn by script before the router runs: FPGA escape vias, a via for every GND and +3V3 pad, and the places of the
decoupling capacitors on the underside.

  caps = place_caps('build/placed.kicad_pcb')            ref -> (x, y, rot, 'B') for placement
  wires, vias = plan('build/placed.kicad_pcb')           for boardgen.build(prewire=, previas=)

FPGA: the outer two rows of balls leave on the top layer; every other connected ball gets a dog-bone via on the diagonal,
pointing away from the middle. Power balls get theirs in every row. No via is on a pad, except in the exposed pad of U8.
"""
import math
import numpy as np
import pcbnew
from placement import LX, LY, FPGA, CORE_AREA
import buses
from buses import ON_TOP

PLANES = ('GND', '+3V3')
CORE = ('VCC_CORE', 'VCCPLL')
PIN_VIA = ('C311', 'C312', 'C314', 'C304')                     # capacitors under the transmitter's connector-side supply pins
VIA, DRILL = 0.5, 0.3
CLR = 0.15
SAME = 0.6                                                       # between vias of one net: 0.3 mm of board between the holes
FINE = ('U1', 'U2', 'U3', 'U4')
W_FINE, W_PAD = 0.2, 0.4
CORNERS = ('A1', 'A16', 'T1', 'T16')
# configuration balls that the bundles pass: down through a via, here
CONFIG = {'A6': (0.5, 0.5), 'A7': (0.5, 0.5), 'B16': (0.8, 0), 'C15': (0.5, -0.5), 'M16': (0.8, 0),
          'B8': (-0.5, 0.5), 'B10': (0.5, 0.5), 'R10': (-0.5, 0.5)}
ROWS = 'ABCDEFGHJKLMNPRT'
mm = pcbnew.ToMM


class Near:
    """things by 2 mm squares, so that a clearance test looks only at its surroundings"""
    def __init__(self):
        self.cell = {}

    @staticmethod
    def squares(x0, y0, x1, y1):
        return [(i, j) for i in range(int(x0 // 2), int(x1 // 2) + 1) for j in range(int(y0 // 2), int(y1 // 2) + 1)]

    def put(self, item, *box):
        for q in self.squares(*box):
            self.cell.setdefault(q, []).append(item)

    def drop(self, item, *box):
        for q in self.squares(*box):
            self.cell[q].remove(item)

    def get(self, *box):
        seen = {}
        for q in self.squares(*box):
            for item in self.cell.get(q, ()):
                seen[id(item)] = item
        return seen.values()


class Board:
    """pads, vias and tracks with a clearance test (pads as rectangles turned by multiples of 90 degrees)"""
    def __init__(self, path):
        self.b = pcbnew.LoadBoard(path)
        self.pads = []                                           # ref, num, net, x, y, half w, half h, front, back
        for f in self.b.GetFootprints():
            for p in f.Pads():
                bb, q = p.GetBoundingBox(), p.GetPosition()
                self.pads.append((f.GetReference(), p.GetNumber(), p.GetNetname(), mm(q.x), mm(q.y), mm(bb.GetWidth()) / 2,
                                  mm(bb.GetHeight()) / 2, p.IsOnLayer(pcbnew.F_Cu), p.IsOnLayer(pcbnew.B_Cu)))
        self.pads = [p for p in self.pads if p[3] < LX + 81]     # parts not placed yet are parked to the right
        self.wires, self.vias = [], []
        self.near = Near(), Near(), Near()                       # pads, vias, pieces of track
        for p in self.pads:
            self.near[0].put(p, *self.box(p))
        ol = [(LX - 19, LY - 27), (LX + 25, LY - 27), (LX + 25, LY - 10), (LX + 80, LY - 10), (LX + 80, LY + 26), (LX - 19, LY + 26)]
        self.edges = list(zip(ol, ol[1:] + ol[:1]))

    @staticmethod
    def box(p):
        return p[3] - p[5], p[4] - p[6], p[3] + p[5], p[4] + p[6]

    def pieces(self, wire):
        n, l, w, pts = wire
        return [((n, l, w, a, b), (min(a[0], b[0]), min(a[1], b[1]), max(a[0], b[0]), max(a[1], b[1]))) for a, b in zip(pts, pts[1:])]

    def add_pad(self, p):
        self.pads.append(p)
        self.near[0].put(p, *self.box(p))

    def add_via(self, net, v):
        self.vias.append((net, v))
        self.near[1].put(self.vias[-1], *v, *v)

    def undo(self, pads, wires, vias):
        """back to these list lengths"""
        while len(self.pads) > pads:
            p = self.pads.pop()
            self.near[0].drop(p, *self.box(p))
        while len(self.wires) > wires:
            for piece, box in self.pieces(self.wires.pop()):
                self.near[2].drop(piece, *box)
        while len(self.vias) > vias:
            v = self.vias.pop()
            self.near[1].drop(v, *v[1], *v[1])

    @staticmethod
    def seg_pt(p, a, b):
        dx, dy = b[0] - a[0], b[1] - a[1]
        L2 = dx * dx + dy * dy
        u = 0 if L2 == 0 else max(0, min(1, ((p[0] - a[0]) * dx + (p[1] - a[1]) * dy) / L2))
        return math.hypot(p[0] - a[0] - u * dx, p[1] - a[1] - u * dy)

    @classmethod
    def seg_seg(cls, a, b, c, d):
        def s(p, q, r):
            return (q[0] - p[0]) * (r[1] - p[1]) - (q[1] - p[1]) * (r[0] - p[0])
        if s(a, b, c) * s(a, b, d) < 0 and s(c, d, a) * s(c, d, b) < 0:
            return 0
        return min(cls.seg_pt(a, c, d), cls.seg_pt(b, c, d), cls.seg_pt(c, a, b), cls.seg_pt(d, a, b))

    @classmethod
    def rect_seg(cls, p, a, b):
        _, _, _, x, y, w, h = p[:7]
        if abs(a[0] - x) <= w and abs(a[1] - y) <= h or abs(b[0] - x) <= w and abs(b[1] - y) <= h:
            return 0
        c = [(x - w, y - h), (x + w, y - h), (x + w, y + h), (x - w, y + h)]
        return min(cls.seg_seg(a, b, c[i], c[(i + 1) % 4]) for i in range(4))

    @staticmethod
    def apart(pts, a, b):
        """more than 1.5 mm between the boxes round a track and round a-b: no need to measure"""
        xs, ys = [q[0] for q in pts], [q[1] for q in pts]
        return min(xs) > max(a[0], b[0]) + 1.5 or max(xs) < min(a[0], b[0]) - 1.5 or \
            min(ys) > max(a[1], b[1]) + 1.5 or max(ys) < min(a[1], b[1]) - 1.5

    def track_ok(self, net, layer, a, b, w):
        need = CLR + w / 2 - 1e-4
        if min(self.seg_seg(a, b, q, r) for q, r in self.edges) < 0.3 + w / 2:
            return False
        area = min(a[0], b[0]) - 1.2, min(a[1], b[1]) - 1.2, max(a[0], b[0]) + 1.2, max(a[1], b[1]) + 1.2
        if any(p[2] != net and p[7 if layer == 'F.Cu' else 8] and self.rect_seg(p, a, b) < need for p in self.near[0].get(*area)):
            return False
        if any(n != net and self.seg_pt(v, a, b) < VIA / 2 + need for n, v in self.near[1].get(*area)):
            return False
        return all(n == net or l != layer or self.seg_seg(a, b, q, s) >= need + ww / 2 for n, l, ww, q, s in self.near[2].get(*area))

    def via_ok(self, net, v, gap=0.0):
        """clear of every other net's copper on both sides, and not on any pad"""
        r = VIA / 2
        area = v[0] - 1.2, v[1] - 1.2, v[0] + 1.2, v[1] + 1.2
        for p in self.near[0].get(*area):
            d = math.hypot(max(abs(p[3] - v[0]) - p[5], 0), max(abs(p[4] - v[1]) - p[6], 0))
            if d < r + (0.02 if p[2] == net and p[2] else CLR + gap):
                return False
        if any(math.dist(v, q) < (VIA + CLR + gap if n != net else SAME) - 1e-4 for n, q in self.near[1].get(*area)):
            return False
        if net == '+3V3' and self.in_core(v):                    # its plane is cut away there
            return False
        if any(self.seg_pt(v, a, b) < r + 0.35 for a, b in self.edges):
            return False
        return all(n == net or self.seg_pt(v, q, s) >= r + CLR + gap + ww / 2 - 1e-4 for n, l, ww, q, s in self.near[2].get(*area))

    @classmethod
    def in_core(cls, v):
        ring = list(zip(CORE_AREA, CORE_AREA[1:] + CORE_AREA[:1]))
        if min(cls.seg_pt(v, a, b) for a, b in ring) < VIA / 2 + CLR:
            return True
        return sum((a[1] > v[1]) != (b[1] > v[1]) and v[0] < a[0] + (v[1] - a[1]) * (b[0] - a[0]) / (b[1] - a[1]) for a, b in ring) % 2 == 1

    def add(self, net, layer, w, pts, via=None):
        pts = [(round(x, 4), round(y, 4)) for x, y in pts]
        self.wires.append((net, layer, w, pts))
        for piece, box in self.pieces(self.wires[-1]):
            self.near[2].put(piece, *box)
        if via:
            self.add_via(net, (round(via[0], 4), round(via[1], 4)))


def ball_vias(B):
    fx, fy = LX + FPGA[0], LY + FPGA[1]
    for ref, num, net, x, y, *_ in B.pads:
        if ref != 'U5' or not net or net.startswith('unconnected'):
            continue
        r, c = ROWS.index(num[0]), int(num[1:]) - 1
        ring = min(r, c, 15 - r, 15 - c) + 1
        if num in CORNERS:                                       # core supply: outwards, clear of the tracks that come in
            B.add(net, 'F.Cu', 0.3, [(x, y), (x + math.copysign(0.8, x - fx), y)], via=(x + math.copysign(0.8, x - fx), y))
            continue
        if net.split('/')[-1] in ON_TOP or ring < 3 and net not in PLANES and num not in CONFIG:
            continue
        s, t = math.copysign(0.5, x - fx), math.copysign(0.5, y - fy)
        s, t = CONFIG.get(num, (s, t))
        B.add(net, 'F.Cu', 0.2, [(x, y), (x + s, y + t)], via=(x + s, y + t))


def buffer_vias(B):
    """power pins of the buffers and their capacitors: hw/clip/power_vias.py, straight inwards under the chip"""
    deep = (2.35, 1.65)
    vcc = []
    for u in FINE:
        pp = [p for p in B.pads if p[0] == u]
        cx, cy = sum(p[3] for p in pp) / len(pp), sum(p[4] for p in pp) / len(pp)
        flat = abs(pp[0][3] - pp[1][3]) > 0.1
        last = {}
        for ref, num, net, x, y, *_ in sorted(pp, key=lambda p: (p[3], p[4])):
            if net not in PLANES:
                continue
            side, along = ((y > cy), x) if flat else ((x > cx), y)
            prev = last.get(side)
            d = 1 - prev[1] if prev and along - prev[0] < 0.9 else 0
            last[side] = (along, d)
            s = deep[d] if side else -deep[d]
            over = y - (LY + 12.75)
            if u == 'U3' and over > 0:                           # U3 overhangs the socket's front pads
                if over > 1.5:
                    s = math.copysign(2.8, s)
                v = (cx + s - math.copysign(over, s), y - over)
                B.add(net, 'F.Cu', W_FINE, [(x, y), (cx + s, y), v], via=v)
            else:
                v = (x, cy + s) if flat else (cx + s, y)
                B.add(net, 'F.Cu', W_FINE, [(x, y), v], via=v)
            if net == '+3V3':
                vcc.append((x, y))
    done = set()
    for n in [k for k in range(1, 20) if k % 5]:
        pp = [p for p in B.pads if p[0] == 'C%d' % n]
        cx, cy = sum(p[3] for p in pp) / 2, sum(p[4] for p in pp) / 2
        for ref, num, net, x, y, hw, hh, *_ in pp:
            horiz = abs(x - cx) > abs(y - cy)
            if net == '+3V3':
                px, py = min(vcc, key=lambda q: math.dist(q, (x, y)))
                if horiz:
                    k, j = (1 if x > px else -1), abs(y - py)
                    pts = [(px, py), (x - 0.35 * k - j * k, py), (x - 0.35 * k, y), (x, y)]
                else:
                    k, j = (1 if y > py else -1), abs(x - px)
                    pts = [(px, py), (px, y - (0.35 + j) * k), (x, y - 0.35 * k), (x, y)]
                B.add(net, 'F.Cu', W_FINE, pts if j > 0.01 else [(px, py), (x, y)])
                done.add((ref, num))
            else:
                ux, uy = (math.copysign(1, x - cx), 0) if horiz else (0, math.copysign(1, y - cy))
                r = (hw if horiz else hh) + VIA / 2 + 0.25
                v = (x + ux * r, y + uy * r)
                if B.via_ok(net, v) and B.track_ok(net, 'F.Cu', (x, y), v, W_FINE):
                    B.add(net, 'F.Cu', W_FINE, [(x, y), v], via=v)
                    done.add((ref, num))                         # otherwise pad_vias() finds it another place
    return done


def doglegs(a, b):
    """a to b with nothing but 45 degree turns: one straight run and one diagonal, in either order"""
    dx, dy = b[0] - a[0], b[1] - a[1]
    m = min(abs(dx), abs(dy))
    sx, sy = math.copysign(m, dx), math.copysign(m, dy)
    if m < 0.01 or abs(abs(dx) - abs(dy)) < 0.01:
        return [[a, b]]
    return [[a, (a[0] + sx, a[1] + sy), b], [a, (b[0] - sx, b[1] - sy), b]]


def join(B, p, new=True):
    """connect a pad to a via of its net: one that is there already (straight or with one 45 degree bend), or a new one if that is nearer"""
    ref, num, net, x, y, hw, hh, front, _ = p
    layer = 'F.Cu' if front else 'B.Cu'
    w = W_FINE if min(hw, hh) < 0.2 else 0.3 if min(hw, hh) < 0.35 else W_PAD
    best = None
    for k in range(8 if new else 0):
        ang = k * math.pi / 4
        ux, uy = round(math.cos(ang), 6), round(math.sin(ang), 6)
        if min(hw, hh) < 0.2 and (abs(ux) > 0.01) == (hw < hh) and (abs(uy) > 0.01) == (hh < hw):
            continue                                             # leave a narrow pin along its own axis
        for step in range(4, 60):
            d = step * 0.05
            v = (x + ux * d, y + uy * d)
            if best and d >= best[0]:
                break
            if B.via_ok(net, v, 0.0) and B.track_ok(net, layer, (x, y), v, w):
                best = (d, v)
                break
    reach = min(best[0], 2.5) if best else 2.5
    for d, v in sorted((math.dist(v, (x, y)), v) for n, v in B.vias if n == net):
        if d >= reach:
            break
        for ww in ((w, W_FINE) if not best else (w,)):           # a thinner track only where there is no other way
            for pts in doglegs((x, y), v):
                if all(B.track_ok(net, layer, a, b, ww) for a, b in zip(pts, pts[1:])):
                    B.add(net, layer, ww, pts)
                    return True
    if best:
        B.add(net, layer, w, [(x, y), best[1]], via=best[1])
    return bool(best)


def supplies(B):
    """the core supply from FB1 into its area on In2, and the supply pins on the connector side of the transmitter"""
    at = {(p[0], p[1]): p for p in B.pads}
    (fx, fy), (cx, cy), (dx, dy) = (at[k][3:5] for k in (('FB1', '2'), ('C107', '1'), ('C108', '1')))
    B.add('VCC_CORE', 'B.Cu', 0.8, [(fx, fy), (cx, cy)])
    B.add('VCC_CORE', 'B.Cu', 0.6, [(dx, dy), (LX + 63.35, dy)], via=(LX + 63.35, dy))
    (gx, gy), (hx, hy) = at['FB2', '2'][3:5], at['C109', '1'][3:5]
    B.add('VCCPLL', 'B.Cu', 0.6, [(gx, gy), (hx, hy)])
    lx = at['L301', '1'][3]                                      # 1.8 V to the three filters, from the side of its regulator
    B.add('+1V8', 'B.Cu', 0.5, [(lx, at['L301', '1'][4]), (lx, LY + 8.0), (lx + 2.1, LY + 10.1), (lx + 2.1, LY + 11.2)])
    tx, ty = at['TP506', '1'][3:5]
    vx, vy = LX + 54.3, LY + 9.7                                 # via of ball T16
    B.add('VCC_CORE', 'B.Cu', 0.3, [(vx, vy), (vx + ty - vy, ty), (tx, ty)])
    for s in (-0.3, 0.3):
        v = (LX + 57.65, fy + s)
        assert B.via_ok('VCC_CORE', v), v
        B.add('VCC_CORE', 'B.Cu', 0.4, [(fx, fy + s), v], via=v)
    for pin in ('19', '25', '29', '31'):
        _, _, net, x, y, *_ = at['U8', pin]
        v = (LX + 73.375, y)
        assert B.via_ok(net, v) and B.track_ok(net, 'F.Cu', (x, y), v, 0.2), (pin, v)
        B.add(net, 'F.Cu', 0.2, [(x, y), v], via=v)


def pad_vias(B, done):
    """every other surface pad on a plane net; the decoupling first and in the same order as place_caps() did it"""
    left = []
    first = {c: i for i, c in enumerate(targets())}
    todo = [p for p in B.pads if not (p[7] and p[8]) and p[0] not in FINE + ('U5',) and (p[0], p[1]) not in done and
            (p[2] in PLANES or p[0] in first and p[2] in CORE or p[0] in PIN_VIA) and not (p[0] == 'U8' and p[1] in ('65', ''))]
    for p in sorted(todo, key=lambda p: (first.get(p[0], 999), p[1] if p[0] in first else '', min(p[5], p[6]))):
        if not join(B, p, p[2] in PLANES):
            left.append('%s.%s(%s)' % (p[0], p[1], p[2]))
    ex, ey = next((p[3], p[4]) for p in B.pads if p[0] == 'U8' and p[1] == '65')
    for i in (-1.5, 0, 1.5):
        for j in (-1.5, 0, 1.5):
            B.add_via('GND', (ex + i, ey + j))
    return left


def bus(B, path, say=True):
    """the bundles, with a note of every clash"""
    wires, vias = buses.plan(path)
    bad = []
    for n, v in vias:
        if not B.via_ok(n, v):
            bad.append('via %s (%.2f, %.2f)' % (n, v[0] - LX, v[1] - LY))
    for n, l, w, pts in wires:
        for a, b in zip(pts, pts[1:]):
            if not B.track_ok(n, l, a, b, w):
                bad.append('%s %s (%.2f, %.2f)-(%.2f, %.2f)' % (n, l, a[0] - LX, a[1] - LY, b[0] - LX, b[1] - LY))
        B.add(n, l, w, pts)
    for n, v in vias:
        B.add_via(n, v)
    if say:
        print('bundles: %d tracks, %d vias, %d clashes' % (len(wires), len(vias), len(bad)), *bad, sep='\n   ')


def plan(path):
    B = Board(path)
    ball_vias(B)
    done = buffer_vias(B)
    bus(B, path)
    supplies(B)
    left = pad_vias(B, done)
    print('fanout: %d stubs, %d vias; no room for a via: %s' % (len(B.wires), len(B.vias), ' '.join(left) or 'none'))
    return B.wires, [(n, v, VIA, DRILL) for n, v in B.vias]


# ---------------------------------------------------------------- decoupling on the underside
def targets():
    """cap -> (chip, pin it serves); same order as the capture files"""
    import partdata as pd
    t = {}
    vcc = sorted((b for b, p in pd.FPGA_BALLS.items() if p['NAME'] == 'VCC'), key=pd.ball_key)
    vccx = sorted((b for b, p in pd.FPGA_BALLS.items() if p['NAME'] == 'VCCX'), key=pd.ball_key)
    vio = sorted((b for b, p in pd.FPGA_BALLS.items() if p['NAME'].startswith('VCCIO')), key=pd.ball_key)
    t.update({'C%d' % (101 + i): ('U5', b) for i, b in enumerate(vcc)})
    t.update({'C111': ('U5', 'G10'), 'C110': ('U5', 'G10'), 'C113': ('U5', 'K7'), 'C112': ('U5', 'K7')})
    t.update({'C%d' % (114 + i): ('U5', b) for i, b in enumerate(vccx + vio)})
    t['R100'] = ('U5', 'L7')
    vdd = sorted(n for n, v in pd.SDRAM_PINS.items() if v in ('VDD', 'VDDQ'))
    t.update({'C%d' % (201 + i): ('U7', str(p)) for i, p in enumerate(vdd)})
    t.update({'C302': ('U8', '1'), 'C303': ('U8', '11'), 'C304': ('U8', '31'), 'C305': ('U8', '51'), 'C307': ('U8', '12'),
              'C308': ('U8', '13'), 'C310': ('U8', '15'), 'C311': ('U8', '19'), 'C312': ('U8', '25'), 'C314': ('U8', '29')})
    t.update({'C130': ('U5', 'D5'), 'C131': ('U5', 'D12'), 'C132': ('U5', 'N5'), 'C133': ('U5', 'M13'),
              'C220': ('U7', '9'), 'C221': ('U7', '35')})
    return t


SIZE = {'0402': (0.96, 0.31, 0.32), '0603': (1.55, 0.45, 0.5), '0805': (1.9, 0.55, 0.75)}      # pad pitch, half length, half width


def place_caps(path):
    B = Board(path)
    ball_vias(B)
    buffer_vias(B)
    bus(B, path, False)
    supplies(B)
    wires = B.wires
    keep = [('bus', '', n, (a[0] + b[0]) / 2, (a[1] + b[1]) / 2, abs(a[0] - b[0]) / 2 + w / 2, abs(a[1] - b[1]) / 2 + w / 2, False, True)
            for n, l, w, pts in wires if l == 'B.Cu' for a, b in zip(pts, pts[1:])]
    keep += [p for p in B.pads if p[8]]                           # pads on the underside
    xy = {(p[0], p[1]): (p[3], p[4]) for p in B.pads}
    big = {'C109': '0603', 'C130': '0603', 'C131': '0603', 'C132': '0603', 'C133': '0603', 'C220': '0805', 'C221': '0805'}
    out, far = {}, []
    for ref, (chip, pin) in targets().items():
        pitch, hl, hw = SIZE[big.get(ref, '0402')]
        tx, ty = xy[chip, pin]
        net = next(p[2] for p in B.pads if (p[0], p[1]) == (chip, pin))
        # every spot on a 0.25 mm grid around the pin, four ways round, tested together
        g = np.arange(-34, 35) * 0.25
        gx, gy = (a.ravel() for a in np.meshgrid(np.round((tx + g) * 4) / 4, np.round((ty + g) * 4) / 4, indexing='ij'))
        V = np.array([v for _, v in B.vias if math.dist(v, (tx, ty)) < 13] or [(1e6, 1e6)])
        K = np.array([p[3:7] for p in keep if abs(p[3] - tx) < 14 + p[5] and abs(p[4] - ty) < 14 + p[6]] or [(1e6, 1e6, 0, 0)])
        spots = []
        for rot, ux, uy in ((0, 1, 0), (90, 0, -1), (180, -1, 0), (270, 0, 1)):
            w, h = (hl, hw) if ux else (hw, hl)
            good = np.ones(len(gx), bool)
            for k in (-1, 1):                                    # pad 1 (the supply side), pad 2
                qx, qy = gx + k * ux * pitch / 2, gy + k * uy * pitch / 2
                good &= (qx <= LX + 79) & (qy <= LY + 25.2) & (qy >= LY - 9.4)
                dx, dy = np.abs(qx[:, None] - V[:, 0]) - w, np.abs(qy[:, None] - V[:, 1]) - h
                good &= (np.hypot(np.maximum(dx, 0), np.maximum(dy, 0)) >= VIA / 2 + CLR + 0.01).all(axis=1)
                good &= ((np.abs(qx[:, None] - K[:, 0]) >= K[:, 2] + w + 0.25) |
                         (np.abs(qy[:, None] - K[:, 1]) >= K[:, 3] + h + 0.25)).all(axis=1)
            if not good.any():
                continue
            ax, ay = gx - ux * pitch / 2, gy - uy * pitch / 2
            d = np.where(good, np.hypot(ax - tx, ay - ty), 1e9)
            for n in np.argsort(d)[:int(good.sum())]:
                a, c = (float(ax[n]), float(ay[n])), (float(2 * gx[n] - ax[n]), float(2 * gy[n] - ay[n]))
                spots.append((float(d[n]), float(gx[n]), float(gy[n]), rot,
                              [(ref, '1', net, *a, w, h, False, True), (ref, '2', 'GND', *c, w, h, False, True)]))
        best = None
        for spot in sorted(spots):                               # the nearest one from which both ends can be connected
            if spot[0] > 7:
                break
            state = len(B.pads), len(B.wires), len(B.vias)
            for q in spot[4]:
                B.add_pad(q)
            if all(q[2] not in PLANES + CORE or q[2] in CORE and ref in big or join(B, q, q[2] in PLANES) for q in spot[4]):
                best = spot
                break
            B.undo(*state)
        if not best:
            raise SystemExit('no place for ' + ref)
        d, cx, cy, rot, pp = best
        keep += pp
        if d > 3:
            far.append('%s %.1f' % (ref, d))
        out[ref] = (cx, cy, rot, 'B')
    print('decoupling: %d parts placed on the underside; further than 3 mm from their pin: %s' % (len(out), ', '.join(far) or 'none'))
    return out
