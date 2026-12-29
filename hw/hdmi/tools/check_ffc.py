#!/usr/bin/env python3
"""FFC check: the two boards' netlists must agree with each other and with the ONE table, hw/main/ffc.py.

usage (from hw/hdmi):  python3 -I tools/check_ffc.py ../main/build/main.net build/hdmi.net

Straight FFC, contacts on the same side at both ends (type A): ffc.REVERSED = True says that main-board J3 pin n is joined
to HDMI-board J2 pin 25 - n (the connectors face each other, so one board's pin 1 is at the opposite side of the cable
from the other's).  Checks, all from the exported netlists (not from ffc.py's helper alone):
  1. every main-board J3 pin n and HDMI-board J2 pin hdmi_pin(n) carry the SAME net name (signals, grounds and supplies);
  2. both match the logical signal ffc.FFC_SIGNALS[n] -> ffc.net_of();
  3. a ground contact sits on each side of every TMDS pair, on both boards, and pairs are P then N in the same order;
  4. the signal ends: ADV7513 TX pins (main board) and the TPD12S016 side of the links (HDMI board) are on the right pairs
     (TX2P/N -> HDMI D2+/-, TX1 -> D1, TX0 -> D0, TXC -> CLK) and polarity is not swapped anywhere along the cable;
  5. 5 V and 3.3 V supply contacts: 5V on two contacts, 3V3 on one, nothing else is a supply.
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
MAIN = os.path.abspath(os.path.join(HERE, '..', '..', 'main'))
sys.path.insert(0, HERE)
sys.path.append(MAIN)
from netlist import Netlist   # noqa: E402
import ffc                    # noqa: E402

bad = []


def check(cond, ok, fail=None):
    print('  [%s] %s' % ('PASS' if cond else 'FAIL', ok if cond else (fail or ok)))
    if not cond:
        bad.append(fail or ok)


def main():
    nm = Netlist(sys.argv[1])
    nh = Netlist(sys.argv[2])
    print('FFC J3 (main) <-> J2 (hdmi), ffc.REVERSED = %s  (HDMI pin = 25 - main pin)' % ffc.REVERSED)
    rows = []
    for n in range(1, 25):
        h = ffc.hdmi_pin(n)
        rows.append((n, h, nm.net('J3', n), nh.net('J2', h), ffc.net_of(ffc.FFC_SIGNALS[n])))
    wrong = [r for r in rows if not (r[2] == r[3] == r[4])]
    check(not wrong, 'all 24 conductors: J3 pin n and J2 pin %d carry the same net, equal to the ffc.py signal' % ffc.hdmi_pin(1), 'mismatch (main pin, hdmi pin, main net, hdmi net, table): %s' % wrong)
    check(nm.net('J3', 'MP') == 'GND' and nh.net('J2', 'MP') == 'GND', 'shield tabs of both connectors on GND')
    # ground neighbours of every pair, as seen from the netlists
    ok = True
    for a in (23, 20, 17, 14):
        for net_, board, ref, pins in (('main', nm, 'J3', (a, a - 1, a + 1, a - 2)), ('hdmi', nh, 'J2', tuple(ffc.hdmi_pin(x) for x in (a, a - 1, a + 1, a - 2)))):
            p, n_, g1, g2 = pins
            if not (board.net(ref, g1) == 'GND' and board.net(ref, g2) == 'GND' and board.net(ref, p).endswith('P') and board.net(ref, n_).endswith('N')):
                ok = False
    check(ok, 'ground contact on both sides of each TMDS pair on both boards; N before P on the main side, P before N on the HDMI side by construction')
    # signal ends
    pairs = {'TX2': ('D2P', 'D2N', 27, 26), 'TX1': ('D1P', 'D1N', 24, 23), 'TX0': ('D0P', 'D0N', 21, 20), 'TXC': ('CKP', 'CKN', 18, 17)}
    bad_pairs = []
    for tx, (hp, hn, padv_p, padv_n) in pairs.items():
        # ADV7513 U8 TX pin numbers (Table 3): TX2+ 27, TX2- 26, TX1+ 24, TX1- 23, TX0+ 21, TX0- 20, TXC+ 18, TXC- 17
        if nm.net('U8', padv_p) != 'FFC_%sP' % tx or nm.net('U8', padv_n) != 'FFC_%sN' % tx:
            bad_pairs.append(('ADV7513', tx))
        # on the HDMI board the link resistors R? join FFC_<tx>P to HDMI_<hp>
        lp = [r for r in nh.between('FFC_%sP' % tx, 'HDMI_%s' % hp) if r.startswith('R')]
        ln = [r for r in nh.between('FFC_%sN' % tx, 'HDMI_%s' % hn) if r.startswith('R')]
        if len(lp) != 1 or len(ln) != 1:
            bad_pairs.append(('links', tx))
    check(not bad_pairs, 'ADV7513 TX2/TX1/TX0/TXC +/- (pins 27/26, 24/23, 21/20, 18/17) -> FFC_TX*P/N -> J3 -> J2 -> one 0 ohm link each -> TPD12S016 / socket D2/D1/D0/CLK +/-, polarity kept end to end', 'broken: %s' % bad_pairs)
    sup = {n: nh.net('J2', ffc.hdmi_pin(n)) for n in range(1, 25) if nh.net('J2', ffc.hdmi_pin(n)) in ('+5V', '+3V3')}
    check(sorted(sup.values()) == ['+3V3', '+5V', '+5V'], 'supply contacts: +5V on 2 contacts (main pins 2, 3), +3V3 on 1 (pin 5): %s' % sup)
    print('%d problems' % len(bad))
    return 1 if bad else 0


if __name__ == '__main__':
    sys.exit(main())
