"""Footprint placement of the stage 0 clip board: ref -> (x, y, rot, side) in KiCad mm (y down).

at() takes coordinates relative to the centre of Lisa, seen from above, with the rear of the Amiga at the top of
the page: +x is right, +y is towards the keyboard. Lisa pin 1 is at the centre of the side facing the keyboard.

Outline: the shape Indivision AGA MK3 has already proved in the A1200 (docs/DESIGN_PLAN.md section 6), so that a
closed-case trial of this board also answers for the main board.

Placed by function:
  J1       underside, on Lisa. Its pads are surface-mount and on B.Cu only, so the top above it is free.
  U1       on top at the rear left (red, green high, clock): outputs leave over the empty rear edge and run round to
           the rear row of J2; inputs pass under the chip on B.Cu. Facing the middle instead, the outputs and the
           D27-D31 stubs block each other
  U2       on top inside the pad ring (blue, green low): inputs to the rear, outputs to the middle, front row of J2
  U3       on top inside the pad ring, inputs to the left side of Lisa (D16-D31)
  U4       just right of the ring, inputs to the right side of Lisa (RGA, CCK, CAS_, RST_)
  RN*      33 ohm arrays 1.3 mm from the output pins, one per group of four channels
  C*       one 100 nF 0402 against each VCC pin, 10 uF per buffer nearby
  J2, J3   right-hand part, video to the rear, bus to the front; regulator, LED, 5 V header between them
"""
LX, LY = 119.0, 127.0                     # centre of Lisa on the page
OUTLINE_REL = [(-19, -27), (25, -27), (25, -10), (80, -10), (80, 26), (-19, 26)]
OUTLINE = [(LX + x, LY + y) for x, y in OUTLINE_REL]
P = {}


def at(ref, x, y, rot=0, side='F'):
    P[ref] = (round(LX + x, 3), round(LY + y, 3), rot, side)


GROUPS = (-4.70, -1.26, 1.26, 4.70)        # centre of each 4-channel group along the package; the outer two are
VCC = 2.75                                 # moved out so a 0402 fits between arrays at the VCC pins (at OUT_VCC)
OUT_VCC = 2.98
OUT_RN, OUT_C, IN_C = 5.95, 5.70, 5.75      # distance from the buffer's centre line: arrays, output-side and input-side caps


def buffer(ref, cx, cy, facing, rn, c, bulk):
    """facing: the side the OUTPUTS look to: 'S' (keyboard), 'N' (rear) or 'E'. rn: the arrays in channel order.
    c: the capacitors for VCC pins 7, 18 (output side) and 31, 42 (input side)."""
    turn = {'S': 0, 'E': 90, 'N': 180}[facing]                   # everything below is written for 'S' and turned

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


at('J1', 0, 0, 0, 'B')                   # build_pcb.py checks that pin 1 ends up towards the keyboard
buffer('U1', -6.2, -8.65, 'N', ['RN1', 'RN2', 'RN3', 'RN4'], ['C1', 'C2', 'C3', 'C4'], ('C5', -3.5, 0.6, 0))
buffer('U2', 6.9, -5.6, 'S', ['RN5', 'RN6', 'RN7', 'RN8'], ['C6', 'C7', 'C8', 'C9'], ('C10', 13.0, -25.2, 0))
buffer('U3', -4.0, 8.9, 'E', ['RN9', 'RN10', 'RN11', 'RN12'], ['C11', 'C12', 'C13', 'C14'], ('C15', -4.0, 18.5, 0))
buffer('U4', 25.590, 9.0, 'E', ['RN13', 'RN14', 'RN15'], ['C16', 'C17', 'C18', 'C19'], ('C20', 38.8, 6.6, 0))

# headers: pin 1 at the Lisa end, odd pins in the front row
at('J2', 29.5, -2.10, 90)
at('J3', 29.5, 20.00, 90)

# clock test point where the clock track passes, with its own ground
at('TP4', 16.7, -11.0)
at('TP3', 16.7, -7.6)

# 5 V in, regulator, LED
at('J4', 76.5, 6.0, 0)
at('C21', 66.0, 6.6, 90)
at('U5', 62.0, 6.6, 180)
at('C22', 58.0, 6.6, 90)
at('TP1', 71.0, 6.6)
at('TP2', 53.5, 6.6)
at('R55', 48.5, 6.6)
at('D1', 44.5, 6.6, 0)
