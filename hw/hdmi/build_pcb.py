#!/usr/bin/env python3
"""Create the UNROUTED board from the netlist, placement.py and pairs.py:  build_pcb.py [out.kicad_pcb]

Default output build/placed.kicad_pcb. It writes a fresh board every time: never point it at hdmi.kicad_pcb once that is
routed. F.Cu signals over a GND plane on In1.Cu; In2.Cu is GND too, B.Cu has the slow signals and a GND pour.
"""
import os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.environ.get('PCBTOOLS', os.path.join(HERE, '..', '..', '..', 'kicad-scripted-pcb', 'tools')))
import pcbnew
import boardgen
import pairs
from placement import P, OUTLINE, HOLES, JX, JY

out = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, 'build', 'placed.kicad_pcb')
prewire, previas = pairs.plan()
boardgen.build(netlist=os.path.join(HERE, 'build', 'hdmi.net'), template=os.path.join(HERE, 'board_template.kicad_pcb'), out=out,
               placement=P, outline=OUTLINE, prewire=prewire, previas=previas, margin=0.4,
               planes=[('In1.Cu', 'GND', dict(name='GND1')), ('In2.Cu', 'GND', dict(name='GND2')), ('B.Cu', 'GND', dict(name='GND3'))],
               footprint_dirs={'hdmi': os.path.join(HERE, 'lib', 'hdmi.pretty')})
b = pcbnew.LoadBoard(out)
mm = pcbnew.FromMM
for x, y, d in HOLES:
    s = pcbnew.PCB_SHAPE(b)
    s.SetShape(pcbnew.SHAPE_T_CIRCLE)
    s.SetLayer(pcbnew.Edge_Cuts)
    s.SetWidth(mm(0.1))
    s.SetCenter(pcbnew.VECTOR2I(mm(JX + x), mm(JY + y)))
    s.SetEnd(pcbnew.VECTOR2I(mm(JX + x + d / 2), mm(JY + y)))
    b.Add(s)
# every scripted track must meet pads of its own net at both ends
pads = [p for f in b.GetFootprints() for p in f.Pads()]
bad = 0
for net, layer, w, pts in prewire:
    for x, y in (pts[0], pts[-1]):
        hit = [p for p in pads if p.HitTest(pcbnew.VECTOR2I(mm(x), mm(y)))]
        if not hit and not any(v[1] == (x, y) for v in previas) or any(p.GetNetname().split('/')[-1] != net for p in hit):
            print('%s end at %.2f, %.2f: %s' % (net, x - JX, y - JY, [p.GetNetname() for p in hit]))
            bad += 1
pcbnew.SaveBoard(out, b, True)
if bad:
    raise SystemExit('%d scripted track ends are on the wrong pad' % bad)
print('placed: %d scripted tracks, every end on a pad of its own net' % len(prewire))
