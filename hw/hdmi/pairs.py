"""The four TMDS pairs and the ground vias beside them, drawn by script and kept by the router.

plan() returns (prewire, previas) for boardgen.build. 0.25 mm tracks, 0.2 mm apart, on F.Cu over the In1 ground plane:
about 98 ohm differential on JLCPCB's 7628 four-layer stack (calculated). Every bend is a 45 degree one and both tracks of
a pair turn on the same line.
"""
from placement import JX, JY, U1X, J2X, J2Y, LINKS, LINK_Y, LINK_OFF

W, HALF = 0.25, 0.225                     # track width, half the pitch of a pair
FFC_HALF = 0.25                           # J2's pins are 0.5 mm apart: the pair keeps that spacing as far as the links
U1_PAD_Y = -8.04
LANE = {'D2': -9.3, 'D1': -10.25, 'D0': -11.2, 'CK': -12.15}          # height of each pair under the body of U1
U1_X = {'D2': (4.59, 3.94), 'D1': (3.29, 2.64), 'D0': (1.34, 0.69), 'CK': (0.05, -0.60)}      # U1 pads: P, N
J1_X = {'D2': (4.75, 3.75), 'D1': (3.25, 2.25), 'D0': (1.75, 0.75), 'CK': (0.25, -0.75)}      # J1 pads: P, N
FFC_NET = {'D2': 'FFC_TX2', 'D1': 'FFC_TX1', 'D0': 'FFC_TX0', 'CK': 'FFC_TXC'}
CHAMFER = {'D2': 0.3, 'D1': 0.6, 'D0': 0.6, 'CK': 0.6}      # of the inner track where a pair turns towards J1
JOG_Y = -6.62                             # middle of the small step between U1's pads and J1's


def page(pts):
    return [(round(JX + x, 4), round(JY + y, 4)) for x, y in pts]


def plan():
    pre, vias = [], []
    for k, (lx, *_refs) in LINKS.items():
        yl, yu = LINK_Y[k], LANE[k]
        for s, pol, i in ((1, 'P', 0), (-1, 'N', 1)):
            # J2 pad -> link: straight, then a step out to the row of the link
            step = LINK_OFF - FFC_HALF
            pre.append((FFC_NET[k] + pol, 'F.Cu', W, page([
                (13.85, yl + s * FFC_HALF), (lx + 1.45 + step, yl + s * FFC_HALF), (lx + 1.45, yl + s * LINK_OFF), (lx + 0.51, yl + s * LINK_OFF)])))
            # link -> lane under U1 -> U1 pad -> J1 pad
            step = LINK_OFF - HALF
            a = lx - 1.45
            pts = [(lx - 0.51, yl + s * LINK_OFF)]
            d = yu - yl                                            # move to the lane at 45 degrees; the turns are shifted so
            if k == 'CK':                                          # that the pair keeps its spacing on the diagonal
                n0 = a + yl - LINK_OFF                             # x + y of the N diagonal, which starts right at the link
                diag = n0 if s < 0 else n0 + 2 * HALF * 1.41421356
                pts += [(diag - (yl + s * LINK_OFF), yl + s * LINK_OFF), (diag - (yu + s * HALF), yu + s * HALF)]
            else:
                pts += [(a, yl + s * LINK_OFF), (a - step, yl + s * HALF)]
                if d:
                    x1 = 6.05 + abs(d) / 2 + s * HALF * 0.41421356 * (1 if d > 0 else -1)
                    pts += [(x1, yl + s * HALF), (x1 - abs(d), yu + s * HALF)]
            xu, xj = U1_X[k][i], J1_X[k][i]
            c = CHAMFER[k] if s > 0 else (U1_X[k][0] - xu) + 2 * HALF + CHAMFER[k] - 2 * HALF * 1.41421356
            pts += [(xu + c, yu + s * HALF), (xu, yu + s * HALF + c)]
            j = abs(xj - xu)
            pts += [(xu, JOG_Y - j / 2), (xj, JOG_Y + j / 2), (xj, -5.0)]
            pre.append(('HDMI_' + k + pol, 'F.Cu', W, page(pts)))

    def gnd(a, b, w=0.3):                                         # pad centre a, via at b
        pre.append(('GND', 'F.Cu', w, page([a, b])))
        vias.append(('GND', page([b])[0], 0.5, 0.3))
    for x in (4.25, 2.75, 1.25, -0.25, -3.25):                    # J1 ground pins: under the shell
        gnd((x, -5.0), (x, -3.4))
    for n in (1, 4, 7, 10, 13, 16, 19, 21, 24):                   # J2 ground pins: under its body
        y = J2Y - (-5.75 + 0.5 * (n - 1))
        gnd((13.85, y), (15.1, y))
    gnd((2.0, U1_PAD_Y), (2.0, -9.3))                             # U1 pin 19, between D1 and D0
    gnd((2.0, -13.76), (2.0, -15.15))                             # U1 pin 6
    gnd((-1.25, U1_PAD_Y), (-1.25, -9.3))                         # U1 pin 14
    gnd((-4.08, -13.9), (-4.95, -13.9), 0.4)                      # C1
    gnd((-1.3, -17.07), (-1.3, -18.0), 0.4)                       # C2
    gnd((-5.27, -8.6), (-6.3, -8.6), 0.4)                         # C3
    gnd((2.55, -18.3), (3.95, -18.3), 0.4)                        # C4
    gnd((-1.2, -21.3), (-2.7, -21.3), 0.4)                        # TP5
    for y in (-21.3, -6.0):                                       # J2 mounting pads
        gnd((17.1, y), (18.8, y), 0.4)
    return pre, vias
