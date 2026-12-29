#!/usr/bin/env python3
"""Compare lisa.py (the Lisa pin table and the buffer grouping the schematic is built from) with the project's
documents: docs/PINOUT.md ("Clip board grouping" table; "Lisa socket taps": not-tapped list, power pins, socket sides) and
docs/DESIGN_PLAN.md section 2 (signal -> pin table). Prints every disagreement; exit status 1 if any.

The socket-side partition in PINOUT.md ("spec figure: pins 11-31, 32-52, 53-73, 74-84 with 1-10") is compared with
the sides of KiCad's stock PLCC-84 chip footprint (pin 1 at the centre of a side): a difference there is reported
as NOTE, not as an error, because it does not change any pin NUMBER.

usage: check_pinout.py [docs-dir]      (default ../../docs relative to hw/clip)
"""
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, '..'))
sys.path.insert(0, HERE)
import lisa            # noqa: E402
from sexp import parse, find   # noqa: E402

DOCS = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, '..', '..', '..', 'docs')
CHIP = os.path.expanduser('~/.local/share/kicad/8.0/footprints/kicad-footprints/Package_LCC.pretty/'
                          'PLCC-84_29.3x29.3mm_P1.27mm.kicad_mod')
errors = []
notes = []


def expand(name):
    """'R0-7' -> R0..R7, 'RGA1-8', 'D16-D31 (DRD16-31)' -> D16..D31, 'C28OUT' -> [C28OUT]"""
    name = re.sub(r'\s*\(.*\)', '', name.strip())
    m = re.match(r'^([A-Z]+)(\d+)-(?:[A-Z]+)?(\d+)$', name)
    if m:
        return ['%s%d' % (m.group(1), n) for n in range(int(m.group(2)), int(m.group(3)) + 1)]
    return [name]


def ranges(s):
    """'8-2, 84, 82-75' -> [8,7,...,2,84,82,...,75]"""
    out = []
    for part in re.split(r',\s*', s.strip()):
        m = re.match(r'^(\d+)-(\d+)$', part)
        if m:
            a, b = int(m.group(1)), int(m.group(2))
            out += list(range(a, b + (1 if b >= a else -1), 1 if b >= a else -1))
        elif part.isdigit():
            out.append(int(part))
    return out


