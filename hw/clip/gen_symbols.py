#!/usr/bin/env python3
"""Assemble lib/clip.kicad_sym (the stage-0 clip breakout's own symbols).

  74LVC16244ADGG  Nexperia 74LVC16244A; 74LVCH16244A, "16-bit buffer/line driver; 5 V input/output tolerant;
                  3-state", Rev. 13 - 7 February 2014 (Product data sheet; the copy that was available is NXP's
                  last revision with Nexperia's cover note, from
                  https://media.digikey.com/pdf/Data%20Sheets/NXP%20PDFs/74LVC(H)16244A_Rev13.pdf; Nexperia's own
                  URL https://assets.nexperia.com/documents/data-sheet/74LVC_LVCH16244A.pdf answered 403 to a
                  script, so a later revision was NOT compared). Pin table: section 5.1 Fig 4 "Pin configuration
                  SOT370-1 (SSOP48) and SOT362-1 (TSSOP48)" (page 3 of 19) and section 5.2 Table 2 "Pin
                  description" (page 5), the two agree. The DGG package is SOT362-1, TSSOP48, 6.1 mm body, 0.5 mm
                  pitch (Table 1). Pin table (TSSOP48 pin: symbol):
                     1 1OE    2 1Y0    3 1Y1    4 GND    5 1Y2    6 1Y3    7 VCC    8 2Y0
                     9 2Y1   10 GND   11 2Y2   12 2Y3   13 3Y0   14 3Y1   15 GND   16 3Y2
                    17 3Y3   18 VCC   19 4Y0   20 4Y1   21 GND   22 4Y2   23 4Y3   24 4OE
                    25 3OE   26 4A3   27 4A2   28 GND   29 4A1   30 4A0   31 VCC   32 3A3
                    33 3A2   34 GND   35 3A1   36 3A0   37 2A3   38 2A2   39 GND   40 2A1
                    41 2A0   42 VCC   43 1A3   44 1A2   45 GND   46 1A1   47 1A0   48 2OE
                  nOE are active-LOW enables (output Hi-Z when HIGH), 1OE..4OE control 4 channels each; VCC 1.2 V
                  to 3.6 V; inputs and (disabled) outputs tolerate 5.5 V.
  Lisa_PLCC84     Lisa (Commodore 391227-01) 84-pin PLCC tap: pin numbers = Lisa pin numbers, names = Lisa signal
                  names (lisa.py). All pins passive: this board only listens.

Run from this directory: python3 gen_symbols.py
"""
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import lisa   # noqa: E402

OUT = os.path.join(HERE, 'lib', 'clip.kicad_sym')

# the datasheet's Table 2 (pin description), as published, and the Fig 4 pin list derived from it
TABLE2 = {'1OE': 1, '2OE': 48, '3OE': 25, '4OE': 24,
          '1Y0': 2, '1Y1': 3, '1Y2': 5, '1Y3': 6, '2Y0': 8, '2Y1': 9, '2Y2': 11, '2Y3': 12,
          '3Y0': 13, '3Y1': 14, '3Y2': 16, '3Y3': 17, '4Y0': 19, '4Y1': 20, '4Y2': 22, '4Y3': 23,
          '1A0': 47, '1A1': 46, '1A2': 44, '1A3': 43, '2A0': 41, '2A1': 40, '2A2': 38, '2A3': 37,
          '3A0': 36, '3A1': 35, '3A2': 33, '3A3': 32, '4A0': 30, '4A1': 29, '4A2': 27, '4A3': 26}
GND_PINS = (4, 10, 15, 21, 28, 34, 39, 45)
VCC_PINS = (7, 18, 31, 42)
FIG4 = {1: '1OE', 2: '1Y0', 3: '1Y1', 4: 'GND', 5: '1Y2', 6: '1Y3', 7: 'VCC', 8: '2Y0', 9: '2Y1', 10: 'GND',
        11: '2Y2', 12: '2Y3', 13: '3Y0', 14: '3Y1', 15: 'GND', 16: '3Y2', 17: '3Y3', 18: 'VCC', 19: '4Y0',
        20: '4Y1', 21: 'GND', 22: '4Y2', 23: '4Y3', 24: '4OE', 25: '3OE', 26: '4A3', 27: '4A2', 28: 'GND',
        29: '4A1', 30: '4A0', 31: 'VCC', 32: '3A3', 33: '3A2', 34: 'GND', 35: '3A1', 36: '3A0', 37: '2A3',
        38: '2A2', 39: 'GND', 40: '2A1', 41: '2A0', 42: 'VCC', 43: '1A3', 44: '1A2', 45: 'GND', 46: '1A1',
        47: '1A0', 48: '2OE'}
_t2 = {n: s for s, n in TABLE2.items()}
_t2.update({p: 'GND' for p in GND_PINS})
_t2.update({p: 'VCC' for p in VCC_PINS})
assert _t2 == FIG4, 'Fig 4 and Table 2 transcriptions disagree'
PIN_NUM = dict(TABLE2)


def fmt(v):
    s = ('%.3f' % v).rstrip('0').rstrip('.')
    return '0' if s in ('-0', '') else s


def esc(s):
    return s.replace('"', '\\"')


