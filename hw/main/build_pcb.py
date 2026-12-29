#!/usr/bin/env python3
"""Create the unrouted main board (netlist + placement -> build/placed.kicad_pcb). Never writes main.kicad_pcb."""
import os, sys, time
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.environ.get('PCBTOOLS', os.path.join(HERE, '..', '..', '..', 'kicad-scripted-pcb', 'tools')))
import boardgen
import fanout
from placement import P, OUTLINE, CORE_AREA, AREA_5V
out = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, 'build', 'placed.kicad_pcb')
I = 0.4
x0, x1, x2 = OUTLINE[0][0], OUTLINE[1][0], OUTLINE[3][0]
y0, y1, y2 = OUTLINE[0][1], OUTLINE[2][1], OUTLINE[4][1]
PLANE = [(x0 + I, y0 + I), (x1 - I, y0 + I), (x1 - I, y1 + I), (x2 - I, y1 + I), (x2 - I, y2 - I), (x0 + I, y2 - I)]
SUPPLY = 'In3.Cu'                                                 # six layers: signal, GND, signal, supplies, GND, signal
ARGS = dict(netlist=os.path.join(HERE, 'build', 'main.net'), template=os.path.join(HERE, 'board_template6.kicad_pcb'), out=out,
            outline=OUTLINE,
            planes=[('In1.Cu', 'GND', dict(polygon=PLANE, clearance=0.15, min_width=0.15)),     # 0.2 mm of copper left between ball vias
                    (SUPPLY, '+3V3', dict(polygon=PLANE, clearance=0.15, min_width=0.15)),
                    (SUPPLY, 'VCC_CORE', dict(polygon=CORE_AREA, clearance=0.15, min_width=0.15, priority=5, solid=True)),
                    (SUPPLY, '+5V', dict(polygon=AREA_5V, clearance=0.15, min_width=0.15, priority=6)),
                    ('In4.Cu', 'GND', dict(polygon=PLANE, clearance=0.15, min_width=0.15))],
            footprint_dirs={'main': os.path.join(HERE, 'lib', 'main.pretty')}, quiet=True)
T = time.time()
boardgen.build(placement=P, **ARGS)                              # where the pads are
print('%.0f s: parts placed' % (time.time() - T), flush=True)
P2 = dict(P, **fanout.place_caps(out))
boardgen.build(placement=P2, **ARGS)                             # with the decoupling
print('%.0f s: decoupling placed' % (time.time() - T), flush=True)
wires, vias = fanout.plan(out)
print('%.0f s: vias planned' % (time.time() - T), flush=True)
ARGS['quiet'] = False
boardgen.build(placement=P2, prewire=wires, previas=vias, **ARGS)
