"""Footprint placement of the main board: ref -> (x, y, rot, side) in KiCad mm (y down).

at() takes coordinates relative to the centre of Lisa, seen from above, with the rear of the Amiga at the top of the page:
+x is right, +y is towards the keyboard. The left part (socket, buffers) is the stage 0 board's, see hw/clip/placement.py.

  J1        underside, on Lisa
  U1-U4     buffers, 33 ohm arrays beside their outputs. U4 sits lower than on the clip board: the data bundle passes above it
  U5        FPGA, not rotated: Lisa's signals arrive on its left and top sides, SDRAM below, HDMI transmitter to the right
  U7        SDRAM, pins 1-43 towards the FPGA (tracks on top), pins 44-86 reached on the underside
  U8, J3    HDMI transmitter with its TMDS pins facing the FFC connector at the right-hand edge
  rear strip   5 V input, 3.3 V regulator, JTAG
  above U8     1.0 V regulator, close to the FPGA (its supply has only 10 mV of margin)
  front left   audio input, away from the switching regulators
Decoupling for U5, U7 and U8 is on the underside; fanout.py finds the places.
"""
LX, LY = 119.0, 127.0                     # centre of Lisa on the page
OUTLINE_REL = [(-19, -27), (25, -27), (25, -10), (80, -10), (80, 26), (-19, 26)]
OUTLINE = [(LX + x, LY + y) for x, y in OUTLINE_REL]
P = {}


def at(ref, x, y, rot=0, side='F'):
    P[ref] = (round(LX + x, 3), round(LY + y, 3), rot, side)


# ---- buffers: same cell as the clip board
GROUPS = (-4.70, -1.26, 1.26, 4.70)
VCC, OUT_VCC = 2.75, 2.98
OUT_RN, OUT_C, IN_C = 5.95, 5.70, 5.75


def buffer(ref, cx, cy, facing, rn, c, bulk):
    turn = {'S': 0, 'E': 90, 'N': 180}[facing]

    def place(r, along, out, rot):
        x, y = {0: (along, out), 90: (out, -along), 180: (-along, -out)}[turn]
        at(r, cx + x, cy + y, (rot + turn) % 360)
    place(ref, 0, 0, 90)
    for r, g in zip(rn, GROUPS):
        place(r, g, OUT_RN, 270)
    place(c[0], -OUT_VCC, OUT_C, 270)
    place(c[1], OUT_VCC, OUT_C, 270)
    place(c[2], VCC, -IN_C, 90)
    place(c[3], -VCC, -IN_C, 90)
    at(bulk[0], *bulk[1:])


at('J1', 0, 0, 0, 'B')
buffer('U1', -6.2, -8.65, 'N', ['RN1', 'RN2', 'RN3', 'RN4'], ['C1', 'C2', 'C3', 'C4'], ('C5', -3.5, 0.6, 0))
buffer('U2', 6.9, -5.6, 'S', ['RN5', 'RN6', 'RN7', 'RN8'], ['C6', 'C7', 'C8', 'C9'], ('C10', 16.6, -9.6, 90))
buffer('U3', -4.0, 8.9, 'E', ['RN9', 'RN10', 'RN11', 'RN12'], ['C11', 'C12', 'C13', 'C14'], ('C15', -13.0, 18.7, 0))
buffer('U4', 23.8, 17.8, 'E', ['RN13', 'RN14', 'RN15'], ['C16', 'C17', 'C18', 'C19'], ('C20', 14.6, 15.0, 0))

# ---- FPGA, SDRAM, HDMI
FPGA = (46.0, 2.2)
at('U5', *FPGA)
at('U7', 46.0, 18.9, 270)
at('U8', 66.5, 3.3, 90)
at('J3', 76.3, 7.3, 90)
at('R300', 69.3, 11.2, 270)                # R_EXT at pin 14
at('U6', 64.5, 17.75, 0)                   # configuration flash
for i, r in enumerate(('R110', 'R111', 'R109', 'R108', 'C160')):
    at(r, 70.6, 15.6 + 1.15 * i)

# ---- clocks
at('U9', 65.5, 23.5)
at('Y1', 60.1, 23.5, 180)
at('C400', 63.6, 21.2)
at('C401', 67.6, 21.2)
for i, r in enumerate(('R400', 'R401', 'R402')):
    at(r, 70.3, 22.3 + 1.2 * i)

# ---- 5 V input and 3.3 V regulator (rear strip), JTAG
at('J4', 22.8, -24.6)
at('R500', 22.8, -19.3)
at('BL1', 23.3, -16.0, 90)
at('C500', 19.9, -22.4, 90)
at('C502', 17.0, -21.0)
at('R501', 17.4, -26.2)
at('R502', 19.5, -26.2)
at('U11', 15.8, -23.6)
at('L500', 11.2, -23.6, 180)
at('C503', 7.4, -23.6, 90)
at('C504', 5.1, -23.6, 90)
at('J2', -11.0, -21.9, 90)
at('C161', -14.6, -22.0)
at('R112', -14.6, -23.6)

# ---- 1.0 V regulator
at('C506', 56.5, -7.4, 90)
at('C505', 59.55, -7.4, 90)
at('L501', 63.0, -7.75, 180)
at('U12', 67.5, -7.3)
at('C501', 71.6, -6.2)
at('R503', 70.9, -8.9)
at('R504', 73.0, -8.9)
at('R505', 66.6, -4.6)
at('C507', 68.7, -4.6)

