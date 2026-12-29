#!/usr/bin/env python3
"""Prove that the inverted socket footprint puts pad n over Lisa pin n.

Geometry (the argument this script tests):

  * Lisa is soldered to the motherboard, top face up. Looking DOWN from above this board, through it, one
    sees Lisa from above: that is exactly what KiCad's stock chip footprint
    Package_LCC.pretty/PLCC-84_29.3x29.3mm_P1.27mm draws (pin 1 at the centre of the top side, pin 2 to its
    left, numbers running counter-clockwise).
  * The socket is soldered to the UNDERSIDE of this board. KiCad's own board view is always from the top,
    so a footprint on B.Cu appears mirrored: flipping a footprint to the back layer maps (x, y) -> (-x, y)
    in the footprint's own coordinates (flip left-right, KiCad's default).
  * So pad n is over pin n iff, after that mirror, pad n has the same side and the same position along
    that side as chip pin n. (Socket pads sit further out than the chip leads, so the radial distance is
    not compared.)

Three footprints are tested, each in two ways (a plain model x -> -x, and KiCad's own Flip() through pcbnew
when the module is importable):
  lib/clip.pretty/PLCC-84_SMD-Socket_Inverted   must PASS
  the stock PLCC-84_SMD-Socket                  must FAIL (so the check is known to bite), for every board
                                                rotation (0/90/180/270) and for flip top-bottom as well
  also: the pad POSITIONS of the inverted footprint are exactly the stock socket's (only the numbers
  changed), the counter-clockwise sense is checked numerically, and the description says back layer only.

usage: check_socket.py   (exit status 1 if any assertion fails)
"""
import math
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from sexp import parse, find   # noqa: E402

KFP = os.path.expanduser('~/.local/share/kicad/8.0/footprints/kicad-footprints')
CHIP = os.path.join(KFP, 'Package_LCC.pretty', 'PLCC-84_29.3x29.3mm_P1.27mm.kicad_mod')
STOCK = os.path.join(KFP, 'Package_LCC.pretty', 'PLCC-84_SMD-Socket.kicad_mod')
LIB = os.path.join(HERE, '..', 'lib', 'main.pretty')
INV_NAME = 'PLCC-84_SMD-Socket_Inverted'
INV = os.path.join(LIB, INV_NAME + '.kicad_mod')
TOL = 1e-3     # mm

fails = []


def check(cond, msg):
    if not cond:
        fails.append(msg)
    return cond


def pads_of(path):
    """number -> (x, y) in the footprint's own coordinates (KiCad: x right, y down)"""
    out = {}
    for p in parse(open(path).read()):
        if isinstance(p, list) and p[0] == 'pad' and str(p[1]) != '':
            at = find(p, 'at')
            out[int(p[1])] = (float(at[1]), float(at[2]))
    return out


def side(x, y):
    if abs(y) >= abs(x):
        return 'top' if y < 0 else 'bottom'
    return 'left' if x < 0 else 'right'


def along(x, y):
    """coordinate along the side the pad is on (x for top/bottom, y for left/right)"""
    return x if side(x, y) in ('top', 'bottom') else y


def rotate(p, quarter_turns):
    x, y = p
    for _ in range(quarter_turns % 4):
        x, y = -y, x
    return (x, y)


def flip_lr(p):
    return (-p[0], p[1])


def flip_tb(p):
    return (p[0], -p[1])


def mismatches(chip, other):
    """pins whose pad is on another side or at another place along the side"""
    bad = []
    for n in range(1, 85):
        a, b = chip[n], other[n]
        if side(*a) != side(*b) or abs(along(*a) - along(*b)) > TOL:
            bad.append(n)
    return bad


def angle(p):
    return math.atan2(-p[1], p[0])      # y up: counter-clockwise as seen on the screen is increasing


def runs_ccw(pads):
    """True/False if the angular order of pad 1..84 around the centre is counter-clockwise/clockwise"""
    steps = []
    for n in range(1, 85):
        d = angle(pads[n % 84 + 1]) - angle(pads[n])
        d = (d + math.pi) % (2 * math.pi) - math.pi
        steps.append(d)
    if all(d > 0 for d in steps):
        return True
    if all(d < 0 for d in steps):
        return False
    return None


def kicad_flip(pretty, name, left_right=True):
    """pad positions after KiCad's own flip to the back layer, or None if pcbnew cannot be used"""
    try:
        import pcbnew
    except Exception:
        return None
    board = pcbnew.BOARD()
    fp = pcbnew.FootprintLoad(pretty, name)
    board.Add(fp)
    fp.SetPosition(pcbnew.VECTOR2I(0, 0))
    d = pcbnew.FLIP_DIRECTION_LEFT_RIGHT if left_right else pcbnew.FLIP_DIRECTION_TOP_BOTTOM
    fp.Flip(fp.GetPosition(), d)
    if fp.GetLayer() != pcbnew.B_Cu:
        return None
    return {int(p.GetNumber()): (pcbnew.ToMM(p.GetPosition().x), pcbnew.ToMM(p.GetPosition().y)) for p in fp.Pads()
            if p.GetNumber() != ''}


