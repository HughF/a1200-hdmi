#!/usr/bin/env python3
"""Board markings:  silk.py in.kicad_pcb out.kicad_pcb   (after tools/silk_refs.py, once per routed board)

Prints the signal name beside every header pin, names the test points and the 5 V header, and marks which side faces the
keyboard. Names come from the board's own nets, so they cannot disagree with the copper.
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


for ref, title in (('J2', 'J2 VIDEO'), ('J3', 'J3 BUS')):
    f = b.FindFootprintByReference(ref)
    f.Reference().SetVisible(False)
    for p in f.Pads():
        n = p.GetNetname().split('/')[-1].rstrip('_').replace('C28OUT', 'C28').replace('GND', 'G')
        x, y = tomm(p.GetPosition().x), tomm(p.GetPosition().y)
        rear = int(p.GetNumber()) % 2 == 0
        if ref == 'J2' and p.GetNumber() == '1':                 # U4 is in the way below this pin: name it on its left
            text(n, x - 1.6, y, just=1)
            continue
        text(n, x, y - 1.55 if rear else y + 1.55, 90, just=-1 if rear else 1)
    x0 = tomm(f.Pads()[0].GetPosition().x)
    y0 = tomm(f.Pads()[0].GetPosition().y)
    if ref == 'J2':
        text(title, x0 - 5.5, y0 - 5.6, 0, 1.0)
    else:
        text(title, x0 - 2.7, y0 - 1.27, 90, 1.0)
for ref, name in (('TP1', '+5V'), ('TP2', '+3V3'), ('TP3', 'GND'), ('TP4', 'C28')):
    f = b.FindFootprintByReference(ref)
    f.Reference().SetVisible(False)
    f.SetExcludedFromBOM(False)                              # as in the schematic; jlc_export.py leaves test points out
    text(name, tomm(f.GetPosition().x), tomm(f.GetPosition().y) - 1.6)
f = b.FindFootprintByReference('J4')
for p, n in zip(f.Pads(), ('+5V', 'GND')):
    text(n, tomm(p.GetPosition().x) - 1.8, tomm(p.GetPosition().y), just=1)
text('REAR OF AMIGA', LX, LY - 25.3, size=1.2)
text('KEYBOARD SIDE', LX, LY + 24.6, size=1.2)
text('A1200 HDMI STAGE 0 CLIP  REV A', LX - 3.5, LY - 22.8, size=1.0)
text('PIN 1', LX, LY + 19.8, size=1.0, layer=pcbnew.B_SilkS)
text('SOCKET THIS SIDE', LX, LY + 22.4, size=1.2, layer=pcbnew.B_SilkS)
pcbnew.ZONE_FILLER(b).Fill(b.Zones())
pcbnew.SaveBoard(sys.argv[2], b, True)
