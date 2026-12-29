"""The signal bundles of the main board, drawn exactly instead of autorouted.

  wires, vias = plan('build/placed.kicad_pcb')        used by fanout.plan(); the router keeps them (locked)

Within a bundle the tracks keep one pitch and every fold lies on one straight line. SLOTS below is the other half of this:
the FPGA ball of each bundled signal, chosen in the order in which the tracks arrive, so that nothing crosses.
assign_balls.py takes those balls as given and finds places for the rest.

  left side    27 ways in on the top layer: a ball of column 1, the gap below it to column 2, and so on.
               D31-D16 from U3, then RST_, RGA1-8, CCK, CAS_ from U4
  top side     G4-G7 and R0-R7 from U1, on both sides of the two JTAG balls A6 and A7
  underside    BLANK, ZD, blue, G0-G3 from U2: a column of vias, then in half-grid lanes between the vias of the balls
  front side   the SDRAM's near row of pins, except the six in the middle, on top; its far row on In2, from vias of the inner balls
  right side   video to the HDMI transmitter, and from there the four HDMI pairs to the FFC connector
Coordinates are relative to the centre of Lisa, as in placement.py. Pad positions are read from the board.
"""
import math
import pcbnew
from placement import LX, LY, FPGA

W, PITCH, R2 = 0.15, 0.31, math.sqrt(2)
RED = ['C28OUT', 'G4', 'G5', 'G6', 'G7', 'R0', 'R1', 'R2', 'R3', 'R4', 'R5', 'R6', 'R7']
BLUE = ['BLANK', 'ZD', 'B0', 'B1', 'B2', 'B3', 'B4', 'B5', 'B6', 'B7', 'G0', 'G1', 'G2', 'G3']
DATA = ['D%d' % n for n in range(31, 15, -1)]
ADDR = ['RST_'] + ['RGA%d' % n for n in range(1, 9)] + ['CCK', 'CAS_']
LEFT = 'B1 C2 C1 D2 D1 E2 E1 F2 F1 G2 G1 H2 H1 H3 J1 J2 K1 K2 L1 L2 M1 M2 N1 N2 P1 P2 R1'.split()
TOP = 'A4 B5 A5 B6 A8 B9 A9 C9 A10 B11 A11 B12'.split()
VIDEO = ['VID_D11', 'VID_D10', 'VID_D9', 'VID_CLK'] + ['VID_D%d' % n for n in range(8, -1, -1)] + ['VID_DE', 'VID_HS']
RIGHT = 'E15 E16 F15 F16 G15 G16 H15 H16 J15 J16 K15 K16 L15 L16 M15'.split()
VIDEO_TOP = ['VID_D%d' % n for n in range(12, 18)]               # pins on the rear side of the transmitter
CORNER = 'D16 D15 C16 A15 B14 A14'.split()
FRONT = ['VID_VS', 'ADV_MCLK', 'I2S_SDATA', 'I2S_SCLK', 'I2S_LRCLK']                    # pins on its front side
CORNER2 = 'N15 N16 P15 P16 R16'.split()
SD_LEFT = ['SD_DQ%d' % n for n in range(23, 15, -1)] + ['SD_DQM2', 'SD_A2', 'SD_A1', 'SD_A0', 'SD_A10', 'SD_BA1']
BOTTOM_L = 'T2 R3 T3 R4 T4 R5 T5 R6 T6 R7 T7 R8 T8 P8'.split()
SD_RIGHT = ['SD_DQ%d' % n for n in range(8)]                     # from the right
BOTTOM_R = 'T15 T14 R14 T13 R13 T12 R12 T11'.split()
SLOTS = dict(zip(DATA + ADDR, LEFT))
SLOTS.update(zip(RED[1:], TOP))
SLOTS.update(zip(VIDEO, RIGHT))
SLOTS.update(zip(VIDEO_TOP, CORNER))
SLOTS.update(zip(FRONT, CORNER2))
SLOTS.update(zip(SD_LEFT, BOTTOM_L))
SLOTS.update(zip(SD_RIGHT, BOTTOM_R))
ON_TOP = set(SLOTS)                                              # reach their ball without a via
# blue: ball and the y of its lane at the FPGA. Even multiples end at the via of column 3, the others pass it
BLUE_IN = dict(zip(BLUE, [('C4', -4.3), ('C5', -3.3), ('D3', -2.8), ('E6', -2.3), ('E3', -1.8), ('F4', -1.3), ('F3', -0.8), ('G4', -0.3),
                          ('G3', 0.2), ('G5', 0.7), ('H4', 1.2), ('H5', 1.7), ('J4', 2.7), ('J3', 3.2)]))
