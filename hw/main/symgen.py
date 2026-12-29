"""Helpers that write KiCad symbols in the legacy (version 20211014) s-expression format; the caller runs
`kicad-cli sym upgrade --force` on the library afterwards (same flow as hw/clip/gen_symbols.py)."""
import math


def fmt(v):
    s = ('%.3f' % v).rstrip('0').rstrip('.')
    return '0' if s in ('-0', '') else s


def esc(s):
    return s.replace('\\', '\\\\').replace('"', '\\"')


def head(name, ref, value, fp, desc, ds, y_ref, y_val, extra=(), x_ref=0, x_val=0):
    out = ['  (symbol "%s" (pin_names (offset 1.016)) (in_bom yes) (on_board yes)' % name]
    props = [('Reference', ref, x_ref, y_ref, False), ('Value', value, x_val, y_val, False), ('Footprint', fp, 0, 0, True),
             ('Datasheet', ds, 0, 0, True), ('Description', desc, 0, 0, True)]
    for k, v, x, y, hide in props:
        out.append('    (property "%s" "%s" (at %s %s 0) (effects (font (size 1.27 1.27))%s))'
                   % (k, esc(v), fmt(x), fmt(y), ' hide' if hide else ''))
    return out


def pin(ptype, x, y, ang, name, num):
    return ('      (pin %s line (at %s %s %d) (length 2.54) (name "%s" (effects (font (size 1.27 1.27)))) '
            '(number "%s" (effects (font (size 1.27 1.27)))))' % (ptype, fmt(x), fmt(y), ang, esc(name), num))


CH = 1.15          # mm per character of 1.27 mm pin-name text (generous)


def grid(v, g=2.54):
    return math.ceil(v / g - 1e-9) * g


def unit_lines(symname, unit, sides, style=1, min_w=0.0, min_h=0.0):
    """one unit: sides = dict(L=[(num, name, type)], R=[...], T=[...], B=[...]); returns (lines, w, h).
    Pin names of the top / bottom pins are drawn vertically inside the body, so the left and right pins start below
    (above) a reserved band as tall as the longest of them."""
    L, R, T, B = (sides.get(k, []) for k in 'LRTB')
    maxL = max([len(p[1]) for p in L] or [0])
    maxR = max([len(p[1]) for p in R] or [0])
    w = grid((maxL + maxR) * CH + 7.0 + (6.0 if (T or B) else 0.0))
    tsp = 5.08
    w = max(w, grid(max(len(T), len(B)) * tsp + 5.08), min_w)
    top_res = grid(max([len(p[1]) for p in T] or [0]) * CH + 1.5) if T else 0.0
    bot_res = grid(max([len(p[1]) for p in B] or [0]) * CH + 1.5) if B else 0.0
    rows = max(len(L), len(R), 1)
    h = (rows + 1) * 2.54 + top_res + bot_res
    h = max(h, min_h)
    x0, y0 = -w / 2, h / 2
    out = ['    (symbol "%s_%d_%d"' % (symname, unit, style),
           '      (rectangle (start %s %s) (end %s %s) (stroke (width 0.254) (type default)) (fill (type background)))'
           % (fmt(x0), fmt(y0), fmt(-x0), fmt(-y0))]
    for i, (num, name, typ) in enumerate(L):
        out.append(pin(typ, x0 - 2.54, y0 - top_res - 2.54 * (i + 1), 0, name, num))
    for i, (num, name, typ) in enumerate(R):
        out.append(pin(typ, -x0 + 2.54, y0 - top_res - 2.54 * (i + 1), 180, name, num))
    for i, (num, name, typ) in enumerate(T):
        out.append(pin(typ, (i - (len(T) - 1) / 2) * tsp, y0 + 2.54, 270, name, num))
    for i, (num, name, typ) in enumerate(B):
        out.append(pin(typ, (i - (len(B) - 1) / 2) * tsp, -y0 - 2.54, 90, name, num))
    out.append('    )')
    return out, w, h


def box_symbol(libname, d):
    """single-unit box symbol from a partdata dict (pins = (num, name, type, side))"""
    sides = {k: [] for k in 'LRTB'}
    for num, name, typ, side in d['pins']:
        sides[side].append((num, name, typ))
    lines, w, h = unit_lines(libname, 1, sides)
    x0 = -w / 2
    # with pins on the top / bottom edge the net labels stand vertically above / below the body: put the reference
    # and value outside the body to the left, in the band where no left-hand pin sits
    if sides['T']:
        ref_xy = (x0 - 6.35, h / 2 - 1.27)
    else:
        ref_xy = (0, h / 2 + 2.54)
    if sides['B']:
        val_xy = (x0 - 6.35, -h / 2 + 1.27)
    else:
        val_xy = (0, -h / 2 - 2.54)
    out = head(libname, d['ref'], d['name'], d['fp'], d['desc'], d['ds'], ref_xy[1], val_xy[1], x_ref=ref_xy[0], x_val=val_xy[0])
    out += lines
    out.append('  )')
    return '\n'.join(out)


def multi_symbol(libname, ref, value, fp, desc, ds, units):
    """units: list of (unit number, sides dict); the reference/value sit above the first unit"""
    out = head(libname, ref, value, fp, desc, ds, 3.81, -3.81)
    for u, sides in units:
        lines, w, h = unit_lines(libname, u, sides)
        out += lines
    out.append('  )')
    return '\n'.join(out)
