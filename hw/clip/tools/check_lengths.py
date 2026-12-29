#!/usr/bin/env python3
"""Track lengths on the routed board that DRC knows nothing about.

  * 5 V stub (Lisa pin to buffer input) under 15 mm for every signal: docs/DESIGN_PLAN.md section 2, fact 3. FAILS if not.
  * video group: total copper Lisa pin -> header, and its difference from C28OUT in time (150 mm/ns is assumed for a
    track over a plane in FR4). Reported, not judged: the sampling window is +/-10 ns.
  * copper used on the inner layers, which are meant to stay whole planes.

usage: check_lengths.py board.kicad_pcb
"""
import os
import sys
from collections import defaultdict
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..'))
import lisa
import pcbnew

LIMIT = 15.0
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
bad = [x for x in stubs if x[0] >= LIMIT]
print('5 V stubs: longest %s' % ', '.join('%s %.1f mm' % (s, l) for l, s in stubs[:5]))
tot = {s: length['LISA_' + s] + length[s + '_B'] + length[s] for u in ('U1', 'U2') for s in lisa.BUFFERS[u] if s}
ref = tot['C28OUT']
lo, hi = min(tot, key=tot.get), max(tot, key=tot.get)
print('video, Lisa to header: C28OUT %.0f mm, shortest %s %.0f mm (%+.2f ns), longest %s %.0f mm (%+.2f ns)' % (
    ref, lo, tot[lo], (tot[lo] - ref) / 150, hi, tot[hi], (tot[hi] - ref) / 150))
print('signal copper on inner layers: %.0f mm (%s)' % (sum(inner.values()), ', '.join('%s %.1f' % x for x in sorted(inner.items(), key=lambda x: -x[1])[:8]) or 'none'))
print('vias: %d signal, %d plane' % (sum(v for n, v in vias.items() if n not in ('GND', '+3V3')), vias['GND'] + vias['+3V3']))
print('STUB CHECK: %s' % ('PASS, all 54 under %.0f mm' % LIMIT if not bad else 'FAIL ' + ', '.join('%s %.1f mm' % (s, l) for l, s in bad)))
sys.exit(1 if bad else 0)