def head(name, ref, value, fp, desc, ds, y_ref, y_val):
    out = ['  (symbol "%s" (pin_names (offset 1.016)) (in_bom yes) (on_board yes)' % name]
    for k, v, y, hide in (('Reference', ref, y_ref, False), ('Value', value, y_val, False),
                          ('Footprint', fp, 0, True), ('Datasheet', ds, 0, True), ('Description', desc, 0, True)):
        out.append('    (property "%s" "%s" (at 0 %s 0) (effects (font (size 1.27 1.27))%s))'
                   % (k, esc(v), fmt(y), ' hide' if hide else ''))
    return out


def pin(ptype, x, y, ang, name, num):
    return ('      (pin %s line (at %s %s %d) (length 2.54) (name "%s" (effects (font (size 1.27 1.27)))) '
            '(number "%s" (effects (font (size 1.27 1.27)))))' % (ptype, fmt(x), fmt(y), ang, esc(name), num))


def buffer_symbol():
    """74LVC16244A, one unit: enables and inputs on the left, outputs on the right (same row as their input),
    VCC on top, GND on the bottom"""
    rows = 20                                           # 4 x (nOE + 4 channels)
    h = (rows + 1) * 2.54
    w = 35.56
    x0, y0 = -w / 2, h / 2
    out = head('74LVC16244ADGG', 'U', '74LVC16244ADGG', 'Package_SO:TSSOP-48_6.1x12.5mm_P0.5mm',
               '16-bit buffer/line driver, 5 V tolerant inputs, 3-state, 1.2-3.6 V, TSSOP-48 (Nexperia SOT362-1)',
               'https://assets.nexperia.com/documents/data-sheet/74LVC_LVCH16244A.pdf', y0 + 2.54 + 2.54, -y0 - 2.54 - 2.54)
    out.append('    (symbol "74LVC16244ADGG_0_1" (rectangle (start %s %s) (end %s %s) (stroke (width 0.254) (type default)) '
               '(fill (type background))))' % (fmt(x0), fmt(y0), fmt(-x0), fmt(-y0)))
    out.append('    (symbol "74LVC16244ADGG_1_1"')
    i = 0
    for g in range(1, 5):
        y = y0 - 2.54 * (i + 1)
        out.append(pin('input', x0 - 2.54, y, 0, '%dOE' % g, PIN_NUM['%dOE' % g]))
        i += 1
        for b in range(4):
            y = y0 - 2.54 * (i + 1)
            out.append(pin('input', x0 - 2.54, y, 0, '%dA%d' % (g, b), PIN_NUM['%dA%d' % (g, b)]))
            out.append(pin('tri_state', -x0 + 2.54, y, 180, '%dY%d' % (g, b), PIN_NUM['%dY%d' % (g, b)]))
            i += 1
    for k, num in enumerate(VCC_PINS):
        out.append(pin('power_in', (k - 1.5) * 5.08, y0 + 2.54, 270, 'VCC', num))
    for k, num in enumerate(GND_PINS):
        out.append(pin('power_in', (k - 3.5) * 2.54, -y0 - 2.54, 90, 'GND', num))
    out.append('    )')
    out.append('  )')
    return '\n'.join(out)


def lisa_symbol():
    """84 passive pins, pin 1..42 on the left, 43..84 on the right, in pin-number order"""
    rows = 42
    h = (rows + 1) * 2.54
    w = 15.24
    x0, y0 = -w / 2, h / 2
    out = head('Lisa_PLCC84', 'J', 'Lisa_PLCC84', 'clip:PLCC-84_SMD-Socket_Inverted',
               'Lisa (Commodore 391227-01) PLCC-84 tap through an inverted SMD socket; pin numbers and names as the '
               'Lisa spec pin table. All passive (listen only)',
               'https://www.devili.iki.fi/mirrors/haynie/chips/aa/lisaspec.pdf', y0 + 2.54, -y0 - 2.54)
    out.append('    (symbol "Lisa_PLCC84_0_1" (rectangle (start %s %s) (end %s %s) (stroke (width 0.254) (type default)) '
               '(fill (type background))))' % (fmt(x0), fmt(y0), fmt(-x0), fmt(-y0)))
    out.append('    (symbol "Lisa_PLCC84_1_1"')
    for n in range(1, 85):
        i = (n - 1) % 42
        y = y0 - 2.54 * (i + 1)
        if n <= 42:
            out.append(pin('passive', x0 - 2.54, y, 0, lisa.LISA_PIN[n], n))
        else:
            out.append(pin('passive', -x0 + 2.54, y, 180, lisa.LISA_PIN[n], n))
    out.append('    )')
    out.append('  )')
    return '\n'.join(out)


def main():
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    body = [buffer_symbol(), lisa_symbol()]
    with open(OUT, 'w') as f:
        f.write('(kicad_symbol_lib (version 20211014) (generator gen_symbols)\n')
        f.write('\n'.join(body) + '\n)\n')
    subprocess.run(['kicad-cli', 'sym', 'upgrade', '--force', OUT], check=True, stdout=subprocess.DEVNULL)
    n = len(re.findall(r'^\t\(symbol "[^"]+"$', open(OUT).read(), re.M))
    print('wrote %s (%d symbols)' % (OUT, n))


if __name__ == '__main__':
    main()
