"""Footprint placement of the HDMI socket board: ref -> (x, y, rot, side) in KiCad mm (y down).

at() takes coordinates relative to the HDMI socket J1, seen from above, with the rear of the Amiga at the BOTTOM of the
page: the socket looks out of the rear, the FFC leaves to the right (towards the left-hand side of the machine).

The TMDS pairs run straight from the FFC connector J2, through the links and the pads of U1, to J1: no vias, no crossing.
R1-R8 (fitted) lie under the choke footprints L1-L4 (not fitted) and share their pads. L1/L3 and L2/L4 are staggered so
that each pair passes between the links of its neighbours.
"""
JX, JY = 120.0, 130.0                     # HDMI socket on the page
OUTLINE_REL = [(-10, -23), (21, -23), (21, 3.5), (-10, 3.5)]
OUTLINE = [(JX + x, JY + y) for x, y in OUTLINE_REL]
HOLES = [(-6.5, -19.3, 3.2), (17.0, -0.5, 3.2)]          # M3 mounting holes: x, y, diameter
P = {}


def at(ref, x, y, rot=0, side='F'):
    P[ref] = (round(JX + x, 3), round(JY + y, 3), rot, side)


at('J1', 0, 0)
U1X, U1Y = 1.67, -10.9
at('U1', U1X, U1Y, 270)                   # TMDS pads in one row facing J1, almost in line with its pins
J2X, J2Y = 15.7, -13.75
at('J2', J2X, J2Y, 90)
LINKS = {'D2': (11.0, 'L1', 'R1', 'R2'), 'D1': (8.2, 'L2', 'R3', 'R4'), 'D0': (11.0, 'L3', 'R5', 'R6'), 'CK': (8.2, 'L4', 'R7', 'R8')}
LINK_Y = {'D2': -8.75, 'D1': -10.25, 'D0': -11.75, 'CK': -13.25}      # centre of the pair at J2 and at the links
LINK_OFF = 0.50                           # P link this far below the centre, N link above
for pair, (x, l, rp, rn) in LINKS.items():
    at(l, x, LINK_Y[pair])
    at(rp, x, LINK_Y[pair] + LINK_OFF)
    at(rn, x, LINK_Y[pair] - LINK_OFF)

at('C1', -3.6, -13.9, 180)                # +3V3, beside U1 pin 12
at('C2', -1.3, -16.3, 90)                 # +5V, behind U1 pin 11
at('C3', -4.5, -8.6, 180)                 # HDMI_5V, beside U1 pin 13
at('C4', 1.6, -18.3, 0)                   # +5V bulk
at('TP1', 5.2, -21.3)
at('TP2', 8.4, -21.3)
at('TP3', -8.0, -11.5)
at('TP4', 2.0, -21.3)
at('TP5', -1.2, -21.3)
