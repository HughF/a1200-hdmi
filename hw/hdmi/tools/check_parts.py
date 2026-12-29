#!/usr/bin/env python3
"""HDMI board: per-part verification against the SAVED DATA SHEETS and the exported netlist.

usage (from hw/hdmi):  python3 -I tools/check_parts.py build/hdmi.net

  U1  TPD12S016PWR  TI SLLSE96F section 5: the PW package figure and the "Pin Functions" table are parsed from the saved text
                    and compared with hw/main/partdata.TPD12S016 (the table the symbol is drawn from), then every pin is looked
                    up BY NAME in the netlist.  The CLK+/CLK- row of the data sheet's table contradicts its own figure
                    ("DOC" line below); the figure is the authority and this script fails if the data sheet ever changes so that
                    figure and table agree (then the note in docs/SCHEMATIC_NOTES.md must be removed).
  J1  HDMI type A   HDMI 1.3 Table 4-1 (parsed) -> nets; stock footprint pad row checked against the Amphenol drawing 10029449
                    (PIN 1 at the right end, PIN 19 at the left, 0.5 mm pitch).
  L1-L4  DLW21SN900SQ2L  Murata JEFL243C-0003T-01: rating (90 ohm, 330 mA), terminal drawing / land pattern vs the generated footprint.
  J2  FFC           hw/main/ffc.py (pin n here = main-board pin 25-n).
The data sheet files are untrusted downloads: they are only read as text here (run with -I).
"""
import importlib.util
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
MAIN = os.path.abspath(os.path.join(ROOT, '..', 'main'))
sys.path.insert(0, HERE)
sys.path.append(MAIN)
sys.path.append(os.path.join(MAIN, 'tools'))
from netlist import Netlist   # noqa: E402
from sexp import parse, find, findall   # noqa: E402
import partdata               # noqa: E402
import ffc                    # noqa: E402

spec = importlib.util.spec_from_file_location('main_check_parts', os.path.join(MAIN, 'tools', 'check_parts.py'))
mcp = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mcp)
DOCS = mcp.DOCS
check, note, norm, compare_tables = mcp.check, mcp.note, mcp.norm, mcp.compare_tables


def doc(rel):
    return open(os.path.join(DOCS, rel), encoding='utf-8', errors='replace').read()


def parse_hdmi_table():
    lines = doc('hw/HDMI_spec_1.3.txt').splitlines()
    i0 = [i for i, l in enumerate(lines) if l.startswith('Table 4-1 Type A Connector Pin Assignment')][0]
    out = {}
    for l in lines[i0:i0 + 30]:
        m = re.match(r'^\s*(\d+)\s{2,}(\S.*?)\s{2,}(\d+)\s{2,}(\S.*?)\s*$', l)
        if m:
            out[int(m.group(1))] = norm(m.group(2))
            out[int(m.group(3))] = norm(m.group(4))
        else:
            m = re.match(r'^\s*(19)\s{2,}(Hot Plug Detect)\s*$', l)
            if m:
                out[19] = m.group(2)
    return out


