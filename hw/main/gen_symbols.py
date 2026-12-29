#!/usr/bin/env python3
"""Assemble lib/main.kicad_sym (the main board's own symbols) from partdata.py (data-sheet pin tables), lisa.py and
the 74LVC16244A table.  Run from this directory:  python3 gen_symbols.py

  74LVC16244ADGG  Nexperia 74LVC16244A; 74LVCH16244A Rev. 13 (7 February 2014): Table 2 "Pin description" (page 5) and
                  Fig 4 "Pin configuration SOT370-1 (SSOP48) and SOT362-1 (TSSOP48)" (page 4), which agree (asserted
                  below). DGG = SOT362-1 = TSSOP48 6.1 mm body, 0.5 mm pitch. nOE active LOW (output Hi-Z when HIGH).
  Lisa_PLCC84     Lisa (Commodore 391227-01) 84-pin PLCC tap, pin numbers = Lisa pin numbers (lisa.py), all passive.
  FFC24_MAIN/HDMI Hirose FH12-24S-0.5SH(55): 24 contacts + MP (the two shield tabs, one symbol pin "MP"); pin names
                  from ffc.py.
  GW2A18_PBGA256  generated from Gowin's PBGA256.json by partdata.fpga_units().
  the rest        box symbols from the tables in partdata.py.
"""
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import lisa        # noqa: E402
import partdata    # noqa: E402
import ffc         # noqa: E402
import symgen      # noqa: E402
from symgen import fmt, head, pin, unit_lines, box_symbol, multi_symbol   # noqa: E402

OUT = os.path.join(HERE, 'lib', 'main.kicad_sym')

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


def buffer_symbol():
    rows = 20
    h = (rows + 1) * 2.54
    w = 35.56
    x0, y0 = -w / 2, h / 2
    out = head('74LVC16244ADGG', 'U', '74LVC16244ADGG', 'Package_SO:TSSOP-48_6.1x12.5mm_P0.5mm',
               '16-bit buffer/line driver, 5 V tolerant inputs, 3-state, 1.2-3.6 V, TSSOP-48 (Nexperia SOT362-1)',
               'https://assets.nexperia.com/documents/data-sheet/74LVC_LVCH16244A.pdf', y0 + 5.08, -y0 - 5.08)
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
    rows = 42
    h = (rows + 1) * 2.54
    w = 15.24
    x0, y0 = -w / 2, h / 2
    out = head('Lisa_PLCC84', 'J', 'Lisa_PLCC84', 'main:PLCC-84_SMD-Socket_Inverted',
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


def ffc_symbol(side):
    name = 'FFC24_' + side.upper()
    rows = [(n, nm, 'passive') for n, nm, _ in ffc.symbol_rows(side)]
    sides = {'L': [(n, '%s' % nm, 'passive') for n, nm, _ in ffc.symbol_rows(side)], 'B': [('MP', 'MP', 'passive')]}
    # one column on the left; pin names are the cable signal names of that side
    lines, w, h = unit_lines(name, 1, sides)
    out = head(name, 'J', 'FH12-24S-0.5SH(55)', 'Connector_FFC-FPC:Hirose_FH12-24S-0.5SH_1x24-1MP_P0.50mm_Horizontal',
               'Hirose FH12-24S-0.5SH(55) 24-way 0.5 mm FFC connector, bottom contact, right angle; pin names = cable '
               'signal of the %s board (ffc.py)' % side,
               'https://www.hirose.com/product/document?clcode=CL0580-1507-6-55&productname=FH12-24S-0.5SH(55)&series=FH12&documenttype=Catalog&lang=en&documentid=D31694_en',
               h / 2 + 3.81, -h / 2 - 7.62)
    return '\n'.join(out + lines + ['  )'])


def fpga_symbol():
    units = partdata.fpga_units()
    ulist = []
    order_power = ['VCC', 'VCCX', 'VCCPLLL', 'VCCPLLR', 'VCCIO0', 'VCCIO1', 'VCCIO2', 'VCCIO3', 'VCCIO4', 'VCCIO5',
                   'VCCIO6', 'VCCIO7', 'EXTR', 'VSS']
    for u in range(1, 11):
        pins = units[u]
        if u == 10:
            pins = sorted(pins, key=lambda p: (order_power.index(p[1]), partdata.ball_key(p[0])))
            half = 24
        elif u == 9:
            half = (len(pins) + 1) // 2
        else:
            half = (len(pins) + 1) // 2
        rows = [(b, n, t) for b, n, t in pins]
        ulist.append((u, {'L': rows[:half], 'R': rows[half:]}))
    f = partdata.FPGA
    return multi_symbol('GW2A18_PBGA256', 'U', f['name'], f['fp'].replace('Package_BGA', 'Package_BGA'), f['desc'], f['ds'], ulist)


def main():
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    body = [buffer_symbol(), lisa_symbol(), ffc_symbol('main'), fpga_symbol()]
    for libname, d in partdata.BOXES.items():
        body.append(box_symbol(libname, d))
    with open(OUT, 'w') as f:
        f.write('(kicad_symbol_lib (version 20211014) (generator gen_symbols)\n')
        f.write('\n'.join(body) + '\n)\n')
    subprocess.run(['kicad-cli', 'sym', 'upgrade', '--force', OUT], check=True, stdout=subprocess.DEVNULL)
    n = len(re.findall(r'^\t\(symbol "[^"]+"$', open(OUT).read(), re.M))
    print('wrote %s (%d symbols)' % (OUT, n))


if __name__ == '__main__':
    main()
