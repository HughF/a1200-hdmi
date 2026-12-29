#!/usr/bin/env python3
"""Bill of materials from the exported netlist.

usage: make_bom.py build/main.net bom/main_bom.csv [jlc.csv]

Writes the full BOM (one line per distinct part: value, footprint, MPN, LCSC number) and the JLCPCB-format BOM (fitted JLC lines only; DNP, hand-fitted and pads are left out)
(Comment, Designator, Footprint, LCSC Part #) next to it.  Prints a summary: parts without an LCSC number (listed
BLANK - they are looked up or fitted by hand), parts not fitted (DNP), hand-fitted parts.
Assembly column:  JLC = fitted by the assembler; DNP = not fitted; HAND = bought and fitted by hand (the description says
so); PAD = test point / pad (no part).
"""
import csv
import os
import re
import sys
from collections import OrderedDict

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from netlist import Netlist   # noqa: E402


def refkey(r):
    m = re.match(r'([A-Z]+)(\d+)', r)
    return (m.group(1), int(m.group(2))) if m else (r, 0)


def classify(ref, c):
    lcsc = c['fields'].get('LCSC', '').strip()
    d = c['desc'].lower()
    if c['dnp']:
        return 'DNP'
    if ref.startswith('TP'):
        return 'PAD'
    if 'hand' in d and ('fitted' in d or 'bought' in d):
        return 'HAND'
    if not lcsc:
        return 'HAND'
    return 'JLC'


def main():
    nl = Netlist(sys.argv[1])
    out = sys.argv[2]
    jlc = sys.argv[3] if len(sys.argv) > 3 else os.path.splitext(out)[0] + '_jlc.csv'
    groups = OrderedDict()
    for ref in sorted(nl.comp, key=refkey):
        c = nl.comp[ref]
        f = c['fields']
        asm = classify(ref, c)
        if asm == 'PAD':
            key = (asm, 'test point', c['footprint'], '', '', '')
        else:
            key = (asm, c['value'], c['footprint'], f.get('MPN', ''), f.get('LCSC', ''), f.get('Manufacturer', ''))
        groups.setdefault(key, []).append(ref)
    os.makedirs(os.path.dirname(os.path.abspath(out)), exist_ok=True)
    rows = []
    for (asm, value, fp, mpn, lcsc, mfr), refs in groups.items():
        desc = nl.comp[refs[0]]['desc']
        if asm == 'PAD':
            desc = 'test point pad, 1.5 mm, copper only (no part)'
        elif len(refs) > 1:
            m = re.findall(r'\(([^()]*LCSC[^()]*)\)', desc)
            if m and len(m[-1]) > 12:
                desc = m[-1]
        rows.append(dict(Assembly=asm, Quantity=len(refs), Designator=','.join(refs), Value=value, Footprint=fp,
                         Manufacturer=mfr, MPN=mpn, LCSC=lcsc, Description=desc))
    order = {'JLC': 0, 'HAND': 1, 'DNP': 2, 'PAD': 3}
    rows.sort(key=lambda r: (order[r['Assembly']], refkey(r['Designator'].split(',')[0])))
    with open(out, 'w', newline='') as fh:
        w = csv.DictWriter(fh, fieldnames=['Assembly', 'Quantity', 'Designator', 'Value', 'Footprint', 'Manufacturer', 'MPN', 'LCSC', 'Description'])
        w.writeheader()
        w.writerows(rows)
    with open(jlc, 'w', newline='') as fh:
        w = csv.writer(fh)
        w.writerow(['Comment', 'Designator', 'Footprint', 'LCSC Part #'])
        for r in rows:
            if r['Assembly'] == 'JLC' and r['LCSC']:
                w.writerow([r['Value'], r['Designator'], r['Footprint'].split(':')[-1], r['LCSC']])
    n = sum(r['Quantity'] for r in rows)
    print('BOM: %d lines, %d parts -> %s (+ %s)' % (len(rows), n, out, jlc))
    for asm in ('JLC', 'HAND', 'DNP', 'PAD'):
        sel = [r for r in rows if r['Assembly'] == asm]
        print('  %-4s %3d lines, %3d parts' % (asm, len(sel), sum(r['Quantity'] for r in sel)))
    blank = [r for r in rows if not r['LCSC'] and r['Assembly'] in ('JLC', 'HAND', 'DNP')]
    print('  BLANK LCSC (not test points): %s' % (', '.join('%s (%s)' % (r['Designator'], r['Value']) for r in blank) or 'none'))
    print('  HAND-fitted: %s' % (', '.join('%s %s' % (r['Designator'], r['Value']) for r in rows if r['Assembly'] == 'HAND') or 'none'))
    print('  DNP: %s' % (', '.join('%s %s' % (r['Designator'], r['Value']) for r in rows if r['Assembly'] == 'DNP') or 'none'))
    # the LCSC number must also be unique per MPN
    seen = {}
    bad = 0
    for r in rows:
        if r['LCSC']:
            seen.setdefault(r['LCSC'], set()).add(r['MPN'])
    for k, v in seen.items():
        if len(v) > 1:
            print('  WARNING: LCSC %s used for different MPNs %s' % (k, sorted(v)))
            bad += 1
    return 1 if bad else 0


if __name__ == '__main__':
    sys.exit(main())