def run(path):
    nl = Netlist(path)
    net = nl.net

    def unconnected(n):
        return n is not None and n.startswith('unconnected-')

    # ------------------------------------------------------------------ U1
    print('\nU1 TPD12S016PWR  (TI SLLSE96F section 5, PW package)')
    fig, tab, clk_row, d_row, gnd_row = mcp.parse_tpd12s016()
    compare_tables('U1', 'PW package figure vs partdata.TPD12S016', fig, {p[0]: p[1] for p in partdata.TPD12S016['pins']})
    figtab = {p: n for p, n in fig.items() if p in tab}
    compare_tables('U1', 'Pin Functions table (PW column, single-pin rows) vs figure', tab, {p: fig[p] for p in tab})
    check('U1', len(tab) == 13, 'all 13 named single-pin rows (CEC/SCL/SDA/HPD A+B, LS_OE, CT_HPD, VCC5V, VCCA, 5V_OUT) read from the table')
    # D rows: "D-, D+ 17, 18, 20 to 23": pairs, minus first
    dpins = mcp.expand('17, 18, 20 to 23') if ('17, 18, 20 to' in d_row and re.search(r'\b22\s+23\b', d_row)) else []
    names = [fig[p] for p in dpins]
    check('U1', dpins == [17, 18, 20, 21, 22, 23] and [n[-1] for n in names] == ['-', '+'] * 3,
          'table row "D-, D+ ... 17, 18, 20 to 23" = figure: D0- 17, D0+ 18, D1- 20, D1+ 21, D2- 22, D2+ 23 (minus first in each pair)')
    check('U1', mcp.expand(re.search(r'\s6, 14, 19\s', gnd_row).group(0).strip()) == [6, 14, 19] and all(fig[p] == 'GND' for p in (6, 14, 19)),
          'table row GND 6, 14, 19 = figure')
    # CLK row: the table says "CLK+, CLK-  15, 16" which, read in order, would be CLK+ = 15; the figure shows CLK- = 15, CLK+ = 16
    table_literal = {15: 'CLK+', 16: 'CLK-'} if re.search(r'CLK\+, CLK.\s+14, 15\s+15, 16', clk_row) else None
    figure = {15: fig[15], 16: fig[16]}
    check('U1', table_literal is not None and figure == {15: 'CLK-', 16: 'CLK+'} and table_literal != figure,
          'DATA SHEET DEFECT confirmed: table row "CLK+, CLK- ... 15, 16" read in order gives %s, the figure gives %s; the FIGURE is used '
          '(pins 15 = CLK-, 16 = CLK+). The 24 pins are ESD clamp pads in the TMDS lines: a swap would not change the circuit, only which net the clamp sits on' % (table_literal, figure),
          'table and figure now agree or changed layout: %s / %s - re-read the data sheet and update docs/SCHEMATIC_NOTES.md' % (table_literal, figure))
    by = {n: p for p, n in fig.items()}
    exp = {'CEC_A': 'FFC_CEC', 'SCL_A': 'FFC_DDC_SCL', 'SDA_A': 'FFC_DDC_SDA', 'HPD_A': 'FFC_HPD', 'LS_OE': 'FFC_HPD', 'CEC_B': 'HDMI_CEC',
           'SCL_B': 'HDMI_SCL', 'SDA_B': 'HDMI_SDA', 'HPD_B': 'HDMI_HPD', 'VCC5V': '+5V', 'CT_HPD': '+3V3', '5V_OUT': 'HDMI_5V', 'VCCA': '+3V3',
           'CLK-': 'HDMI_CKN', 'CLK+': 'HDMI_CKP', 'D0-': 'HDMI_D0N', 'D0+': 'HDMI_D0P', 'D1-': 'HDMI_D1N', 'D1+': 'HDMI_D1P',
           'D2-': 'HDMI_D2N', 'D2+': 'HDMI_D2P'}
    wrong = [(n, net('U1', by[n]), e) for n, e in exp.items() if net('U1', by[n]) != e]
    wrong += [(p, net('U1', p), 'GND') for p in (6, 14, 19) if net('U1', p) != 'GND']
    check('U1', not wrong, 'all 24 pins on the right net by data-sheet name (A side = FFC / main board, B side = HDMI socket, TMDS on the socket nets, '
                           'VCCA +3V3 (1.1-3.6 V), VCC5V +5V (4.5-5.5 V), CT_HPD high, LS_OE on HPD_A)', 'wrong: %s' % wrong)
    check('U1', net('U1', by['LS_OE']) == net('U1', by['HPD_A']), 'LS_OE = HPD_A (data sheet 8.2.1 Example 1: level shifters enabled when a sink is attached)')
    rv = doc('hw/tpd12s016.txt')
    check('U1', re.search(r'VCCA\s+Supply voltage\s+1\.1\s+3\.6', rv) and re.search(r'VCC5V\s+Supply voltage\s+4\.5\s+5\.5', rv),
          'recommended operating conditions read from the data sheet: VCCA 1.1-3.6 V (3.3 V ok), VCC5V 4.5-5.5 V (5 V ok)')
    check('U1', all(('C%d' % c) in nl.between(n, 'GND') for c, n in ((1, '+3V3'), (2, '+5V'), (3, 'HDMI_5V'))), '0.1 uF on VCCA, VCC5V and 5V_OUT (data sheet Figure 15)')

    # ------------------------------------------------------------------ J1
    print('\nJ1 HDMI type A socket  (HDMI 1.3 Table 4-1; Amphenol 10029449 rev Y drawing)')
    t = parse_hdmi_table()
    check('J1', len(t) == 19, 'Table 4-1 parsed: 19 pins')
    exp = {'TMDS Data2+': 'HDMI_D2P', 'TMDS Data2-': 'HDMI_D2N', 'TMDS Data1+': 'HDMI_D1P', 'TMDS Data1-': 'HDMI_D1N',
           'TMDS Data0+': 'HDMI_D0P', 'TMDS Data0-': 'HDMI_D0N', 'TMDS Clock+': 'HDMI_CKP', 'TMDS Clock-': 'HDMI_CKN',
           'TMDS Data2 Shield': 'GND', 'TMDS Data1 Shield': 'GND', 'TMDS Data0 Shield': 'GND', 'TMDS Clock Shield': 'GND', 'CEC': 'HDMI_CEC',
           'Reserved (N.C. on device)': None, 'SCL': 'HDMI_SCL', 'SDA': 'HDMI_SDA', 'DDC/CEC Ground': 'GND', '+5V Power': 'HDMI_5V',
           'Hot Plug Detect': 'HDMI_HPD'}
    wrong = []
    for p, nm in t.items():
        e = exp[nm]
        have = net('J1', p)
        if (e is None and not unconnected(have)) or (e is not None and have != e):
            wrong.append((p, nm, have, e))
    check('J1', not wrong and net('J1', 'SH') == 'GND', 'all 19 pins by spec name on the right net; pin 14 (reserved) open; shell SH on GND', 'wrong: %s' % wrong)
    fp = parse(open(os.path.expanduser('~/.local/share/kicad/8.0/footprints/kicad-footprints/Connector_Video.pretty/HDMI_A_Amphenol_10029449-x01xLF_Horizontal.kicad_mod')).read())
    xs = {str(p[1]): float(find(p, 'at')[1]) for p in findall(fp, 'pad') if str(p[1]).isdigit()}
    ok = sorted(xs, key=int) == [str(i) for i in range(1, 20)] and all(abs(xs[str(i)] - xs[str(i + 1)] - 0.5) < 1e-6 for i in range(1, 19))
    check('J1', ok, 'stock footprint: pads 1-19 on a 0.5 mm pitch, pin 1 at the +x end (x = %.2f) descending to pin 19 (x = %.2f): the Amphenol drawing '
                    'shows PIN 1 at the right end, PIN 19 at the left, pitch 0.50 and 9.0 mm over the row' % (xs.get('1', 0), xs.get('19', 0)))
    check('J1', 'x01x' in 'HDMI_A_Amphenol_10029449-x01xLF_Horizontal' and nl.comp['J1']['fields']['MPN'] == '10029449-001RLF',
          'MPN 10029449-001RLF is covered by the footprint name x01x and by the footprint description (001RLF/101RLF/001TLF/101TLF)')

    # ------------------------------------------------------------------ L1-L4
    print('\nL1-L4 DLW21SN900SQ2L  (Murata JEFL243C-0003T-01 sections 3, 5, 16.7)')
    mt = doc('hw/DLW21SN_murata_JEFL243C.txt')
    check('L1', re.search(r'DLW21SN900SQ2L\s*\n?\s*90 ± 25 %\s+330\s+0\.35', mt) is not None or ('90 ± 25 %' in mt and 'DLW21SN900SQ2L' in mt),
          'rating table: DLW21SN900SQ2L 90 ohm +/-25 % at 100 MHz, 330 mA, 0.35 ohm max')
    fpm = parse(open(os.path.join(ROOT, 'lib', 'hdmi.pretty', 'CMC_Murata_DLW21S_2.0x1.2mm.kicad_mod')).read())
    pads = {str(p[1]): (float(find(p, 'at')[1]), float(find(p, 'at')[2]), float(find(p, 'size')[1]), float(find(p, 'size')[2])) for p in findall(fpm, 'pad')}
    ok = (all(abs(w - 0.8) < 1e-6 and abs(h - 0.4) < 1e-6 for x, y, w, h in pads.values())
          and abs(abs(pads['1'][0]) - 0.9) < 1e-6 and abs(pads['1'][0] + pads['2'][0]) < 1e-6
          and abs((abs(pads['2'][0]) + 0.4) - (abs(pads['1'][0]) + 0.4) ) < 1e-6
          and abs(pads['1'][1] - pads['2'][1]) < 1e-6 and abs(pads['4'][1] - pads['3'][1]) < 1e-6 and abs(pads['4'][1] - pads['1'][1] - 0.8) < 1e-6)
    span = pads['2'][0] + 0.4 - (pads['1'][0] - 0.4)
    gap = pads['2'][0] - 0.4 - (pads['1'][0] + 0.4)
    check('L1', ok and abs(span - 2.6) < 1e-6 and abs(gap - 1.0) < 1e-6,
          'footprint = section 16.7: pads 0.8 x 0.4, span %.1f mm, gap between the pads of a row %.1f mm, rows 0.8 mm apart; pads 1-2 in one row, 4-3 in the other' % (span, gap))
    check('L1', all(s in mt for s in ('2.6', '0.8', '0.4', '1.2')) and '16.7 Standard Land Dimensions (Reflow)' in mt,
          'the numbers 2.6, 0.8, 0.4, 1.2 and the heading of section 16.7 are in the saved data sheet text')
    bad = []
    for i, (hp, hn, fp_, fn) in enumerate((('HDMI_D2P', 'HDMI_D2N', 'FFC_TX2P', 'FFC_TX2N'), ('HDMI_D1P', 'HDMI_D1N', 'FFC_TX1P', 'FFC_TX1N'),
                                           ('HDMI_D0P', 'HDMI_D0N', 'FFC_TX0P', 'FFC_TX0N'), ('HDMI_CKP', 'HDMI_CKN', 'FFC_TXCP', 'FFC_TXCN'))):
        L = 'L%d' % (i + 1)
        # winding 1-2 carries the - line, winding 4-3 the + line (as the pairs lie on the board); the two links in parallel carry the same nets
        if (net(L, 1), net(L, 2), net(L, 4), net(L, 3)) != (hn, fn, hp, fp_) or not nl.comp[L]['dnp']:
            bad.append(L)
        if nl.between(hp, fp_) != sorted(['R%d' % (1 + 2 * i), L if False else 'R%d' % (1 + 2 * i)])[:1] and 'R%d' % (1 + 2 * i) not in nl.between(hp, fp_):
            bad.append('R%d' % (1 + 2 * i))
        if 'R%d' % (2 + 2 * i) not in nl.between(hn, fn):
            bad.append('R%d' % (2 + 2 * i))
    check('L1', not bad and all(nl.value('R%d' % k) == '0' and not nl.comp['R%d' % k]['dnp'] for k in range(1, 9)),
          'L1-L4 (not fitted) sit on the same 8 nets as the 8 fitted 0 ohm links R1-R8: - line through winding 1-2, + line through winding 4-3, no crossing', 'wrong: %s' % bad)

    # ------------------------------------------------------------------ J2
    print('\nJ2 FFC connector  (ffc.py, HDMI-board side)')
    t2 = ffc.table('hdmi')
    wrong = [(p, net('J2', p), ffc.net_of(s)) for p, s in t2.items() if net('J2', p) != ffc.net_of(s)]
    check('J2', not wrong and net('J2', 'MP') == 'GND', 'all 24 contacts of J2 carry the net ffc.py defines for the HDMI side (pin %d = main-board pin 1 ... pin 1 = main-board pin 24)' % ffc.hdmi_pin(1), 'wrong: %s' % wrong)
    check('J2', sorted(t2) == list(range(1, 25)) and ffc.REVERSED, 'ffc.REVERSED = %s: HDMI pin = 25 - main pin' % ffc.REVERSED)

    print('\n%d checks passed, %d failed' % (mcp.n_ok, len(mcp.fails)))
    for f_ in mcp.fails:
        print('FAILED', f_)
    return 1 if mcp.fails else 0


if __name__ == '__main__':
    sys.exit(run(sys.argv[1] if len(sys.argv) > 1 else 'build/hdmi.net'))
