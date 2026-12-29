#!/usr/bin/env python3
"""Create the UNROUTED board from the netlist and placement.py:  build_pcb.py [out.kicad_pcb]

Default output build/placed.kicad_pcb. It writes a fresh board every time: never point it at clip.kicad_pcb once that
is routed. F.Cu and B.Cu signals, In1.Cu GND plane, In2.Cu +3V3 plane.
"""
import os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.environ.get('PCBTOOLS', os.path.join(HERE, '..', '..', '..', 'kicad-scripted-pcb', 'tools')))
import boardgen
import buses
import power_vias
from placement import P, OUTLINE

I = 0.4                                   # plane pull-back from the board edge
x0, x1, x2 = OUTLINE[0][0], OUTLINE[1][0], OUTLINE[3][0]
y0, y1, y2 = OUTLINE[0][1], OUTLINE[2][1], OUTLINE[4][1]
PLANE = [(x0 + I, y0 + I), (x1 - I, y0 + I), (x1 - I, y1 + I), (x2 - I, y1 + I), (x2 - I, y2 - I), (x0 + I, y2 - I)]
out = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, 'build', 'placed.kicad_pcb')
ARGS = dict(netlist=os.path.join(HERE, 'build', 'clip.net'),
            template=os.path.join(HERE, 'board_template.kicad_pcb'),
            placement=P, outline=OUTLINE,
            planes=[('In1.Cu', 'GND', dict(polygon=PLANE)), ('In2.Cu', '+3V3', dict(polygon=PLANE))],
            footprint_dirs={'clip': os.path.join(HERE, 'lib', 'clip.pretty')})
boardgen.build(out=out, quiet=True, **ARGS)                 # first pass: where the pads are
prewire, previas = power_vias.plan(out)
boardgen.build(out=out, prewire=prewire + buses.plan(out), previas=previas, **ARGS)

# The socket must meet Lisa: pad n over pin n, pin 1 towards the keyboard (+y), numbers anticlockwise from above.
import pcbnew
b = pcbnew.LoadBoard(out)
j1 = b.FindFootprintByReference('J1')
assert j1.GetLayer() == pcbnew.B_Cu, 'J1 must be on the underside'
from placement import LX, LY
pos = {p.GetNumber(): (pcbnew.ToMM(p.GetPosition().x) - LX, pcbnew.ToMM(p.GetPosition().y) - LY) for p in j1.Pads()}
want = {}
for i in range(-10, 11):
    want[str((i) % 84 + 1)] = ('front', 1.27 * i)                # 75..84, 1..11: along the front, left to right
    want[str(22 + i)] = ('right', -1.27 * i)                     # 12..32: right side, front to rear
    want[str(43 + i)] = ('rear', -1.27 * i)                      # 33..53: rear side, right to left
    want[str(64 + i)] = ('left', 1.27 * i)                       # 54..74: left side, rear to front
for n, (side, along) in want.items():
    x, y = pos[n]
    got = {'front': (y > 13, x), 'rear': (y < -13, x), 'right': (x > 13, y), 'left': (x < -13, y)}[side]
    if not got[0] or abs(got[1] - along) > 0.01:
        os.remove(out)
        raise SystemExit('J1 pad %s is at (%.2f, %.2f), expected %s %.2f: socket orientation is wrong' % (n, x, y, side, along))
print('socket orientation: 84 of 84 pads over the Lisa pin of the same number, pin 1 towards the keyboard')