def main():
    pin_md = open(os.path.join(DOCS, 'PINOUT.md')).read()
    plan_md = open(os.path.join(DOCS, 'DESIGN_PLAN.md')).read()

    # ---- PINOUT.md: buffer groups
    seen = {}
    for line in pin_md.splitlines():
        m = re.match(r'^\|\s*CLIP_BUF(\d):\s*[^|]*\|\s*(.*?)\s*\|\s*$', line)
        if not m:
            continue
        u = 'U' + m.group(1)
        body = m.group(2)
        pairs = re.findall(r'([A-Z][A-Z0-9_]*)\s*\((\d+)\)', body)
        spare = re.search(r'(\d+)\s+spare', body)
        nspare = int(spare.group(1)) if spare else (1 if 'spare' in body else 0)
        seen[u] = (pairs, nspare)
    if sorted(seen) != ['U1', 'U2', 'U3', 'U4']:
        errors.append('PINOUT.md: found buffer rows %s, expected CLIP_BUF1..4' % sorted(seen))
    for u, (pairs, nspare) in seen.items():
        want = [s for s in lisa.BUFFERS[u] if s]
        got = [n for n, _ in pairs]
        if sorted(got) != sorted(want):
            errors.append('%s: PINOUT.md lists %s, lisa.py has %s (only in doc: %s; only in lisa.py: %s)' % (
                lisa.BUF_NAME[u], sorted(got), sorted(want), sorted(set(got) - set(want)), sorted(set(want) - set(got))))
        for n, p in pairs:
            if lisa.PIN_OF.get(n) != int(p):
                errors.append('PINOUT.md: %s is pin %s there, pin %s in lisa.py' % (n, p, lisa.PIN_OF.get(n)))
        have_spare = sum(1 for s in lisa.BUFFERS[u] if s is None)
        if nspare != have_spare:
            errors.append('%s: PINOUT.md says %d spare, lisa.py has %d' % (lisa.BUF_NAME[u], nspare, have_spare))
    print('PINOUT.md buffer table: %d rows, %d signals compared' % (len(seen), sum(len(p) for p, _ in seen.values())))

    # ---- PINOUT.md: power pins and not-tapped list
    m = re.search(r'VDD pins ([\d, ]+) and VSS pins ([\d, ]+)', pin_md)
    if not m:
        errors.append('PINOUT.md: power pin sentence not found')
    else:
        vdd, vss = ranges(m.group(1).strip().rstrip(',')), ranges(m.group(2).strip().rstrip(','))
        if sorted(vdd) != lisa.VDD_PINS or sorted(vss) != lisa.VSS_PINS:
            errors.append('PINOUT.md power pins VDD %s VSS %s, lisa.py VDD %s VSS %s' % (vdd, vss, lisa.VDD_PINS, lisa.VSS_PINS))
    m = re.search(r'Not tapped:\s*(.*?)\.\s*$', pin_md, re.M | re.S)
    if not m:
        errors.append('PINOUT.md: "Not tapped" paragraph not found')
    else:
        txt = m.group(1)
        mm = re.search(r'D0-D15 \(pins ([\d, -]+)\)', txt)
        dpins = ranges(mm.group(1)) if mm else []
        d_names = ['D%d' % n for n in range(16)]
        # "pins 8-2, 84, 82-75": D0..D6 = 8..2, D7 = 84, D8..D15 = 82..75 in that order
        for name, pin in zip(d_names, dpins):
            if lisa.PIN_OF[name] != pin:
                errors.append('PINOUT.md not-tapped list: %s at pin %d, lisa.py pin %d' % (name, pin, lisa.PIN_OF[name]))
        if len(dpins) != 16:
            errors.append('PINOUT.md not-tapped list: D0-D15 pins parsed as %s' % dpins)
        others = [x.strip() for x in re.sub(r'D0-D15 \([^)]*\)', '', txt).replace('\n', ' ').split(',') if x.strip()]
        want_not = {n for n in lisa.LISA_PIN.values() if n not in ('VSS', 'VDD')} - set(lisa.SIGNALS)
        got_not = set(d_names) | set(others)
        if want_not != got_not:
            errors.append('PINOUT.md not-tapped %s vs lisa.py %s' % (sorted(got_not), sorted(want_not)))
        print('PINOUT.md not-tapped list: %d signals compared (24 pins = 54 + 6 power + 24 = 84)' % len(want_not))

    # ---- DESIGN_PLAN.md section 2 table
    sec = plan_md.split('## 2. What Lisa gives us')[1].split('Facts that shape the design')[0]
    n_cmp = 0
    for line in sec.splitlines():
        cells = [c.strip() for c in line.strip().strip('|').split('|')]
        if len(cells) < 3 or not re.match(r'^[A-Z]', cells[0]) or cells[0] == 'Signal':
            continue
        names = expand(cells[0])
        if names == ['VDD / VSS']:
            m = re.match(r'^([\d, ]+) / ([\d, ]+)$', cells[1])
            if m and (ranges(m.group(1)) != lisa.VDD_PINS or ranges(m.group(2)) != lisa.VSS_PINS):
                errors.append('DESIGN_PLAN section 2: VDD/VSS pins %s differ from lisa.py' % cells[1])
            continue
        pins = [int(x) for x in re.findall(r'\d+', cells[1])]
        if len(names) != len(pins):
            errors.append('DESIGN_PLAN section 2: %s has %d names but %d pins' % (cells[0], len(names), len(pins)))
            continue
        for n, p in zip(names, pins):
            n_cmp += 1
            if lisa.PIN_OF.get(n) != p:
                errors.append('DESIGN_PLAN section 2: %s is pin %d there, pin %s in lisa.py' % (n, p, lisa.PIN_OF.get(n)))
    print('DESIGN_PLAN.md section 2 table: %d signals compared' % n_cmp)
    if n_cmp != 54:
        errors.append('DESIGN_PLAN section 2: compared %d signals, expected 54' % n_cmp)

    # ---- socket sides: PINOUT.md vs the stock chip footprint
    m = re.search(r'spec figure: pins ([\d-]+),\s+([\d-]+),\s+([\d-]+),?\s+and\s+([\d-]+)\s+with\s+([\d-]+)', pin_md)
    chip = {}
    for p in parse(open(CHIP).read()):
        if isinstance(p, list) and p[0] == 'pad':
            at = find(p, 'at')
            chip[int(p[1])] = (float(at[1]), float(at[2]))
    sides = {'top': [], 'left': [], 'bottom': [], 'right': []}
    for n, (x, y) in chip.items():
        s = ('top' if y < 0 else 'bottom') if abs(y) >= abs(x) else ('left' if x < 0 else 'right')
        sides[s].append(n)

    def fmt_side(pins):
        pins = sorted(pins)
        # contiguous modulo 84, written like "75-11"
        start = next(p for p in pins if (p - 2) % 84 + 1 not in pins)
        end = next(p for p in pins if p % 84 + 1 not in pins)
        return '%d-%d' % (start, end)
    std = {k: fmt_side(v) for k, v in sides.items()}
    print('socket sides of the standard PLCC-84 footprint (pin 1 at the centre of the top side): %s' % std)
    if m:
        std_set = {tuple(sorted(v)) for v in sides.values()}
        doc_sets = []
        for a in ('11-31', '32-52', '53-73'):
            lo, hi = map(int, a.split('-'))
            doc_sets.append(tuple(range(lo, hi + 1)))
        doc_sets.append(tuple(sorted(list(range(74, 85)) + list(range(1, 11)))))
        if {tuple(sorted(s)) for s in doc_sets} != std_set:
            notes.append('PINOUT.md says the socket sides are pins 11-31, 32-52, 53-73 and 74-84+1-10 ("spec figure"); a standard '
                         'PLCC-84 (KiCad footprint, pin 1 at the centre of a side) has them as %s. The Lisa spec figure is an '
                         'ASCII ring (top row 73..53, left column 74..84,1..10, bottom row 11..31, right column 52..32), which '
                         'puts pin 1 one position off the centre of its side. Pin numbers and their counter-clockwise order '
                         'agree either way; the side boundaries differ by one pin. Decide which is the real package before '
                         'the main-board buffer placement ("buffers sit against their side").' % ', '.join(
                             '%s %s' % (k, v) for k, v in std.items()))
    for n in notes:
        print('NOTE:', n)
    if errors:
        print('PINOUT CHECK: %d disagreement(s)' % len(errors))
        for e in errors:
            print('  -', e)
        return 1
    print('pinout check: lisa.py agrees with docs/PINOUT.md and docs/DESIGN_PLAN.md (pin numbers, groups, spares, power, not-tapped)')
    return 0


if __name__ == '__main__':
    sys.exit(main())
