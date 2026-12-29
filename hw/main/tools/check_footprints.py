#!/usr/bin/env python3
"""Every symbol's footprint must exist, and its pad numbers must cover exactly the pins the schematic uses.
Every part must also carry Manufacturer, MPN and Description fields (parts without an LCSC number are listed).

ERC does not look the footprints up (a wrong footprint name is not an ERC finding), so this reads the exported
netlist: for each component the footprint is found in the project library (lib/clip.pretty) or in KiCad's stock
footprint libraries, and the set of numbered pads is compared with the set of symbol pins in the netlist
(pins that are no-connects still appear in the netlist as single-pin nets, so the sets must be equal).

usage: check_footprints.py build/clip.net
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from sexp import parse, find, findall   # noqa: E402

KFP = os.path.expanduser('~/.local/share/kicad/8.0/footprints/kicad-footprints')
PROJECT = {}
_libdir = os.path.join(HERE, '..', 'lib')
for _f in os.listdir(_libdir):
    if _f.endswith('.pretty'):
        PROJECT[_f[:-7]] = os.path.join(_libdir, _f)


def pads(path):
    out = set()
    for p in parse(open(path).read()):
        if isinstance(p, list) and p[0] == 'pad' and str(p[1]) != '':
            out.add(str(p[1]))
    return out


def main():
    net = parse(open(sys.argv[1]).read())
    pins = {}
    for n in findall(find(net, 'nets'), 'net'):
        for x in findall(n, 'node'):
            pins.setdefault(str(find(x, 'ref')[1]), set()).add(str(find(x, 'pin')[1]))
    bad = 0
    cache = {}
    no_lcsc = []
    for c in findall(find(net, 'components'), 'comp'):
        ref = str(find(c, 'ref')[1])
        fields = {str(find(f, 'name')[1]): str(f[-1]) for f in findall(find(c, 'fields'), 'field') if not isinstance(f[-1], list)}
        for k in ('Manufacturer', 'MPN', 'Description'):
            if not fields.get(k):
                print('%s: field %s missing or empty' % (ref, k))
                bad += 1
        if not fields.get('LCSC'):
            no_lcsc.append(ref)
        fp = str(find(c, 'footprint')[1]) if find(c, 'footprint') else ''
        if ':' not in fp:
            print('%s: no footprint assigned (%r)' % (ref, fp))
            bad += 1
            continue
        lib, name = fp.split(':', 1)
        path = os.path.join(PROJECT.get(lib) or os.path.join(KFP, lib + '.pretty'), name + '.kicad_mod')
        if not os.path.exists(path):
            print('%s: footprint %s not found (%s)' % (ref, fp, path))
            bad += 1
            continue
        if fp not in cache:
            cache[fp] = pads(path)
        if cache[fp] != pins[ref]:
            print('%s: footprint %s pads %s differ from schematic pins %s (only in footprint %s, only in schematic %s)' % (
                ref, fp, len(cache[fp]), len(pins[ref]), sorted(cache[fp] - pins[ref])[:5], sorted(pins[ref] - cache[fp])[:5]))
            bad += 1
    print('footprint/field check: %d components, %d distinct footprints, %d problems; no LCSC number: %s' % (
        len(pins), len(cache), bad, ', '.join(no_lcsc)))
    return 1 if bad else 0


if __name__ == '__main__':
    sys.exit(main())
