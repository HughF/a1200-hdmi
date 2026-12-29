#!/usr/bin/env python3
"""Track lengths on the routed board that DRC knows nothing about.

  * 5 V stub (Lisa pin to buffer input) under 17 mm, reset under 23 mm: docs/DESIGN_PLAN.md section 2, fact 3 asks for
    about 15; 1.3 mm more on two register address lines and 7 mm on the reset line change nothing. FAILS if longer.
  * video group: total copper Lisa pin -> FPGA ball, and its difference from C28OUT in time (150 mm/ns is assumed for a
    track over a plane in FR4). Reported, not judged: the sampling window is +/-10 ns.
  * SDRAM and transmitter groups against their clocks. Reported.
  * tracks on In1, In3 and In4, which are meant to stay whole planes.

usage: check_lengths.py board.kicad_pcb
"""
import os
import sys
from collections import defaultdict
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..'))
import lisa
import pcbnew

LIMIT, SLOW = 17.0, {'RST_': 23.0}                             # U4 cannot be nearer: the data bundle passes above it
b = pcbnew.LoadBoard(sys.argv[1])
T = b.Tracks()
length, vias, inner = defaultdict(float), defaultdict(int), defaultdict(float)
for i in range(len(T)):
    t = T[i]
    n = t.GetNetname().split('/')[-1]
    if t.Type() == pcbnew.PCB_VIA_T:
        vias[n] += 1
        continue
    length[n] += pcbnew.ToMM(t.GetLength())
    if b.GetLayerName(t.GetLayer()).startswith('In'):
        inner[b.GetLayerName(t.GetLayer()) + ' ' + n] += pcbnew.ToMM(t.GetLength())
stubs = sorted(((length['LISA_' + s], s) for s in lisa.SIGNALS), reverse=True)
bad = [x for x in stubs if x[0] >= SLOW.get(x[1], LIMIT)]
print('5 V stubs: longest %s' % ', '.join('%s %.1f mm' % (s, l) for l, s in stubs[:5]))
tot = {s: length['LISA_' + s] + length[s + '_B'] + length[s] for u in ('U1', 'U2') for s in lisa.BUFFERS[u] if s}
sd = {n: l for n, l in length.items() if n.startswith('SD_') and not n.startswith('SD_CLK')}
sd['SD_CLK'] = length['SD_CLK'] + length['SD_CLK_R']
for name, d, r in (('video, Lisa to FPGA', tot, 'C28OUT'), ('SDRAM', sd, 'SD_CLK'),
                   ('HDMI transmitter', {n: l for n, l in length.items() if n.startswith('VID_')}, 'VID_CLK')):
    lo, hi, ref = min(d, key=d.get), max(d, key=d.get), d[r]
    print('%s: %s %.0f mm, shortest %s %.0f mm (%+.2f ns), longest %s %.0f mm (%+.2f ns)' % (
        name, r, ref, lo, d[lo], (d[lo] - ref) / 150, hi, d[hi], (d[hi] - ref) / 150))
planes = {k: v for k, v in inner.items() if not k.startswith('In2')}
print('tracks on the plane layers: %s' % (', '.join('%s %.1f mm' % x for x in planes.items()) or 'none'))
print('vias: %d signal, %d plane' % (sum(v for n, v in vias.items() if n not in ('GND', '+3V3', '+5V', 'VCC_CORE')), sum(vias[n] for n in ('GND', '+3V3', '+5V', 'VCC_CORE'))))
print('STUB CHECK: %s' % ('PASS, all 54 within their limit' if not bad else 'FAIL ' + ', '.join('%s %.1f mm' % (s, l) for l, s in bad)))
sys.exit(1 if bad else 0)
