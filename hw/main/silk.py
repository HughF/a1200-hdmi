#!/usr/bin/env python3
"""Board markings:  silk.py in.kicad_pcb out.kicad_pcb   (after tools/silk_refs.py, once per routed board)

Names the header pins, test points and LEDs, and marks the side that faces the rear.
"""
import sys
import pcbnew
from placement import LX, LY

mm, tomm = pcbnew.FromMM, pcbnew.ToMM
b = pcbnew.LoadBoard(sys.argv[1])


def text(s, x, y, rot=0, size=0.8, layer=pcbnew.F_SilkS, just=0):
    t = pcbnew.PCB_TEXT(b)
    t.SetText(s)
    t.SetLayer(layer)
    t.SetTextSize(pcbnew.VECTOR2I(mm(size), mm(size)))
    t.SetTextThickness(mm(0.12 if size < 1 else 0.15))
    t.SetHorizJustify({-1: pcbnew.GR_TEXT_H_ALIGN_LEFT, 0: pcbnew.GR_TEXT_H_ALIGN_CENTER, 1: pcbnew.GR_TEXT_H_ALIGN_RIGHT}[just])
    t.SetTextAngleDegrees(rot)
    t.SetMirrored(layer == pcbnew.B_SilkS)
    t.SetPosition(pcbnew.VECTOR2I(mm(x), mm(y)))
    b.Add(t)


f = b.FindFootprintByReference('J2')                             # JTAG: names above the rear row and below the front row
f.Reference().SetVisible(False)
for p in f.Pads():
    n = p.GetNetname().split('/')[-1].replace('JTAG_', '').replace('GND', 'G').replace('+3V3', '3V3')
    if n.startswith('unconnected'):
        continue
    x, y = tomm(p.GetPosition().x), tomm(p.GetPosition().y)
    rear = int(p.GetNumber()) % 2 == 0
    text(n, x, y - 1.3 if rear else y + 1.5, size=0.8)
text('JTAG', LX + 2.7, LY - 24.4, size=1.0)
for ref, names in (('J4', ('5V', 'G')), ('J5', ('L', 'G', 'R'))):
    f = b.FindFootprintByReference(ref)
    f.Reference().SetVisible(False)
    for p, n in zip(f.Pads(), names):
        x, y = tomm(p.GetPosition().x), tomm(p.GetPosition().y)
        if ref == 'J4':
            text(n, x - 1.0, y, size=0.7, just=1)
        else:
            text(n, x, y - 1.5)
text('AUDIO IN', LX - 13.9, LY + 21.0)
for ref, name in (('TP501', '5V LISA'), ('TP502', '5V'), ('TP503', '3V3'), ('TP504', '1V0'), ('TP505', '1V8'), ('TP508', 'GND'),
                  ('TP401', 'CLK'), ('TP509', 'GND'), ('TP301', 'HPD'), ('TP120', 'RECFG')):
    f = b.FindFootprintByReference(ref)
    f.Reference().SetVisible(False)
    f.SetExcludedFromBOM(False)                              # as in the schematic; jlc_export.py leaves test points out
    text(name, tomm(f.GetPosition().x), tomm(f.GetPosition().y) - 1.3, size=0.8)
for ref, name in (('TP201', 'SDCLK'), ('TP506', 'CORE'), ('TP507', 'PLL')):      # on the underside
    f = b.FindFootprintByReference(ref)
    f.Reference().SetVisible(False)
    f.SetExcludedFromBOM(False)
    text(name, tomm(f.GetPosition().x), tomm(f.GetPosition().y) - 1.3, size=0.8, layer=pcbnew.B_SilkS)
for ref, name in (('D1', 'PWR'), ('D5', 'CFG'), ('D6', '0'), ('D7', '1'), ('D8', '2'), ('D9', '3')):
    f = b.FindFootprintByReference(ref)
    f.Reference().SetVisible(False)
    text(name, tomm(f.GetPosition().x) + 1.9, tomm(f.GetPosition().y), just=-1)
text('REAR OF AMIGA', LX + 36, LY - 8.9, size=1.0)
text('A1200 HDMI', LX + 29.5, LY - 1.5, size=1.2)
text('MAIN BOARD  REV A', LX + 29.5, LY + 0.5, size=1.0)
text('PIN 1', LX, LY + 19.8, size=1.0, layer=pcbnew.B_SilkS)
text('LISA SOCKET THIS SIDE', LX, LY + 22.4, size=1.2, layer=pcbnew.B_SilkS)
pcbnew.ZONE_FILLER(b).Fill(b.Zones())
pcbnew.SaveBoard(sys.argv[2], b, True)
