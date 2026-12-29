#!/usr/bin/env python3
"""Trace every tapped signal through KiCad's exported netlist and write one CSV row per signal:

    Lisa pin (J1) -> LISA_<name> -> buffer input pin -> buffer output pin -> <name>_B -> 33 ohm resistor -> <name> -> header pin

Everything comes from the netlist (nothing typed by hand); the script fails (exit 1) if a net has more or fewer
members than the chain needs, or if a buffer / header is not the group PINOUT.md says (U1,U2 -> J2, U3,U4 -> J3).
It also reports how the headers are grounded (neighbours of each signal pin in pin order and across the header).

usage: signal_chain.py build/clip.net build/signal_chain.csv
"""
import csv
import os
import sys
from collections import defaultdict

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from sexp import parse, find, findall   # noqa: E402

BUF_GROUP = {'U1': 'CLIP_BUF1', 'U2': 'CLIP_BUF2', 'U3': 'CLIP_BUF3', 'U4': 'CLIP_BUF4'}
HDR_OF_BUF = {'U1': 'J2', 'U2': 'J2', 'U3': 'J3', 'U4': 'J3'}


def load(path):
    net = parse(open(path).read())
    nets = {}
    for n in findall(find(net, 'nets'), 'net'):
        name = str(find(n, 'name')[1]).split('/')[-1]
        nets[name] = [(str(find(x, 'ref')[1]), str(find(x, 'pin')[1]),
                       str(find(x, 'pinfunction')[1]) if find(x, 'pinfunction') else '',
                       str(find(x, 'pintype')[1]) if find(x, 'pintype') else '') for x in findall(n, 'node')]
    comps = {str(find(c, 'ref')[1]): c for c in findall(find(net, 'components'), 'comp')}
    return nets, comps


def pinname(node):
    """KiCad exports duplicate-named pins as <name>_<number> (GND_4, 1A0_47 for unique names too): strip it"""
    n = node[2]
    return n[:-len('_' + node[1])] if n.endswith('_' + node[1]) else n