# ---- 1.8 V regulator and the HDMI chip's supply filters
at('U13', 61.7, 13.1)
at('C508', 58.75, 13.3, 90)
at('C509', 65.5, 14.05)
at('C510', 65.7, 12.3)
for i, (l, c) in enumerate((('L304', 'C313'), ('L301', 'C301'), ('L302', 'C306'), ('L303', 'C309'))):
    at(l, 57.6, -1.2 + 1.55 * i, 0, 'B')
    at(c, 60.8, -1.2 + 1.55 * i, 0, 'B')

# ---- audio input (front left)
at('J5', -16.5, 23.9, 90)
for r, y, turn in (('C430', 25.0, 180), ('R430', 23.7, 0), ('C431', 22.7, 180), ('C421', 21.5, 180), ('R420', 20.5, 0), ('C420', 19.2, 180)):
    at(r, -8.0, y, turn)
at('U10', -2.5, 22.8, 180)
at('C414', 3.0, 24.9)
at('C415', 6.8, 24.7)
at('C410', 3.4, 23.5)
at('C411', 6.8, 22.6)
at('C412', 3.0, 22.2)
at('C413', 6.8, 20.5)
for i, r in enumerate(('R410', 'R411', 'R412')):
    at(r, -5.0 + 2.1 * i, 19.3)

# ---- LEDs (front, clear of the socket)
for i, (d, r) in enumerate((('D1', 'R510'), ('D5', 'R107'), ('D6', 'R511'), ('D7', 'R512'), ('D8', 'R513'), ('D9', 'R514'))):
    at(d, 15.5, 17.3 + 1.5 * i, 180)
    at(r, 12.9, 17.3 + 1.5 * i)
at('Q1', 9.9, 17.6)

# ---- test points
for i, r in enumerate(('TP502', 'TP503', 'TP504', 'TP505', 'TP506', 'TP507', 'TP401', 'TP508', 'TP509')):
    at(r, 73.6 + 2.6 * (i % 3), 18.9 + 2.7 * (i // 3))
at('TP501', 19.6, -17.6)
at('TP301', 75.8, -5.2)
at('TP120', 78.0, -7.8)
at('TP507', 64.0, -5.3, 0, 'B')          # beside C109: no long branch on the PLL supply
at('TP201', 50.2, 20.5, 0, 'B')           # beside R201: no side branch on the SDRAM clock

# ---- the 1.0 V core supply on In2, cut out of the +3V3 plane: from FB1 along the top of the FPGA, down both sides to its corner
# balls, with a finger to G7 and one to K10. It is open at the bottom, where +3V3 reaches the middle of the FPGA.
CORE_REL = [(57.1, -8.2), (63.9, -8.2), (63.9, -6.4), (58.2, -6.4), (58.2, -4.7), (55.0, -4.7), (55.0, 10.3), (53.6, 10.3), (53.6, 4.85), (47.55, 4.85), (47.55, 3.6),
            (53.6, 3.6), (53.6, -4.7), (44.65, -4.7), (44.65, 0.65), (43.35, 0.65), (43.35, -4.7), (38.4, -4.7), (38.4, 10.3), (37.0, 10.3),
            (37.0, -5.9), (57.1, -5.9)]
CORE_FINGERS = [(43.2, -4.7, 44.8, 0.9), (47.3, 3.3, 53.6, 5.1)]          # 1 mm wide: no other via in them
CORE_AREA = [(LX + x, LY + y) for x, y in CORE_REL]

# ---- +5 V on In3 as well: from the input round the 3.3 V regulator; along the rear edge to the 1.0 V regulator and down the right
# side to the FFC connector; along the left and front edges to the audio input
REL_5V = [(-18.6, -26.6), (24.6, -26.6), (24.6, -9.6), (78.4, -9.6), (78.4, 12.9), (75.0, 12.9), (75.0, 18.6), (73.0, 18.6), (73.0, 11.6),
          (76.9, 11.6), (76.9, -8.4), (71.6, -8.4), (71.6, -5.0), (67.2, -5.0), (67.2, -8.4), (22.6, -8.4), (22.6, -16.0), (13.4, -16.0),
          (13.4, -25.6), (-17.6, -25.6), (-17.6, 24.5), (-0.6, 24.5), (-0.6, 22.0), (7.0, 22.0), (7.0, 25.6), (-18.6, 25.6)]
AREA_5V = [(LX + x, LY + y) for x, y in REL_5V]

at('TP506', 57.3, 10.3, 0, 'B')        # core supply, from the FPGA's corner ball T16

# ---- underside, near the pins they serve (fanout.py adds the decoupling capacitors)
at('FB1', 57.4, -7.4, 0, 'B')
at('C107', 61.2, -7.4, 0, 'B')
at('C109', 61.2, -5.6, 0, 'B')
at('C108', 65.2, -7.4, 0, 'B')
at('FB2', 57.4, -5.6, 0, 'B')
at('R102', 55.7, -4.1, 0, 'B')           # beside the balls they pull: B16, C15, M16
at('R103', 55.7, -2.9, 0, 'B')
at('R101', 55.6, 6.4, 270, 'B')
at('R104', 52.5, -8.4, 0, 'B')
at('R105', 54.6, -8.4, 0, 'B')
at('R106', 50.0, -8.4, 0, 'B')
at('R201', 48.0, 20.0, 270, 'B')
at('R301', 75.2, -1.0, 0, 'B')
at('R302', 75.2, 0.2, 0, 'B')
at('R304', 75.2, 1.4, 0, 'B')
at('R305', 75.2, 2.6, 0, 'B')
at('R303', 74.4, 11.6, 0, 'B')
at('R306', 71.6, -4.0)
at('R307', 74.0, -3.0)
