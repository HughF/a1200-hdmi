#!/usr/bin/env python3
"""Board markings:  silk.py in.kicad_pcb out.kicad_pcb   (after tools/silk_refs.py, once per routed board)"""
import sys
import pcbnew
from placement import JX, JY

mm, tomm = pcbnew.FromMM, pcbnew.ToMM
b = pcbnew.LoadBoard(sys.argv[1])


def text(s, x, y, rot=0, size=0.8, layer=pcbnew.F_SilkS):
    t = pcbnew.PCB_TEXT(b)
    t.SetText(s)
    t.SetLayer(layer)
    t.SetTextSize(pcbnew.VECTOR2I(mm(size), mm(size)))
    t.SetTextThickness(mm(0.12 if size < 1 else 0.15))
    t.SetTextAngleDegrees(rot)
    t.SetMirrored(layer == pcbnew.B_SilkS)
    t.SetPosition(pcbnew.VECTOR2I(mm(JX + x), mm(JY + y)))
    b.Add(t)


for ref, name in (('TP1', '5V'), ('TP2', '3V3'), ('TP3', 'H5V'), ('TP4', 'HPD'), ('TP5', 'GND')):
    f = b.FindFootprintByReference(ref)
    f.Reference().SetVisible(False)
    f.SetExcludedFromBOM(False)                              # as in the schematic; jlc_export.py leaves test points out
    text(name, tomm(f.GetPosition().x) - JX, tomm(f.GetPosition().y) - JY + (1.4 if ref != 'TP3' else 1.5))
for ref, x, y in (('U1', 6.2, -14.7), ('C4', -0.8, -18.6), ('C1', -4.6, -14.9)):
    r = b.FindFootprintByReference(ref).Reference()
    r.SetVisible(True)
    r.SetPosition(pcbnew.VECTOR2I(mm(JX + x), mm(JY + y)))
for i in range(1, 5):                                        # the chokes sit under the links that are fitted instead
    b.FindFootprintByReference('L%d' % i).Reference().SetVisible(False)
text('A1200 HDMI SOCKET  REV A', 5.5, -13.0, size=1.2, layer=pcbnew.B_SilkS)
text('R1-R8 FITTED: NO CHOKES', 5.5, -10.9, size=0.8, layer=pcbnew.B_SilkS)
text('TO MAIN BOARD J3', 14.0, -6.0, size=0.8, layer=pcbnew.B_SilkS)
text('REAR OF AMIGA', 0, 2.6, size=0.8, layer=pcbnew.B_SilkS)
pcbnew.ZONE_FILLER(b).Fill(b.Zones())
pcbnew.SaveBoard(sys.argv[2], b, True)