def main():
    chip, stock, inv = pads_of(CHIP), pads_of(STOCK), pads_of(INV)
    for nm, d in (('chip', chip), ('stock socket', stock), ('inverted socket', inv)):
        check(sorted(d) == list(range(1, 85)), '%s: pads are not exactly 1..84' % nm)
    if fails:
        return report()

    # sanity of the reference itself: the stock chip footprint, as drawn, is counter-clockwise, pin 1 top centre
    check(runs_ccw(chip) is True, 'stock chip footprint does not run counter-clockwise (assumption broken)')
    check(side(*chip[1]) == 'top' and abs(chip[1][0]) < TOL, 'chip pin 1 is not at the centre of the top side')
    print('reference: stock PLCC-84 chip pins run counter-clockwise, pin 1 at top centre %s' % (chip[1],))

    # the numbering sense of each footprint, as drawn and after the back-layer flip
    for nm, d in (('stock socket', stock), ('inverted socket', inv)):
        print('%-16s as drawn: %s   on back layer (x -> -x): %s' % (
            nm, 'CCW' if runs_ccw(d) else 'CW', 'CCW' if runs_ccw({n: flip_lr(p) for n, p in d.items()}) else 'CW'))

    # --- inverted socket, model flip
    back = {n: flip_lr(p) for n, p in inv.items()}
    bad = mismatches(chip, back)
    print('inverted socket, model flip L-R: %d of 84 pads in the wrong place  -> %s' % (len(bad), 'PASS' if not bad else 'FAIL'))
    check(not bad, 'inverted socket: pads %s are not over the chip pin of the same number' % bad)
    worst = max(math.degrees(abs((angle(back[n]) - angle(chip[n]) + math.pi) % (2 * math.pi) - math.pi)) for n in chip)
    print('   largest angular offset pad n vs pin n: %.2f deg (radial offset only: socket pads are further out)' % worst)

    # --- stock socket must fail, whatever rotation of the board / whichever flip direction
    stock_back = {n: flip_lr(p) for n, p in stock.items()}
    bad = mismatches(chip, stock_back)
    print('stock socket, model flip L-R:    %d of 84 pads in the wrong place  -> %s' % (len(bad), 'FAILS (as it must)' if bad else 'PASSES (check does not bite!)'))
    check(bad, 'stock socket passes the check: the check does not bite')
    for flip_name, fl in (('flip L-R', flip_lr), ('flip T-B', flip_tb)):
        for q in range(4):
            b = mismatches(chip, {n: rotate(fl(p), q) for n, p in stock.items()})
            check(b, 'stock socket %s + rotation %d deg passes' % (flip_name, 90 * q))
    print('stock socket: fails for flip L-R and T-B at every rotation of 0/90/180/270 deg (a mirrored numbering cannot be rotated into place)')
    # the inverted one, with the OTHER flip direction, only matches after a half turn of the board
    ok_tb = [q for q in range(4) if not mismatches(chip, {n: rotate(flip_tb(p), q) for n, p in inv.items()})]
    print('inverted socket with flip T-B matches the chip at board rotation(s) %s deg' % [90 * q for q in ok_tb])
    check(ok_tb == [2], 'inverted socket + flip T-B should match only after a 180 deg turn, got %s' % ok_tb)

    # --- only the numbers changed: same pad positions, same pad geometry
    check({tuple(round(v, 4) for v in p) for p in inv.values()} == {tuple(round(v, 4) for v in p) for p in stock.values()},
          'inverted socket pad positions differ from the stock socket')
    sym = all(any(abs(q[0] + p[0]) < TOL and abs(q[1] - p[1]) < TOL for q in stock.values()) for p in stock.values())
    check(sym, 'stock pad set is not mirror-symmetric: renumbering alone would not be enough')
    print('pad positions: identical set to the stock socket (mirror-symmetric, %d pads), only numbers renumbered' % len(inv))

    # --- KiCad's own flip (independent of the "x -> -x" assumption)
    k_inv = kicad_flip(LIB, INV_NAME)
    k_stock = kicad_flip(os.path.join(KFP, 'Package_LCC.pretty'), 'PLCC-84_SMD-Socket')
    if k_inv is None or k_stock is None:
        print('pcbnew not importable: KiCad-flip cross-check SKIPPED')
    else:
        # pcbnew writes the same-rounded numbers; positions come back in integer nanometres
        bad_inv = mismatches(chip, k_inv)
        bad_stock = mismatches(chip, k_stock)
        print('KiCad Flip() cross-check: inverted socket %d wrong -> %s ; stock socket %d wrong -> %s' % (
            len(bad_inv), 'PASS' if not bad_inv else 'FAIL', len(bad_stock), 'FAILS (as it must)' if bad_stock else 'PASSES (bad!)'))
        check(not bad_inv, 'KiCad flip: inverted socket pads %s not over the same-numbered chip pin' % bad_inv)
        check(bad_stock, 'KiCad flip: stock socket passes the check')
        same = all(abs(k_inv[n][0] - back[n][0]) < TOL and abs(k_inv[n][1] - back[n][1]) < TOL for n in back)
        check(same, 'KiCad flip positions differ from the x -> -x model')
        print('   KiCad Flip() agrees with the x -> -x model for all 84 pads: %s' % same)

    # --- the footprint says what it is
    t = open(INV).read()
    check('valid ONLY on the BACK layer' in t, 'footprint description does not say it is valid only on the back layer')
    check('F.Paste' not in t, 'inverted socket still has paste openings')
    print('footprint description states back-layer-only: %s' % ('valid ONLY on the BACK layer' in t))
    return report()


def report():
    if fails:
        print('SOCKET CHECK FAILED:')
        for f in fails:
            print('  -', f)
        return 1
    print('socket check: PASS (inverted footprint on B.Cu: pad n over Lisa pin n for n = 1..84; stock footprint fails)')
    return 0


if __name__ == '__main__':
    sys.exit(main())