# far row of the SDRAM, in the order of its pins: ball and the x of its lane where it leaves the FPGA
FAR = {'SD_DQ24': ('K3', 37.2), 'SD_DQ25': ('L3', 38.2), 'SD_DQ26': ('M3', 38.5), 'SD_DQ27': ('N3', 39.5), 'SD_DQ28': ('L4', 40.5),
       'SD_DQ29': ('P4', 41), 'SD_DQ30': ('L5', 41.5), 'SD_DQ31': ('P5', 42), 'SD_DQM3': ('M6', 42.5), 'SD_A3': ('P6', 43),
       'SD_A4': ('N6', 43.5), 'SD_A5': ('P7', 44), 'SD_A6': ('N7', 44.5), 'SD_A7': ('N8', 45), 'SD_A8': ('L8', 45.5), 'SD_A9': ('K6', 46),
       'SD_CKE': ('L9', 46.5), 'SD_DQM1': ('N10', 48.5), 'SD_DQ8': ('P11', 49), 'SD_DQ9': ('N11', 49.5), 'SD_DQ10': ('P12', 50),
       'SD_DQ11': ('L12', 50.5), 'SD_DQ12': ('P13', 51), 'SD_DQ13': ('L13', 51.5), 'SD_DQ14': ('N14', 52.5), 'SD_DQ15': ('M14', 53.6)}
SLOTS.update({n: b for n, (b, _) in list(BLUE_IN.items()) + list(FAR.items())})
# the pins in the middle of the near row, but for CAS: ball, y of the way out between the vias, x of the lane, y of the via under the chip
MIDDLE = {'SD_BA0': ('M7', 6.7, 45.5, 14.5), 'SD_CS_N': ('K11', 4.7, 46.5, 14.5), 'SD_RAS_N': ('M11', 5.7, 47.5, 15.2),
          'SD_WE_N': ('K12', 4.7, 49.5, 14.5), 'SD_DQM0': ('K13', 4.7, 50.5, 15.4)}
SLOTS.update({n: v[0] for n, v in MIDDLE.items()})
SLOTS.update(SD_CAS_N='R11', SD_CLK='M10')
ON_TOP.add('SD_CAS_N')
# the last six pins on the rear side of the transmitter, on In2: ball, y of the lane at the FPGA, y of the lane at the pin, y of the via
REAR = {'VID_D18': ('D14', -2.8, -1.1, -1.1), 'VID_D19': ('E14', -1.8, -0.4, -0.4), 'VID_D20': ('F13', -1.3, 0.08, -1.1),
        'VID_D21': ('F14', -0.8, 0.39, -0.4), 'VID_D22': ('G13', -0.3, 0.70, -1.1), 'VID_D23': ('G14', 0.2, 1.01, -0.4)}
SLOTS.update({n: v[0] for n, v in REAR.items()})
ROWS = 'ABCDEFGHJKLMNPRT'
SQUEEZE = ['SD_DQM3'] + ['SD_A%d' % n for n in range(3, 10)] + ['SD_CKE']


def ball(b):
    return FPGA[0] - 7.5 + int(b[1:]) - 1, FPGA[1] - 7.5 + ROWS.index(b[0])


def ball_via(b):
    """the via of an inner ball, as fanout.ball_vias() places it: away from the middle"""
    x, y = ball(b)
    return x + math.copysign(0.5, x - FPGA[0]), y + math.copysign(0.5, y - FPGA[1])


