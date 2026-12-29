"""Load a KiCad netlist (kicadsexpr export) into plain Python structures.

    nl = Netlist('build/main.net')
    nl.pin_net[(ref, pin)]  -> net name (sheet path removed)
    nl.nodes[net]           -> set of (ref, pin)
    nl.comp[ref]            -> dict(value=, footprint=, desc=, fields={}, dnp=bool, lib=)
    nl.between(netA, netB)  -> refs of two-pin parts with one pin on each net
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from sexp import parse, find, findall   # noqa: E402


class Netlist:
    def __init__(self, path):
        net = parse(open(path).read())
        self.pin_net = {}
        self.nodes = {}
        for n in findall(find(net, 'nets'), 'net'):
            name = str(find(n, 'name')[1]).split('/')[-1]
            nodes = {(str(find(x, 'ref')[1]), str(find(x, 'pin')[1])) for x in findall(n, 'node')}
            self.nodes.setdefault(name, set()).update(nodes)
            for k in nodes:
                self.pin_net[k] = name
        self.comp = {}
        for c in findall(find(net, 'components'), 'comp'):
            ref = str(find(c, 'ref')[1])
            fields = {}
            f = find(c, 'fields')
            if f:
                for x in findall(f, 'field'):
                    nm = str(find(x, 'name')[1])
                    fields[nm] = str(x[2]) if len(x) > 2 else ''
            ls = find(c, 'libsource')
            self.comp[ref] = dict(
                value=str(find(c, 'value')[1]) if find(c, 'value') else '',
                footprint=str(find(c, 'footprint')[1]) if find(c, 'footprint') else '',
                desc=str(find(c, 'description')[1]) if find(c, 'description') else '',
                fields=fields,
                dnp=any(str(p[1]) == 'dnp' for p in findall(c, 'property') if len(p) > 1 and isinstance(p[1], str) or
                        (isinstance(p, list) and len(p) > 1 and isinstance(p[1], list) and False)),
                lib=(str(find(ls, 'lib')[1]), str(find(ls, 'part')[1])) if ls else ('', ''))
            # the (property (name "dnp")) entry has the shape ['property', ['name', 'dnp']]
            self.comp[ref]['dnp'] = any(isinstance(p, list) and len(p) > 1 and isinstance(p[1], list) and
                                        len(p[1]) > 1 and str(p[1][1]) == 'dnp' for p in findall(c, 'property'))

    def net(self, ref, pin):
        return self.pin_net.get((ref, str(pin)))

    def pins_of(self, ref):
        return {p: n for (r, p), n in self.pin_net.items() if r == ref}

    def other_nets(self, ref):
        """for a two-pin part: (net of pin 1, net of pin 2)"""
        return self.net(ref, 1), self.net(ref, 2)

    def between(self, a, b):
        out = []
        for ref in self.comp:
            p = self.pins_of(ref)
            if set(p) == {'1', '2'} and {p['1'], p['2']} == {a, b}:
                out.append(ref)
        return sorted(out)

    def through(self, a, b):
        """refs of the resistor-array elements (pads k and 9 - k of a 4 x 0402 array) with one end on a, the other on b"""
        out = []
        for ref in self.comp:
            if ref.startswith('RN'):
                p = self.pins_of(ref)
                out += [ref + '.%d' % k for k in range(1, 5) if {p.get(str(k)), p.get(str(9 - k))} == {a, b}]
        return sorted(out)

    def value(self, ref):
        return self.comp[ref]['value']