def main():
    nets, comps = load(sys.argv[1])
    out = sys.argv[2]
    problems = []
    rows = []
    for name in sorted(n for n in nets if n.startswith('LISA_')):
        sig = name[5:]
        a = nets[name]
        j1 = [x for x in a if x[0] == 'J1']
        bi = [x for x in a if x[0] in BUF_GROUP]
        if len(a) != 2 or len(j1) != 1 or len(bi) != 1:
            problems.append('%s: expected J1 pin + one buffer input, got %s' % (name, a))
            continue
        b = nets.get(sig + '_B', [])
        bo = [x for x in b if x[0] in BUF_GROUP]
        rr = [x for x in b if x[0].startswith('RN')]
        if len(b) != 2 or len(bo) != 1 or len(rr) != 1 or bo[0][0] != bi[0][0]:
            problems.append('%s_B: expected the same buffer\'s output + one resistor, got %s' % (sig, b))
            continue
        h = nets.get(sig, [])
        hh = [x for x in h if x[0] in ('J2', 'J3')]
        r2 = [x for x in h if x[0] == rr[0][0]]
        other = [x for x in h if x not in hh and x not in r2]
        if len(hh) != 1 or len(r2) != 1 or int(rr[0][1]) not in (1, 2, 3, 4) or int(r2[0][1]) != 9 - int(rr[0][1]) or any(not x[0].startswith('TP') for x in other):
            problems.append('%s: expected the far end of the same resistor element (array pins p and 9 - p) + one header pin (+ test points), got %s' % (sig, h))
            continue
        if hh[0][0] != HDR_OF_BUF[bi[0][0]]:
            problems.append('%s: buffer %s but header %s (expected %s)' % (sig, bi[0][0], hh[0][0], HDR_OF_BUF[bi[0][0]]))
        if bi[0][3] != 'input' or bo[0][3] not in ('tri_state', 'output'):
            problems.append('%s: buffer pin types %s / %s' % (sig, bi[0][3], bo[0][3]))
        res = comps[rr[0][0]]
        rows.append(dict(
            signal=sig, lisa_pin=j1[0][1], lisa_net=name, buffer=bi[0][0], pinout_group=BUF_GROUP[bi[0][0]],
            buf_in_pin=bi[0][1], buf_in_name=pinname(bi[0]), buf_out_pin=bo[0][1], buf_out_name=pinname(bo[0]),
            buf_out_net=sig + '_B', resistor=rr[0][0], resistor_value=str(find(res, 'value')[1]),
            header=hh[0][0], header_pin=hh[0][1], header_net=sig,
            test_point=','.join(x[0] for x in other)))
    rows.sort(key=lambda r: (r['buffer'], int(r['buf_out_pin'])))        # buffer, then channel order (1Y0..4Y3 = pins 2..23)
    cols = ['signal', 'lisa_pin', 'lisa_net', 'buffer', 'pinout_group', 'buf_in_pin', 'buf_in_name', 'buf_out_pin',
            'buf_out_name', 'buf_out_net', 'resistor', 'resistor_value', 'header', 'header_pin', 'header_net', 'test_point']
    with open(out, 'w', newline='') as f:
        w = csv.DictWriter(f, fieldnames=cols)
        w.writeheader()
        w.writerows(rows)

    # ---- header grounding report
    pin_net = {}
    for nm, nodes in nets.items():
        for ref, pin, _, _ in nodes:
            if ref in ('J2', 'J3'):
                pin_net[(ref, int(pin))] = nm
    stats = []
    for hdr in ('J2', 'J3'):
        sig_pins = [p for p in range(1, 41) if pin_net.get((hdr, p)) not in ('GND', '+3V3', '+5V', None)]
        gnd = [p for p in range(1, 41) if pin_net.get((hdr, p)) == 'GND']
        pwr = [p for p in range(1, 41) if pin_net.get((hdr, p)) in ('+3V3', '+5V')]

        def is_g(p):
            return 1 <= p <= 40 and pin_net.get((hdr, p)) == 'GND'
        lin = [p for p in sig_pins if is_g(p - 1) or is_g(p + 1)]
        col = [p for p in sig_pins if is_g(p - 2) or is_g(p + 2) or is_g(p + 1 if p % 2 else p - 1)]
        either = set(lin) | set(col)
        none = [pin_net[(hdr, p)] + '(%d)' % p for p in sig_pins if p not in either]
        stats.append((hdr, len(sig_pins), len(gnd), len(pwr), len(lin), len(col), len(either), none))
        print('%s: %d signals, %d GND, %d power; GND next to the signal along the cable (pin+-1): %d, across the header '
              '(pin+-2 / row mate): %d, either: %d; no GND neighbour: %s' % (hdr, len(sig_pins), len(gnd), len(pwr), len(lin),
                                                                             len(col), len(either), none or 'none'))
        for p in sig_pins:
            if pin_net[(hdr, p)] == 'C28OUT':
                fl = is_g(p - 1) and is_g(p + 1)
                print('   C28OUT on %s pin %d: GND on pin %d and %d (both sides along the cable): %s; pin+-2: %s / %s; row mate: %s' % (
                    hdr, p, p - 1, p + 1, 'YES' if fl else 'NO', pin_net.get((hdr, p - 2)), pin_net.get((hdr, p + 2)),
                    pin_net.get((hdr, p + 1 if p % 2 else p - 1))))
                if not fl:
                    problems.append('C28OUT is not flanked by GND on %s' % hdr)
    print('signal chain: %d of 54 signals traced -> %s' % (len(rows), out))
    if len(rows) != 54:
        problems.append('expected 54 signals, traced %d' % len(rows))
    # every buffer pin in the netlist carries the function the datasheet table gives that pin number
    sys.path.insert(0, os.path.join(HERE, '..'))
    import gen_symbols
    wrong = [(ref, pin, fn) for nodes in nets.values() for ref, pin, fn, _ in nodes
             if ref in BUF_GROUP and fn and fn[:-len('_' + pin)] != gen_symbols.FIG4[int(pin)]]
    for w in wrong:
        problems.append('buffer %s pin %s is %s in the netlist but %s in the datasheet table' % (
            w[0], w[1], w[2], gen_symbols.FIG4[int(w[1])]))
    print('buffer pins checked against the 74LVC16244A datasheet table (Rev. 13, Fig 4 / Table 2): %d pins, %d wrong' % (
        sum(1 for nodes in nets.values() for n in nodes if n[0] in BUF_GROUP), len(wrong)))
    npart = len(comps)
    ntype = defaultdict(int)
    for r in comps:
        ntype[r.rstrip('0123456789')] += 1
    real = [n for n, v in nets.items() if len(v) >= 2]
    print('parts: %d %s; nets: %d connecting 2+ pins (+ %d single-pin "unconnected-*" nets = the no-connect pins)' % (
        npart, dict(sorted(ntype.items())), len(real), len(nets) - len(real)))
    if problems:
        print('SIGNAL CHAIN PROBLEMS:')
        for p in problems:
            print('  -', p)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