def plan(path):
    b = pcbnew.LoadBoard(path)
    at, half = {}, {}                                            # (net, U/RN) -> pad centre, half its longer side
    pin = {}
    for f in b.GetFootprints():
        for p in f.Pads():
            q, bb = p.GetPosition(), p.GetBoundingBox()
            net, kind = p.GetNetname().split('/')[-1], f.GetReference().rstrip('0123456789')
            if f.GetReference() == 'U5':
                continue
            xy = pcbnew.ToMM(q.x) - LX, pcbnew.ToMM(q.y) - LY
            if f.GetReference() in ('U7', 'U8'):
                pin[net] = xy
            half[net, kind] = pcbnew.ToMM(max(bb.GetWidth(), bb.GetHeight())) / 2
            at[net, kind] = xy
    full = {}
    for i in range(b.GetNetCount()):
        n = b.FindNet(i).GetNetname()
        full[n.split('/')[-1]] = n
    wires, vias, p = [], [], PITCH

    def draw(net, *pts, layer='F.Cu', via=False, w=W):
        keep = [pts[0]]
        for q in pts[1:]:
            if math.dist(q, keep[-1]) > 1e-6:
                keep.append(q)
        for a, c in zip(keep, keep[1:]):
            dx, dy = abs(a[0] - c[0]), abs(a[1] - c[1])
            assert min(dx, dy) < 1e-6 or abs(dx - dy) < 1e-6, '%s: %s-%s is not on 45 degrees' % (net, a, c)
        wires.append((full[net], layer, w, [(x + LX, y + LY) for x, y in keep]))
        if via:
            vias.append((full[net], (keep[-1][0] + LX, keep[-1][1] + LY)))

    def into(b_, side):
        """last points of a track that reaches the FPGA from `side`: straight to an outer ball, or through the gap and 45 degrees"""
        bx, by = ball(b_)
        c, r = int(b_[1:]) - 1, ROWS.index(b_[0])
        return bx, by, {'L': c, 'R': 15 - c, 'T': r}[side]

    # ---- buffer pin -> array pad: straight out of the pin, one 45 degree step in the middle of the gap, straight into the pad
    for (net, kind), (x, y) in list(at.items()):
        if not net.endswith('_B') or kind != 'U' or (net, 'RN') not in at:
            continue
        px, py = at[net, 'RN']
        if abs(px - x) > abs(py - y):
            d, s = abs(py - y), math.copysign(1, px - x)
            e = (x + s * half[net, 'U'] + px - s * half[net, 'RN'] + s * d) / 2
            draw(net, (x, y), (e - s * d, y), (e, py), (px, py))
        else:
            d, s = abs(px - x), math.copysign(1, py - y)
            e = (y + s * half[net, 'U'] + py - s * half[net, 'RN'] + s * d) / 2
            draw(net, (x, y), (x, e - s * d), (px, e), (px, py))

    # ---- left side of the FPGA: data from U3, control and address from U4
    xe = 37.3                                                    # here the rows of the FPGA begin
    y0 = FPGA[1] - 6.5

    def row(k, net):
        """row line k, then into the ball"""
        y = y0 + 0.5 * k
        bx, by, depth = into(SLOTS[net], 'L')
        return [(xe, y), (bx, y)] if depth == 0 else [(xe, y), (bx - 0.5, y), (bx, by)]
    x0, x1 = at['D31', 'RN'][0] + 0.5, at['D16', 'RN'][0] + 0.5
    for k, n in enumerate(DATA):
        x, y = at[n, 'RN']
        lane = 6.04 + k * p
        c = xe + y0 + 0.5 * k                                    # the climb: y = -x + c
        if lane > y:                                             # down to its lane
            q = at['D31', 'RN'][1] - x0 + k * p * R2
            pts = [(x, y), (y - q, y), (lane - q, lane)]
        else:                                                    # up to its lane
            q = at['D16', 'RN'][1] + x1 - (15 - k) * p * R2
            pts = [(x, y), (q - y, y), (q - lane, lane)]
        draw(n, *pts, (c - lane, lane), *row(k, n))
    for i, n in enumerate(ADDR):
        x, y = at[n, 'RN']
        k, xv = i + 16, 31.3 + i * p
        c = xe + y0 + 0.5 * k
        draw(n, (x, y), (xv - 0.4, y), (xv, y - 0.4), (xv, c - xv), *row(k, n))

    # ---- top side: green high and red from U1, over the empty rear edge; the two copies of the clock leave to the underside
    order = ['C28OUT_MEM'] + RED
    d = -29.15
    for i, n in enumerate(order):
        k = i - 1
        x, y = at[n, 'RN']
        dk, hi = d - k * p * R2, -16.15 - k * p                  # up, right between U1 and the regulator, down: y = x + dk
        pts = [(x, y), (x, hi + 0.4), (x + 0.4, hi), (hi - dk, hi)]
        if k < 0:
            v, (vx, vy) = (-5.6 - dk, -4.4), ball_via('F7')
            draw(n, *pts, (-5.6 - dk, -5.6), v, via=True)
            draw(n, v, (v[0] + vy - 0.5 - v[1], vy - 0.5), (vx - 0.5, vy - 0.5), (vx, vy), layer='In2.Cu')
        elif k == 0:
            v, (vx, vy) = (-4.3 - dk, -4.3), ball_via('C12')
            draw(n, *pts, v, via=True)
            draw(n, v, (vx - 0.5, v[1]), (vx, vy), layer='In2.Cu')
        else:
            lo = -5.59 - k * p
            bx, by, depth = into(SLOTS[n], 'T')
            j = TOP.index(SLOTS[n])
            xs = 41.5 + 0.5 * j if j < 4 else 45.5 + 0.5 * (j - 4)
            end = [(bx, by)] if depth == 0 else [(xs, by - 0.5), (bx, by)]
            draw(n, *pts, (lo - dk, lo), (xs - 0.5, lo), (xs, lo + 0.5), *end)

    # ---- blue, green low, BLANK, ZD: U2 -> a column of vias -> the underside
    xv, xu = 21.5, 38.4                                          # in half-grid lanes from xu on
    for k, n in enumerate(BLUE):
        x, y = at[n, 'RN']
        lane, yv = 1.7 + k * p, -3.4 + 0.65 * k
        ck = (k - 13) * p * R2                                   # G3's diagonal is y = x, clear of D31
        turn = min(x + ck, lane - 0.4)
        draw(n, (x, y), (x, turn), (x + lane - turn, lane), (xv - 0.6 - (lane - yv), lane), (xv - 0.6, yv), (xv, yv), via=True)
        b_, yl = BLUE_IN[n]
        vx, vy = ball_via(b_)
        draw(n, (xv, yv), (xu - abs(yl - yv), yv), (xu, yl), (vx - abs(vy - yl), yl), (vx, vy), layer='B.Cu')

    # ---- video: right side of the FPGA -> left side of the transmitter
    xr = FPGA[0] + 7.5
    for k, n in enumerate(VIDEO):
        px, py = pin[n]
        bx, by, depth = into(SLOTS[n], 'R')
        y = FPGA[1] - 4.0 + 0.5 * k
        a = [(bx, by)] if depth == 0 else [(bx, by), (bx + 0.5, y)]
        draw(n, *a, (56.0, y), (56.0 + abs(py - y), py), (px, py))
    # ---- video: -> its rear side, the first six pins
    for k, n in enumerate(VIDEO_TOP):
        px, py = pin[n]
        bx, by = ball(SLOTS[n])
        lane = -3.75 - k * p
        end = [(px - 0.3, lane), (px, lane + 0.3), (px, py)]
        if k < 3:
            y = FPGA[1] - 4.5 - 0.5 * k
            a = [(bx, by)] if bx > xr - 0.1 else [(bx, by), (bx + 0.5, y)]
            xt = 55.2 + 0.05 * k
            draw(n, *a, (xt, y), (xt + y - lane, lane), *end)
        else:
            hi = -6.0 - (k - 3) * p
            q = -60.3 - (k - 3) * p * R2                        # down past the via of A16: y = x + q
            xs = 52.5 - 0.5 * (k - 3)
            a = [(bx, by)] if by < FPGA[1] - 7 else [(bx, by), (xs, by - 0.5)]
            draw(n, *a, (xs, hi + 0.4), (xs + 0.4, hi), (hi - q, hi), (lane - q, lane), *end)
    # ---- syncs and audio: -> its front side
    for k, n in enumerate(FRONT):
        px, py = pin[n]
        bx, by, depth = into(SLOTS[n], 'R')
        y, lane = by - (0.5 if depth else 0), 10.0 + k * p
        a = [(bx, by)] if depth == 0 else [(bx, by), (bx + 0.5, y)]
        draw(n, *a, (55.0, y), (55.0 + lane - y, lane), (px - 0.2, lane), (px, lane - 0.2), (px, py))

    # ---- SDRAM, near row: down from the ball, sideways in its lane, down into the pin
    for names, balls_, s in ((SD_LEFT, BOTTOM_L, -1), (SD_RIGHT, BOTTOM_R, 1)):
        for k, n in enumerate(names):
            px, py = pin[n]
            bx, by = ball(balls_[k])
            deep = 15 - ROWS.index(balls_[k][0])
            x = bx if deep == 0 else bx + (0.5 if deep == 2 else -0.5)
            a = [(bx, by)] if deep == 0 else [(bx, by), (x, by + 0.5)]
            if k < 8:
                lane, e = 10.2 + k * 0.304, 0.3 if k < 7 else 0.2
                draw(n, *a, (x, lane - 0.4), (x + s * 0.4, lane), (px - s * e, lane), (px, lane + e), (px, py))
            else:
                d = abs(px - x)
                draw(n, *a, (x, 12.5 - d), (px, 12.5), (px, py))

    # ---- SDRAM, far row, on In2: out between the vias, one fold to the line of the pin, up through a via beyond the pins
    for n, (b_, xl) in FAR.items():
        px, py = pin[n]
        vx, vy = ball_via(b_)
        yf = 10.45 if n == 'SD_DQ25' else 10.6
        yv = 23.3 if round((px - 35.5) / 0.5) % 2 else 22.6
        s, d = math.copysign(0.5, xl - vx), abs(xl - vx)
        a = [(vx, vy)] if d < 0.01 else [(vx, vy), (vx + s, vy + 0.5)] if d < 0.51 else \
            [(vx, vy), (vx + s, vy + 0.5), (xl - s, vy + 0.5), (xl, vy + 1)]
        if n in SQUEEZE:                                         # close together below the near row: room for its vias beside them
            i = SQUEEZE.index(n)
            xm, y2 = 43 + 0.31 * i, 20.3 - 0.13 * i
            draw(n, *a, (xl, yf), (xm, yf + abs(xm - xl)), (xm, y2), (px, y2 + px - xm), (px, yv), layer='In2.Cu', via=True)
        else:
            draw(n, *a, (xl, yf), (px, yf + abs(px - xl)), (px, yv), layer='In2.Cu', via=True)
        draw(n, (px, yv), (px, py))

    # ---- SDRAM, middle of the near row: on the underside to vias below the chip; CAS without a via; the clock on In2 to its resistor
    for n, (b_, yo, xl, yv) in MIDDLE.items():
        px, py = pin[n]
        (vx, vy), s = ball_via(b_), math.copysign(1, xl - ball_via(b_)[0])
        a = [(vx, vy), (vx + 0.5 * s, yo)]
        if abs(xl - vx) > 0.51:
            a += [(xl - 0.3 * s, yo), (xl, yo + 0.3)]
        end = [(px, yv)] if n != 'SD_DQM0' else [(px, yv - 0.5), (px - 0.5, yv)]     # beside the via of the supply pin
        draw(n, *a, (xl, 10.6), (px, 10.6 + abs(px - xl)), *end, layer='B.Cu', via=True)
        draw(n, *end[::-1], (px, py))
    (bx, by), (px, py) = ball(SLOTS['SD_CAS_N']), pin['SD_CAS_N']
    draw('SD_CAS_N', (bx, by), (bx - 0.5, by + 0.5), (px, py))
    vx, vy = ball_via(SLOTS['SD_CLK'])
    draw('SD_CLK', (vx, vy), (vx - 0.5, vy + 0.5), (vx - 0.5, 10.6), (vx, 11.1), (vx, 18.6), layer='In2.Cu', via=True)
    draw('SD_CLK', (vx, 18.6), at['SD_CLK', 'R'], layer='B.Cu')
    px, py = pin['SD_CLK_R']
    draw('SD_CLK_R', at['SD_CLK_R', 'R'], (vx, 21.5), layer='B.Cu', via=True)
    draw('SD_CLK_R', (vx, 21.5), (px, 21.5 + vx - px), (px, py))

    # ---- video: the last six pins on the rear side, from vias between pins and exposed pad
    for n, (b_, y0_, y1_, yv) in REAR.items():
        px, py = pin[n]
        vx, vy = ball_via(b_)
        a = [(vx, vy)] if abs(y0_ - vy) < 0.01 else [(vx, vy), (vx + 0.5, y0_)]
        end = [(px, yv)] if abs(y1_ - yv) < 0.01 else [(px - 0.3, y1_), (px, y1_ - 0.3), (px, yv)]
        draw(n, *a, (55.0, y0_), (55.0 + y1_ - y0_, y1_), *end, layer='In2.Cu', via=True)
        draw(n, (px, yv), (px, py))

    # ---- HDMI pairs: transmitter pin n and connector pin n are on one line, so all eight are straight, equal and 2.3 mm long
    for n in ('FFC_TXCN', 'FFC_TXCP', 'FFC_TX0N', 'FFC_TX0P', 'FFC_TX1N', 'FFC_TX1P', 'FFC_TX2N', 'FFC_TX2P'):
        (px, py), (jx, jy) = pin[n], at[n, 'J']
        assert abs(py - jy) < 0.002, n
        draw(n, (px, jy), (jx, jy))
    return wires, vias
