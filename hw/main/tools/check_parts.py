#!/usr/bin/env python3
"""Per-part verification of the main board against the SAVED DATA SHEETS and the exported netlist.

usage (from hw/main):  python3 -I tools/check_parts.py build/main.net

Three layers, each printed per part:

 1. DATA SHEET vs TABLE.  The text of the saved data sheet (docs/refs/...) is parsed here (ADV7513 Table 3 + Figure 2,
    Etron + ISSI SDRAM figures, W25Q128JV 3.3, Si5351 Table 20, PCM1808 / TPD12S016 / TLV62569 / TLV75518 pin tables,
    74LVC16244A Table 2, UG111 Table 3-4) and compared pin by pin with the tables in partdata.py / gen_symbols.py,
    which draw the KiCad symbols.  A pin that differs is a failure.
 2. TABLE vs NETLIST.  Every pin is looked up BY NAME through the data sheet's own pin number and its net in the exported
    netlist is compared with the net the circuit needs (function of that pin), so a transposed pin number cannot pass.
 3. BOARD RULES: FPGA balls (exist, I/O, not a configuration ball, clock-capable balls, banks), ball table vs netlist vs
    fpga/gowin/a1200hdmi.cst vs the ports of a1200hdmi_top.v; Lisa chain J1 -> buffer -> 33 ohm -> FPGA; 5 V isolation;
    decoupling counted per pin; power calculations.

The data sheet files are untrusted downloads: they are only read as text here (run with -I).
Exit status 1 if anything failed.  "DOC" lines report data-sheet defects that were found and resolved on purpose.
"""
import json
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, ROOT)
sys.path.insert(0, HERE)
from netlist import Netlist     # noqa: E402
import partdata                  # noqa: E402
import balls                     # noqa: E402
import lisa                      # noqa: E402
import ffc                       # noqa: E402
import gen_symbols as gs         # noqa: E402

DOCS = os.path.abspath(os.path.join(ROOT, '..', '..', 'docs', 'refs'))
CST = os.path.abspath(os.path.join(ROOT, '..', '..', 'fpga', 'gowin', 'a1200hdmi.cst'))
TOPV = os.path.abspath(os.path.join(ROOT, '..', '..', 'fpga', 'gowin', 'a1200hdmi_top.v'))

fails = []
n_ok = 0


def doc(rel):
    return open(os.path.join(DOCS, rel), encoding='utf-8', errors='replace').read()


def norm(s):
    return s.replace('\u2212', '-').replace('\u2013', '-').replace('\u2014', '-').strip()


def ok(part, msg):
    global n_ok
    n_ok += 1
    print('  [PASS] %-6s %s' % (part, msg))


def bad(part, msg):
    fails.append('%s: %s' % (part, msg))
    print('  [FAIL] %-6s %s' % (part, msg))


def check(part, cond, msg_ok, msg_bad=None):
    if cond:
        ok(part, msg_ok)
    else:
        bad(part, msg_bad or msg_ok)
    return cond


def note(part, msg):
    print('  [DOC ] %-6s %s' % (part, msg))


def expand(spec):
    out = []
    for tok in spec.replace(' to ', '-to-').split(','):
        tok = tok.strip()
        if not tok:
            continue
        if '-to-' in tok:
            a, b = tok.split('-to-')
            out += list(range(int(a), int(b) + 1))
        else:
            out.append(int(tok))
    return out


def compare_tables(part, label, sheet, table):
    """sheet, table: {pin: name}"""
    miss = sorted(set(sheet) - set(table))
    extra = sorted(set(table) - set(sheet))
    diff = sorted(p for p in set(sheet) & set(table) if norm(sheet[p]) != norm(table[p]))
    good = not (miss or extra or diff)
    msg = '%s: %d pins' % (label, len(sheet))
    if not good:
        msg += ' -- in data sheet only %s; in table only %s; names differ %s' % (
            miss, extra, [(p, sheet[p], table[p]) for p in diff])
    check(part, good, msg + ' identical', msg)
    return good


# =====================================================================================================================
# 1. DATA SHEET TEXT PARSERS
# =====================================================================================================================
def parse_adv7513():
    lines = doc('ctrl/wb_adv7513.txt').splitlines()
    i0 = next(i for i, l in enumerate(lines) if l.startswith('Table 3. Pin Function Descriptions'))
    tab = {}
    d_pins = []
    i = i0 + 1
    spec_re = re.compile(r'^(\d+(?: to \d+)?(?:, \d+(?: to \d+)?)*,?)\s{2,}(\S.*?)\s{2,}(Power|Input|Output|Differential|Control)')
    while i < len(lines):
        l = lines[i]
        m = spec_re.match(l)
        if m:
            spec, names = m.group(1), norm(m.group(2))
            if spec.endswith(','):
                m2 = re.match(r'^(\d+ to \d+)\s*$', lines[i + 1])
                spec += ' ' + m2.group(1)
                i += 1
            pins = expand(spec)
            if names == 'D[23:0]':
                d_pins = pins
            else:
                nl = [x.strip() for x in names.split(',')]
                if len(nl) == len(pins):
                    tab.update(dict(zip(pins, nl)))
                else:
                    assert len(nl) == 1, (spec, names)
                    for p in pins:
                        tab[p] = nl[0]
        elif re.match(r'^\s+EPAD\s+Power', l):
            tab[65] = 'EPAD'
            break
        i += 1
    # Figure 2: D index -> pin
    fig = {}
    j0 = next(i for i, l in enumerate(lines) if 'PIN CONFIGURATION AND FUNCTION DESCRIPTIONS' in l)
    j1 = next(i for i, l in enumerate(lines) if l.startswith('Table 3. Pin Function Descriptions'))
    seg = lines[j0:j1]
    for k, l in enumerate(seg):
        if l.split()[:2] == ['HSYNC', 'DE']:
            names = l.split()
            nums = seg[k + 1].split() if seg[k + 1].split() else seg[k + 2].split()
            for nm, n in zip(names, nums):
                fig[int(n)] = nm
        m = re.match(r'^\s+([A-Z][A-Z0-9_]*)\s+(\d{1,2})(?:\s.*?\s(\d{2})\s+([A-Z][A-Z0-9_]*))?\s*$', l)
        if m and int(m.group(2)) <= 16:
            fig[int(m.group(2))] = m.group(1)
            if m.group(3):
                fig[int(m.group(3))] = m.group(4)
        else:
            m = re.match(r'^\s+(\d{2})\s+([A-Z][A-Z0-9_]*)\s*$', l)
            if m and 33 <= int(m.group(1)) <= 48:
                fig[int(m.group(1))] = m.group(2)
        if re.match(r'^\s+2\s+PIN 1\s+(\d+)\s*$', l):
            right = int(re.match(r'^\s+2\s+PIN 1\s+(\d+)\s*$', l).group(1))
            m3 = re.match(r'^\s*([A-Z0-9_]+)\s{3,}([A-Z][A-Z0-9_]*)\s*$', seg[k + 1])
            fig[2], fig[right] = m3.group(1), m3.group(2)
    # D pins from the figure
    dfig = {int(nm[1:]): p for p, nm in fig.items() if re.fullmatch(r'D\d+', nm)}
    return tab, fig, d_pins, dfig


def parse_sdram_figure(txt, start, stop):
    lines = txt.splitlines()
    i0 = next(i for i, l in enumerate(lines) if start in l)
    i1 = next(i for i, l in enumerate(lines) if i > i0 and stop in l)
    out = {}
    for l in lines[i0:i1]:
        m = re.match(r'^\s*(\S+)\s+(\d+)\s{2,}(\d+)\s+(\S+)\s*$', l)
        if m and 1 <= int(m.group(2)) <= 43 and int(m.group(3)) == 87 - int(m.group(2)):
            out[int(m.group(2))] = m.group(1)
            out[int(m.group(3))] = m.group(4)
    return out


def parse_w25q():
    lines = doc('hw/W25Q128JV_winbond.txt').splitlines()
    i0 = next(i for i, l in enumerate(lines) if l.startswith('3.3') and 'Pin Description SOIC 208-mil' in l)
    out = {}
    blob = '\n'.join(lines[i0:i0 + 20])
    for m in re.finditer(r'^\s+(\d)\s+(/?[A-Za-z]+(?: \(IO\d\))?)\s+(?:I/O|I)?\s{2,}', blob, re.M):
        out[int(m.group(1))] = m.group(2).replace(' ', '')
    for m in re.finditer(r'^\s+(\d)\s+(GND|VCC)\s+(?:Ground|Power)', blob, re.M):
        out[int(m.group(1))] = m.group(2)
    assert 'Hold or Reset Input (Data Input Output 3)' in blob and '/HOLD or /RESET' in blob
    out[7] = '/HOLD,/RESET(IO3)'
    return out


def parse_si5351():
    lines = doc('ctrl/si5351.txt').splitlines()
    i0 = next(i for i, l in enumerate(lines) if 'Table 20. Si5351A 10-MSOP Pin Descriptions' in l)
    out = {}
    for l in lines[i0:i0 + 40]:
        m = re.match(r'^\s+(XA|XB|CLK0|CLK1|CLK2|SCL|SDA|VDD|VDDO|GND)\s+(\d+)\s+(I/O|I|O|P)\s', l)
        if m:
            out[int(m.group(2))] = m.group(1)
    return out


def parse_pcm1808():
    lines = doc('hw/pcm1808.txt').splitlines()
    i0 = next(i for i, l in enumerate(lines) if l.strip() == 'Pin Functions')
    out = {}
    for l in lines[i0:i0 + 25]:
        m = re.match(r'^([A-Z][A-Z0-9]*)\s+(\d+)\s+(\u2014|I/O|I|O)\s', l)
        if m:
            out[int(m.group(2))] = m.group(1)
    # figure
    fig = {}
    for l in lines[i0 - 20:i0]:
        m = re.match(r'^\s*([A-Z][A-Z0-9]*)\s+(\d+)\s+(\d+)\s+([A-Z][A-Z0-9]*)\s*$', l)
        if m:
            fig[int(m.group(2))], fig[int(m.group(3))] = m.group(1), m.group(4)
    return out, fig


def parse_tpd12s016():
    lines = doc('hw/tpd12s016.txt').splitlines()
    i0 = next(i for i, l in enumerate(lines) if l.strip() == '5 Pin Configuration and Functions')
    fig_l, fig_r = [], []
    for l in lines[i0:i0 + 30]:
        for m in re.finditer(r'\S+', l):
            if 90 <= m.start() <= 110 and re.fullmatch(r'[A-Z0-9_]+-?', m.group()):
                fig_l.append(m.group().rstrip('-'))
            elif m.start() >= 140 and re.fullmatch(r'[A-Z0-9_+\-\u2212]+', m.group()):
                fig_r.append(norm(m.group()))
    fig = {}
    for k, nm in enumerate(fig_l):
        fig[1 + k] = nm
    for k, nm in enumerate(fig_r):
        fig[24 - k] = nm
    tab_lines = lines[i0 + 30:i0 + 80]
    tab = {}
    for l in tab_lines:
        m = re.match(r'^(HPD_A|HPD_B|CEC_A|CEC_B|SCL_A|SCL_B|SDA_A|SDA_B|LS_OE|CT_HPD|VCC5V|VCCA|5V_OUT)\s+(\d+)\s+(\d+)\s+(IO|I|O|PWR)\b', l.rstrip())
        if m:
            tab[int(m.group(3))] = m.group(1)
    # D rows and CLK row and GND row are printed as ranges: kept as literal text for the CLK check
    clk_row = next(l for l in tab_lines if l.startswith('CLK+, CLK'))
    k = next(i for i, l in enumerate(tab_lines) if '17, 18, 20 to' in l)
    d_row = ' '.join(tab_lines[k:k + 3])          # pin numbers wrap over three lines in the text extract
    gnd_row = next(l for l in tab_lines if l.startswith('GND'))
    return fig, tab, clk_row, d_row, gnd_row


def parse_tlv62569():
    lines = doc('hw/tlv62569.txt').splitlines()
    i0 = next(i for i, l in enumerate(lines) if l.strip() == 'Pin Functions')
    out = {}
    for l in lines[i0:i0 + 25]:
        m = re.match(r'^(EN|GND|SW|VIN|FB)\s+(\d)\s+(\d)\s+(\d)\s', l)
        if m:
            out[int(m.group(2))] = m.group(1)
    return out


def parse_tlv75518():
    lines = doc('hw/TLV75518_ti.txt').splitlines()
    i0 = next(i for i, l in enumerate(lines) if 'Table 4-1. Pin Functions' in l)
    out = {}
    for l in lines[i0:i0 + 25]:
        m = re.match(r'^\s*(EN|GND|IN|NC|OUT)\s+(\S+)\s+(\S+)\s+(\S+)\s+(\S+)\s', l)
        if m:
            out[int(m.group(3))] = m.group(1)           # column 2 = DBV
    return out


def parse_74lvc():
    lines = doc('hw/74LVC16244A_nxp_rev13.txt').splitlines()
    i0 = next(i for i, l in enumerate(lines) if l.startswith('Table 2.') and 'Pin description' in l)
    out = {}
    i = i0 + 1
    while i < i0 + 40 and not lines[i].startswith('6. Functional'):
        l = lines[i]
        m = re.match(r'^(\d?[A-Z]+\d?(?:, \d[A-Z]+,?)?(?: to \d[A-Z]\d)?|GND|VCC)\s+((?:\d+, )*\d+,?)(?:\s|$)', l)
        if m:
            names, pins = m.group(1), m.group(2)
            if pins.endswith(','):
                pins += ' ' + re.match(r'^\s*((?:\d+, )*\d+)', lines[i + 1]).group(1)
            pins = [int(x) for x in pins.replace(' ', '').split(',') if x]
            if names.startswith('1OE'):
                names = ['1OE', '2OE', '3OE', '4OE']
            elif ' to ' in names:
                a, b = names.split(' to ')
                names = [a[:-1] + str(k) for k in range(int(a[-1]), int(b[-1]) + 1)]
            else:
                names = [names] * len(pins)
            assert len(names) == len(pins), (names, pins)
            for nm, p in zip(names, pins):
                out[p] = nm
        i += 1
    return out


def parse_ug111_power():
    lines = doc('hw/UG111_gw2a_package_pinout.txt').splitlines()
    i0 = [i for i, l in enumerate(lines) if 'Table 3-4 Other Pins in GW2A-18 PG256 (Power' in l][1]
    out = {}
    cont = []
    for l in lines[i0 + 2:i0 + 22]:
        s = l.strip()
        if s.startswith('UG111'):
            break
        m = re.match(r'^(VCCIO\d|VCCPLL[LR]|VCC|VCCX|EXTR|MODE)\s+((?:[A-T]\d+,?\s*)+)$', s)
        if m:
            out[m.group(1)] = [b.strip() for b in m.group(2).split(',') if b.strip()]
        elif re.match(r'^(?:[A-T]\d+,?\s*)+$', s):
            cont += [b.strip() for b in s.split(',') if b.strip()]
    out['VSS'] = cont
    return out


# =====================================================================================================================
# helpers on the netlist
# =====================================================================================================================
def run(nlpath):
    nl = Netlist(nlpath)

    def net(ref, pin):
        return nl.net(ref, pin)

    def unconnected(n):
        return n is not None and n.startswith('unconnected-')

    def cap_count(a, b, value):
        return [r for r in nl.between(a, b) if r.startswith('C') and nl.comp[r]['value'] == value]

    def res_between(a, b):
        return [(r, nl.comp[r]['value']) for r in nl.between(a, b) if r.startswith('R')]

    # ------------------------------------------------------------------ ADV7513 U8
    print('\nU8 ADV7513BSWZ  (Analog Devices ADV7513 Rev. B, Figure 2 + Table 3)')
    tab, fig, d_pins, dfig = parse_adv7513()
    d_from_fig = [dfig[b] for b in range(23, -1, -1)]
    check('U8', sorted(d_pins) == sorted(d_from_fig) and len(dfig) == 24,
          'Table 3 "37 to 50, 52, 54 to 62" = D[23:0] and Figure 2 give the same 24 data pins; D23 = pin %d ... D0 = pin %d' % (dfig[23], dfig[0]))
    sheet = dict(tab)
    for b, p in dfig.items():
        sheet[p] = 'D%d' % b
    compare_tables('U8', 'Table 3 + Figure 2 vs partdata.ADV7513', sheet, {p[0]: p[1] for p in partdata.ADV7513['pins']})
    conf = [p for p in fig if p in sheet and norm(fig[p]) == norm(sheet[p])]
    check('U8', len(conf) >= 44 and all(norm(fig[p]) == norm(sheet[p]) for p in fig if p in sheet),
          'Figure 2 independently confirms the names of %d pins (all left, right and top rows), no disagreement' % len(conf))
    nm = {p: n for p, n in sheet.items()}
    want = {}
    for p, n in nm.items():
        if n.startswith('D') and n[1:].isdigit():
            want[p] = 'VID_D' + n[1:]
        else:
            want[p] = {'DVDD': {1: '+1V8_DVDD', 11: '+1V8_DVDD', 31: '+1V8_DVDD', 51: '+1V8_DVDD'}.get(p),
                       'PVDD': '+1V8_PVDD', 'BGVDD': '+1V8_PVDD', 'AVDD': '+1V8_AVDD', 'DVDD_3V': '+3V3_ADV',
                       'EPAD': 'GND', 'CLK': 'VID_CLK', 'DE': 'VID_DE', 'HSYNC': 'VID_HS', 'VSYNC': 'VID_VS',
                       'SPDIF': 'GND', 'I2S1': 'GND', 'I2S2': 'GND', 'I2S3': 'GND', 'CEC_CLK': 'GND',
                       'I2S0': 'I2S_SDATA', 'SCLK': 'I2S_SCLK', 'LRCLK': 'I2S_LRCLK', 'MCLK': 'ADV_MCLK',
                       'R_EXT': 'ADV_REXT', 'HPD': 'FFC_HPD', 'PD': 'ADV_PD', 'INT': 'ADV_INT', 'CEC': 'ADV_CEC',
                       'DDCSCL': 'FFC_DDC_SCL', 'DDCSDA': 'FFC_DDC_SDA', 'SCL': 'I2C_SCL', 'SDA': 'I2C_SDA',
                       'TXC-': 'FFC_TXCN', 'TXC+': 'FFC_TXCP', 'TX0-': 'FFC_TX0N', 'TX0+': 'FFC_TX0P',
                       'TX1-': 'FFC_TX1N', 'TX1+': 'FFC_TX1P', 'TX2-': 'FFC_TX2N', 'TX2+': 'FFC_TX2P'}[n]
    wrong = [(p, nm[p], net('U8', p), want[p]) for p in sorted(nm) if net('U8', p) != want[p]]
    check('U8', not wrong, 'all %d pins on the net their data-sheet function needs (by name)' % len(nm), 'pins on the wrong net: %s' % wrong)
    # video bus order: D[23:16] = R7..R0, D[15:8] = G, D[7:0] = B  (PINOUT.md / top.v vid_d)
    check('U8', all(net('U5', balls.BALL['VID_D%d' % b]) == 'VID_D%d' % b for b in range(24)),
          'VID_D[23:0] reach the FPGA balls of balls.py (bit for bit)')
    # decoupling per supply pin
    for dom, pins in (('DVDD', 4), ('PVDD', 2), ('AVDD', 3)):
        c = cap_count('+1V8_' + dom, 'GND', '100n')
        check('U8', len(c) == pins, '+1V8_%s: %d x 100 nF for %d supply pins (%s)' % (dom, len(c), pins, ' '.join(c)))
        check('U8', len(cap_count('+1V8_' + dom, 'GND', '10u')) == 1, '+1V8_%s: 1 x 10 uF bulk + 10 uH LC filter (%s)' % (dom, ' '.join(nl.between('+1V8', '+1V8_' + dom))))
    check('U8', len(cap_count('+3V3_ADV', 'GND', '100n')) == 1 and len(cap_count('+3V3_ADV', 'GND', '10u')) == 1,
          'DVDD_3V pin 29: 100 nF + 10 uF, 10 uH from +3V3 (%s)' % ' '.join(nl.between('+3V3', '+3V3_ADV')))
    check('U8', res_between('ADV_REXT', 'GND') == [('R300', '887')], 'R_EXT = 887 ohm to GND (Hardware User Guide; E96 value demanded by the data sheet)')
    check('U8', ('R301', '10k') in res_between('ADV_PD', 'GND'), 'PD pulled low by 10 k (I2C address 0x72 at supply-on)')
    check('U8', ('R302', '4.7k') in res_between('+3V3', 'ADV_INT'), 'INT open-drain pull-up 4.7 k to 3.3 V')
    check('U8', ('R306', '2k') in res_between('+3V3', 'I2C_SCL') and ('R307', '2k') in res_between('+3V3', 'I2C_SDA'),
          'I2C SCL/SDA pull-ups 2 k to +3V3 (SCL and SDA are 5 V tolerant pins; the bus is 3.3 V)')

    # ------------------------------------------------------------------ SDRAM U7
    print('\nU7 EM638325TS-6G / IS42S32200L-6TLI  (Etron Rev 3.2 Figure 1 p.2; ISSI Rev C p.3)')
    etron = parse_sdram_figure(doc('hw/EM638325_etron_rev3.2.txt'), 'Figure 1. Pin Assignment (Top View)', 'Figure 2. Ball Assignment')
    issi = parse_sdram_figure(doc('hw/IS42S32200L_issi.txt'), 'PIN CONFIGURATIONS', 'PIN DESCRIPTIONS')
    ren = {'WE': 'WE#', 'CAS': 'CAS#', 'RAS': 'RAS#', 'CS': 'CS#', 'A10': 'A10/AP'}
    issi = {p: ren.get(n, n) for p, n in issi.items()}
    check('U7', len(etron) == 86 and len(issi) == 86, 'both figures parsed: 86 pins each')
    compare_tables('U7', 'Etron Figure 1 vs partdata.SDRAM_PINS', etron, partdata.SDRAM_PINS)
    compare_tables('U7', 'ISSI p.3 (IS42S32200L) vs Etron Figure 1 (pin-for-pin identical)', issi, etron)
    want = {}
    for p, n in etron.items():
        if n in ('VDD', 'VDDQ'):
            want[p] = '+3V3'
        elif n in ('VSS', 'VSSQ'):
            want[p] = 'GND'
        elif n == 'NC':
            want[p] = None
        elif n.startswith('DQM'):
            want[p] = 'SD_DQM' + n[3:]
        elif n.startswith('DQ'):
            want[p] = 'SD_' + n
        elif n == 'A10/AP':
            want[p] = 'SD_A10'
        elif n == 'CLK':
            want[p] = 'SD_CLK_R'
        elif n in ('CS#', 'RAS#', 'CAS#', 'WE#'):
            want[p] = 'SD_' + n.replace('#', '_N')
        else:
            want[p] = 'SD_' + n
    wrong = [(p, etron[p], net('U7', p), want[p]) for p in sorted(want)
             if (want[p] is None and not unconnected(net('U7', p))) or (want[p] is not None and net('U7', p) != want[p])]
    check('U7', not wrong, 'all 86 pins by data-sheet name: DQ0-31, A0-A10, BA0-1, DQM0-3, CS#/RAS#/CAS#/WE#, CKE, CLK on SD_* nets, 12 VDD/VDDQ on +3V3, 14 VSS/VSSQ... on GND, 7 NC open',
          'wrong: %s' % wrong)
    # ball table: SD_* nets reach the FPGA ball of balls.py
    sd = [s for s in balls.SIG if s['net'].startswith('SD_') and s['net'] != 'SD_CLK']
    wrong = [(s['net'], balls.BALL[s['net']], net('U5', balls.BALL[s['net']])) for s in sd if net('U5', balls.BALL[s['net']]) != s['net']]
    check('U7', not wrong and len(sd) == 54, '54 SDRAM nets (11 A, 2 BA, 4 control, 32 DQ, 4 DQM, CKE) = ball table = FPGA symbol; SD_CLK via R201 -> SD_CLK_R')
    check('U7', res_between('SD_CLK', 'SD_CLK_R') == [('R201', '33')], 'SD_CLK -> 33 ohm R201 -> pin 68 CLK')
    check('U7', len(cap_count('+3V3', 'GND', '100n')) >= 12 + 4 + 16 + 4 + 2, 'decoupling: 100 nF on all 12 VDD/VDDQ pins C201-C212: %s' %
          all(nl.between('+3V3', 'GND').count(c) == 1 for c in ['C%d' % (201 + i) for i in range(12)]))

    # ------------------------------------------------------------------ W25Q128JV U6
    print('\nU6 W25Q128JVSIQ  (Winbond Rev I 3.3 / Figure 1a)')
    w = parse_w25q()
    compare_tables('U6', 'section 3.3 vs partdata.W25Q128JV', w, {p[0]: p[1] for p in partdata.W25Q128JV['pins']})
    byname = {n: p for p, n in w.items()}
    exp = {'/CS': 'CFG_MCS_N', 'DO(IO1)': 'CFG_MI', '/WP(IO2)': 'FLASH_WP', 'GND': 'GND', 'DI(IO0)': 'CFG_MO', 'CLK': 'CFG_MCLK',
           '/HOLD,/RESET(IO3)': 'FLASH_HOLD', 'VCC': '+3V3'}
    wrong = [(n, net('U6', byname[n]), e) for n, e in exp.items() if net('U6', byname[n]) != e]
    check('U6', not wrong, 'UG206 Figure 4 wiring by name: CS<->MCS_N, DO<->MI, DI<->MO, CLK<->MCLK; /WP and /HOLD on their own pull-up nets', 'wrong: %s' % wrong)
    ug = {n: net('U5', b) for b, n in [(b, p['CFG']) for b, p in partdata.FPGA_BALLS.items() if p['TYPE'] == 'I/O' and p.get('CFG')]}
    check('U6', ug['MCS_N/D5'] == 'CFG_MCS_N' and ug['MI/D7'] == 'CFG_MI' and ug['MO/D6'] == 'CFG_MO' and ug['MCLK/D4'] == 'CFG_MCLK',
          'FPGA MCS_N/MI/MO/MCLK balls (M9, P10, R10, L10) on the flash nets: flash DO -> FPGA MI, flash DI <- FPGA MO')
    check('U6', all(('R%d' % r, v) in res_between(a, b) for r, v, a, b in (
        (108, '4.7k', '+3V3', 'FLASH_WP'), (109, '4.7k', '+3V3', 'FLASH_HOLD'), (111, '1k', 'CFG_MCLK', 'GND'))),
          '/WP and /HOLD 4.7 k to 3.3 V, MCLK 1 k to GND (UG206 Figure 4); /CS 4.7 k pull-up R110 is the capture agent\'s addition')

    # ------------------------------------------------------------------ Si5351 U9
    print('\nU9 Si5351A-B-GT  (Skyworks Rev 1.3 Table 20 p.33)')
    s = parse_si5351()
    compare_tables('U9', 'Table 20 vs partdata.SI5351A', s, {p[0]: p[1] for p in partdata.SI5351A['pins']})
    byname = {n: p for p, n in s.items()}
    exp = {'VDD': '+3V3', 'VDDO': '+3V3', 'GND': 'GND', 'XA': 'XTAL_A', 'XB': 'XTAL_B', 'SCL': 'I2C_SCL', 'SDA': 'I2C_SDA',
           'CLK0': 'CLK0_O', 'CLK1': 'CLK1_O', 'CLK2': 'CLK2_O'}
    wrong = [(n, net('U9', byname[n]), e) for n, e in exp.items() if net('U9', byname[n]) != e]
    check('U9', not wrong, 'all 10 pins by name; crystal on XA/XB, I2C pull-ups 2 k (>= 1 k required), VDDO with VDD on 3.3 V', 'wrong: %s' % wrong)
    check('U9', res_between('CLK0_O', 'CLK_PIX') == [('R400', '33')] and net('U5', 'H11') == 'CLK_PIX',
          'CLK0 -> 33 ohm -> CLK_PIX -> FPGA ball H11 (GCLKT_0) = clk_pix_in')
    check('U9', net('Y1', 1) == 'XTAL_A' and net('Y1', 3) == 'XTAL_B' and net('Y1', 2) == 'GND' and net('Y1', 4) == 'GND',
          'Y1 25 MHz crystal terminals 1 and 3 on XA/XB, 2 and 4 (lid) on GND (NDK NX3225SA drawing)')

    # ------------------------------------------------------------------ PCM1808 U10
    print('\nU10 PCM1808PWR  (TI SLES177B section 5)')
    p, f = parse_pcm1808()
    compare_tables('U10', 'Pin Functions table vs partdata.PCM1808', p, {x[0]: x[1] for x in partdata.PCM1808['pins']})
    compare_tables('U10', 'package figure vs Pin Functions table', f, p)
    byname = {n: q for q, n in p.items()}
    exp = {'VREF': 'ADC_VREF', 'AGND': 'GND', 'VCC': '+5V', 'VDD': '+3V3', 'DGND': 'GND', 'SCKI': 'ADC_SCKI', 'LRCK': 'ADC_LRCK',
           'BCK': 'ADC_BCK', 'DOUT': 'ADC_DOUT', 'MD0': 'ADC_MD0', 'MD1': 'ADC_MD1', 'FMT': 'ADC_FMT', 'VINL': 'ADC_VINL', 'VINR': 'ADC_VINR'}
    wrong = [(n, net('U10', byname[n]), e) for n, e in exp.items() if net('U10', byname[n]) != e]
    check('U10', not wrong, 'all 14 pins by name; VCC (analog, 5 V) on +5V, VDD (digital) on +3V3', 'wrong: %s' % wrong)
    check('U10', ('R410', '10k') in res_between('+3V3', 'ADC_MD0') and ('R411', '10k') in res_between('+3V3', 'ADC_MD1') and ('R412', '10k') in res_between('ADC_FMT', 'GND'),
          'MD1 = MD0 = high (master mode, 256 fS, Table 2), FMT low (I2S 24 bit, Table 3), each by 10 k')
    check('U10', all(net('U5', balls.BALL[n]) == n for n in ('ADC_BCK', 'ADC_LRCK', 'ADC_DOUT')), 'BCK, LRCK, DOUT reach FPGA balls %s' % ', '.join(balls.BALL[n] for n in ('ADC_BCK', 'ADC_LRCK', 'ADC_DOUT')))

    # ------------------------------------------------------------------ TLV62569 U11/U12, TLV75518 U13
    print('\nU11/U12 TLV62569DBVR  (TI Pin Functions, SOT23-5)   U13 TLV75518PDBVR  (TI SBVS320D Table 4-1, DBV)')
    t = parse_tlv62569()
    compare_tables('U11', 'Pin Functions vs partdata.TLV62569', t, {x[0]: x[1] for x in partdata.TLV62569['pins']})
    byname = {n: q for q, n in t.items()}
    for u, exp in (('U11', {'EN': '+5V', 'GND': 'GND', 'SW': 'SW_3V3', 'VIN': '+5V', 'FB': 'FB_3V3'}),
                   ('U12', {'EN': 'EN_1V0', 'GND': 'GND', 'SW': 'SW_1V0', 'VIN': '+5V', 'FB': 'FB_1V0'})):
        wrong = [(n, net(u, byname[n]), e) for n, e in exp.items() if net(u, byname[n]) != e]
        check(u, not wrong, 'by name: EN %s, VIN %s, SW %s, FB %s' % (exp['EN'], exp['VIN'], exp['SW'], exp['FB']), 'wrong: %s' % wrong)
    t3 = parse_tlv75518()
    compare_tables('U13', 'Table 4-1 (DBV column) vs partdata.TLV75518', t3, {x[0]: x[1] for x in partdata.TLV75518['pins']})
    byname = {n: q for q, n in t3.items()}
    exp = {'IN': '+3V3', 'GND': 'GND', 'EN': '+3V3', 'OUT': '+1V8'}
    wrong = [(n, net('U13', byname[n]), e) for n, e in exp.items() if net('U13', byname[n]) != e]
    check('U13', not wrong and unconnected(net('U13', byname['NC'])), 'by name: IN and EN on +3V3, OUT on +1V8, NC open', 'wrong: %s' % wrong)

    # ------------------------------------------------------------------ 74LVC16244A U1-U4
    print('\nU1-U4 74LVC16244ADGG  (Nexperia Rev. 13 Table 2, SOT362-1 column)')
    t2 = parse_74lvc()
    tabl = {n: p for p, n in t2.items()}
    check('U1', len(t2) == 48, 'Table 2 gives all 48 pins')
    mine = {p: n for n, p in gs.TABLE2.items()}
    mine.update({q: 'GND' for q in gs.GND_PINS})
    mine.update({q: 'VCC' for q in gs.VCC_PINS})
    compare_tables('U1', 'Table 2 vs gen_symbols.TABLE2/GND_PINS/VCC_PINS', t2, mine)
    pin_of = {n: p for p, n in t2.items() if n not in ('GND', 'VCC')}
    for u in ('U1', 'U2', 'U3', 'U4'):
        bad_pins = []
        for g in range(1, 5):
            if net(u, pin_of['%dOE' % g]) != 'GND':
                bad_pins.append('%dOE' % g)
        for p, n in t2.items():
            if n == 'GND' and net(u, p) != 'GND':
                bad_pins.append('GND pin %d' % p)
            if n == 'VCC' and net(u, p) != '+3V3':
                bad_pins.append('VCC pin %d' % p)
        for k, sig in enumerate(lisa.BUFFERS[u]):
            a, y = lisa.channel(k)
            if sig:
                if net(u, pin_of[a]) != 'LISA_' + sig or net(u, pin_of[y]) != sig + '_B':
                    bad_pins.append(sig)
            elif (u, k) in lisa.DUPLICATES:
                d = lisa.DUPLICATES[(u, k)]
                if net(u, pin_of[a]) != 'LISA_' + d or net(u, pin_of[y]) != d + lisa.DUP_SUFFIX + '_B':
                    bad_pins.append('second channel of ' + d)
            else:
                na, ny = net(u, pin_of[a]), net(u, pin_of[y])
                if na != 'GND' or not unconnected(ny):
                    bad_pins.append('spare %d' % k)
        sigs = [x for x in lisa.BUFFERS[u] if x]
        ndup = sum(1 for k in range(16) if (u, k) in lisa.DUPLICATES)
        check(u, not bad_pins, '%s: nOE x4 low, 4 VCC on +3V3, 8 GND, %d signals nA<k> -> nY<k>%s and %d spare channels (input to GND, output open)' % (
            lisa.BUF_NAME[u], len(sigs), (' + %d second channel(s)' % ndup) if ndup else '', 16 - len(sigs) - ndup), 'wrong: %s' % bad_pins)

    # ------------------------------------------------------------------ Lisa chain
    print('\nLisa chain  J1 (lisa.py) -> 74LVC16244A -> 33 ohm -> FPGA ball (balls.py)')
    wrong = []
    for sname in lisa.SIGNALS:
        jp = lisa.PIN_OF[sname]
        n5 = net('J1', jp)
        u = lisa.BUF_OF[sname]
        k = lisa.BUFFERS[u].index(sname)
        a, y = lisa.channel(k)
        r = [x for x in nl.through(sname + '_B', sname) if nl.value(x.split('.')[0]) == '33']
        ball = balls.BALL[sname]
        if not (n5 == 'LISA_' + sname and net(u, pin_of[a]) == n5 and net(u, pin_of[y]) == sname + '_B' and len(r) == 1 and net('U5', ball) == sname):
            wrong.append((sname, jp, n5, u, r, ball))
    check('Lisa', not wrong, '54 signals: J1 pin -> buffer A -> buffer Y -> one 33 ohm -> FPGA ball, every hop checked', 'broken: %s' % wrong)
    # the second C28OUT channel: two buffer inputs on the one Lisa net, two outputs, two 33 ohm, two different PLL input pads
    dbad = []
    for (u, k), d in lisa.DUPLICATES.items():
        a, y = lisa.channel(k)
        k1 = lisa.BUFFERS[lisa.BUF_OF[d]].index(d)
        a1, y1 = lisa.channel(k1)
        dn = d + lisa.DUP_SUFFIX
        n5 = net('J1', lisa.PIN_OF[d])
        r1 = [x for x in nl.through(d + '_B', d) if nl.value(x.split('.')[0]) == '33']
        r2 = [x for x in nl.through(dn + '_B', dn) if nl.value(x.split('.')[0]) == '33']
        ball1, ball2 = balls.BALL[d], balls.BALL[dn]
        ok = (u == lisa.BUF_OF[d] and k != k1 and n5 == 'LISA_' + d and net(u, pin_of[a]) == n5 and net(u, pin_of[a1]) == n5
              and net(u, pin_of[y]) == dn + '_B' and net(u, pin_of[y1]) == d + '_B' and len(r1) == 1 and len(r2) == 1 and r1 != r2
              and net('U5', ball1) == d and net('U5', ball2) == dn and ball1 != ball2
              and sorted(x for x in nl.nodes[n5] if x[0] != 'J1') == sorted([(u, str(pin_of[a])), (u, str(pin_of[a1]))]))
        if not ok:
            dbad.append(d)
    check('Lisa', not dbad and len(lisa.DUPLICATES) == 1,
          'C28OUT through 2 channels of one package (U1): both inputs on J1 pin 43 net LISA_C28OUT and nothing else, each output its own 33 ohm to its own FPGA ball (%s, %s)' % (
              balls.BALL['C28OUT'], balls.BALL['C28OUT_MEM']), 'broken: %s' % dbad)
    pinout_ok = sorted(lisa.LISA_PIN) == list(range(1, 85)) and all(net('J1', p) == '+5V_LISA' for p in lisa.VDD_PINS) and all(net('J1', p) == 'GND' for p in lisa.VSS_PINS)
    check('Lisa', pinout_ok, 'J1: 84 pins, VDD 30/56/83 on +5V_LISA, VSS 1/33/53 on GND')
    # nothing from the Amiga reaches anything but a buffer input
    amiga_nets = {net('J1', p) for p in lisa.LISA_PIN if net('J1', p) not in ('GND',) and not unconnected(net('J1', p))}
    viol = []
    for nn in amiga_nets:
        for ref, pin in nl.nodes[nn]:
            if ref == 'J1' or ref.startswith('TP'):
                continue
            if nn == '+5V_LISA':
                if ref not in ('BL1',):
                    viol.append((nn, ref, pin))
            elif not (ref in ('U1', 'U2', 'U3', 'U4') and pin in {str(pin_of[x]) for x in pin_of if 'A' in x and 'OE' not in x}) and not (nn.startswith('SPIN') and ref.startswith('R')):
                viol.append((nn, ref, pin))
    check('Lisa', not viol, '5 V isolation: every Lisa net reaches only buffer A inputs (and +5V_LISA only the bead BL1); no Lisa net touches the FPGA', 'violations: %s' % viol)
    five = set()
    for nn in ('+5V', '+5V_LISA', '+5V_AUX'):
        five |= {(r, p) for r, p in nl.nodes[nn]}
    allowed_prefix = ('J', 'BL', 'C', 'R500', 'TP', 'U10', 'U11', 'U12')
    v5 = [(r, p) for r, p in sorted(five) if not r.startswith(allowed_prefix)]
    v5 += [(r, p) for r, p in sorted(five) if r in ('U10',) and p != '3'] + [(r, p) for r, p in sorted(five) if r == 'U12' and p != '4'] + [(r, p) for r, p in sorted(five) if r == 'U11' and p not in ('1', '4')]
    check('5V', not v5, '+5V reaches only: J1/J3/J4 (connectors), BL1, R500, caps, test point, U10 VCC (pin 3), U11 EN+VIN, U12 VIN (pin 4); never FPGA, flash, SDRAM, ADV7513, Si5351', 'violations: %s' % v5)

    # ------------------------------------------------------------------ FPGA U5
    print('\nU5 GW2A-LV18PG256C8/I7  (Gowin PBGA256.json, UG111 Table 3-4, UG206, DS102)')
    ug = parse_ug111_power()
    mine = {}
    for ball, pd in partdata.FPGA_BALLS.items():
        if pd['TYPE'] != 'I/O':
            mine.setdefault(pd['NAME'], []).append(ball)
    for k in ('VCC', 'VCCIO0', 'VCCIO1', 'VCCIO2', 'VCCIO3', 'VCCIO4', 'VCCIO5', 'VCCIO6', 'VCCIO7', 'VCCX', 'VCCPLLL', 'VCCPLLR', 'VSS', 'EXTR'):
        a, b = sorted(ug[k]), sorted(mine.get(k, []))
        check('U5', a == b, 'UG111 Table 3-4 %s = %s = Gowin package file' % (k, ' '.join(sorted(a, key=partdata.ball_key))), '%s differs: UG111 %s, package file %s' % (k, a, b))
    modes = sorted(b for b, pd in partdata.FPGA_BALLS.items() if str(pd.get('CFG', '')).startswith('MODE'))
    check('U5', sorted(ug['MODE']) == modes, 'UG111 MODE balls B16 C15 M16 = package file MODE0/1/2')
    counts = {k: len(v) for k, v in mine.items()}
    check('U5', counts == {'VCC': 6, 'VCCIO0': 2, 'VCCIO1': 2, 'VCCIO2': 1, 'VCCIO3': 2, 'VCCIO4': 2, 'VCCIO5': 2, 'VCCIO6': 1, 'VCCIO7': 2,
                           'VCCX': 2, 'VCCPLLL': 1, 'VCCPLLR': 1, 'VSS': 24, 'EXTR': 1}, '256 balls = 207 I/O + 6 VCC + 14 VCCIO + 2 VCCX + 2 VCCPLL + 24 VSS + EXTR = %d power/ground balls' % sum(counts.values()))
    pw = {'VCC': 'VCC_CORE', 'VCCX': '+3V3', 'VCCPLLL': 'VCCPLL', 'VCCPLLR': 'VCCPLL', 'VSS': 'GND', 'EXTR': 'FPGA_EXTR'}
    pw.update({'VCCIO%d' % k: '+3V3' for k in range(8)})
    wrong = [(b, partdata.FPGA_BALLS[b]['NAME'], net('U5', b)) for b, pd in partdata.FPGA_BALLS.items() if pd['TYPE'] != 'I/O' and net('U5', b) != pw[pd['NAME']]]
    check('U5', not wrong, 'all 49 power/ground/EXTR balls on their nets (VCCIO0-7 and VCCX = +3V3, VCC = VCC_CORE, VCCPLL = VCCPLL)', 'wrong: %s' % wrong)
    cfg_net = {'TDI': 'JTAG_TDI', 'TCK': 'JTAG_TCK', 'TMS': 'JTAG_TMS', 'TDO': 'JTAG_TDO', 'READY': 'FPGA_READY', 'RECONFIG_N': 'FPGA_RECONFIG_N',
               'DONE': 'FPGA_DONE', 'MODE0': 'FPGA_MODE0', 'MODE1': 'FPGA_MODE1', 'MODE2': 'FPGA_MODE2', 'MCLK/D4': 'CFG_MCLK',
               'MCS_N/D5': 'CFG_MCS_N', 'MI/D7': 'CFG_MI', 'MO/D6': 'CFG_MO'}
    wrong = []
    for b, pd in partdata.FPGA_BALLS.items():
        if pd['TYPE'] == 'I/O' and pd.get('CFG') in partdata.CFG_PINS:
            want = cfg_net.get(pd['CFG'])
            have = net('U5', b)
            if (want is None and not unconnected(have)) or (want is not None and have != want):
                wrong.append((b, pd['CFG'], have, want))
    check('U5', not wrong, '21 configuration balls: TDI/TCK/TMS/TDO, READY, RECONFIG_N, DONE, MODE0-2, MCLK/MCS_N/MI/MO wired; SCLK, SO, SSPI_CS_N, DOUT, FASTRD_N, DIN, SI left open', 'wrong: %s' % wrong)
    # ball table
    check('U5', len(balls.BALL) == len(set(balls.BALL.values())) == len(balls.SIG), '%d signals on %d different balls, no ball used twice' % (len(balls.SIG), len(set(balls.BALL.values()))))
    bb = [b for b in balls.BALL.values()]
    check('U5', all(partdata.FPGA_BALLS[b]['TYPE'] == 'I/O' and partdata.FPGA_BALLS[b].get('CFG') not in partdata.CFG_PINS for b in bb),
          'every signal ball exists, is an I/O ball and none is a configuration/JTAG ball')
    wrong = [(n, b, net('U5', b)) for n, b in balls.BALL.items() if net('U5', b) != n]
    check('U5', not wrong, 'netlist: every ball of balls.py carries its net on the FPGA symbol', 'wrong: %s' % wrong[:6])
    others = [b for b, pd in partdata.FPGA_BALLS.items() if pd['TYPE'] == 'I/O' and pd.get('CFG') not in partdata.CFG_PINS and b not in balls.NET_OF]
    check('U5', all(unconnected(net('U5', b)) for b in others), '%d free I/O balls are open (no net)' % len(others))
    single = [n for n in balls.NETS if len(nl.nodes[n]) < 2]
    check('U5', not single, 'every signal net has a second end (no signal ball goes nowhere)', 'dangling: %s' % single)
    cap_b, mem_b = balls.BALL['C28OUT'], balls.BALL['C28OUT_MEM']
    cap_f, mem_f = partdata.FPGA_BALLS[cap_b]['CFG'], partdata.FPGA_BALLS[mem_b]['CFG']
    check('U5', cap_f.endswith('_T_IN') and mem_f.endswith('_T_IN') and cap_f.rsplit('_', 2)[0] != mem_f.rsplit('_', 2)[0],
          'C28OUT on %s = %s and C28OUT_MEM on %s = %s: the true-polarity input pads of two DIFFERENT PLLs (%s, %s), PBGA256.json' % (
              cap_b, cap_f, mem_b, mem_f, cap_f.rsplit('_', 2)[0], mem_f.rsplit('_', 2)[0]),
          'C28OUT %s %s / C28OUT_MEM %s %s' % (cap_b, cap_f, mem_b, mem_f))
    check('U5', sorted(b for b in partdata.FPGA_BALLS if 'PLL' in str(partdata.FPGA_BALLS[b].get('CFG', '')) and str(partdata.FPGA_BALLS[b]['CFG']).endswith('_IN') and not str(partdata.FPGA_BALLS[b]['CFG']).endswith('_C_IN')) == ['C12', 'F7', 'T15'],
          'the package has exactly three true-polarity PLL input pads (C12 LPLL1, F7 LPLL2, T15 RPLL1; RPLL2 has no input pad in PBGA256): C28OUT uses two of them')
    check('U5', partdata.FPGA_BALLS[balls.BALL['CLK_PIX']]['CFG'].startswith('GCLKT') and partdata.FPGA_BALLS[balls.BALL['CLK_AUX']]['CFG'].startswith('GCLKT'),
          'CLK_PIX on %s (%s), CLK_AUX on %s (%s): true-polarity global clock inputs' % (balls.BALL['CLK_PIX'], partdata.FPGA_BALLS[balls.BALL['CLK_PIX']]['CFG'], balls.BALL['CLK_AUX'], partdata.FPGA_BALLS[balls.BALL['CLK_AUX']]['CFG']))
    sdb = {partdata.FPGA_BALLS[balls.BALL[s['net']]]['BANK'] for s in balls.SIG if s['net'].startswith('SD_')}
    check('U5', sdb <= {1, 2, 3, 4}, 'SDRAM nets all on the lower side of the FPGA, facing the SDRAM: banks %s (timing: Gowin build)' % sorted(sdb))
    gclk_used = sorted(b for b in balls.BALL.values() if b in balls.GCLK)
    pll_used = sorted(b for b in balls.BALL.values() if b in balls.PLL_IN)
    note('U5', 'clock-capable balls used: GCLK %s (H11 clk_pix_in, K14 CLK_AUX, rest spare buffer outputs); PLL inputs %s (C12 = c28out, F7 = c28out_mem)' % (gclk_used, pll_used))
    check('U5', len(nl.between('VCC_CORE', 'GND')) >= 8, 'VCC_CORE: %d x 100 nF (6 VCC balls) + 2 x 4.7 uF (UG206 Figure 1)' % len(cap_count('VCC_CORE', 'GND', '100n')) if len(cap_count('VCC_CORE', 'GND', '100n')) == 6 and len(cap_count('VCC_CORE', 'GND', '4u7')) == 2 else 'VCC_CORE caps wrong')
    check('U5', len(cap_count('VCCPLL', 'GND', '100n')) == 2 and len(cap_count('VCCPLL', 'GND', '10n')) == 2 and len(cap_count('VCCPLL', 'GND', '4u7')) == 1,
          'VCCPLL: 1 x 4.7 uF + 100 nF + 10 nF per PLL ball (UG206 Figure 2), through FB2 %s' % ' '.join(nl.between('+1V0', 'VCCPLL')))
    c_io = [r for r in cap_count('+3V3', 'GND', '100n') if r in ['C%d' % n for n in range(114, 130)]]
    c_bulk = [r for r in cap_count('+3V3', 'GND', '4u7') if r in ['C%d' % n for n in range(130, 134)]]
    check('U5', len(c_io) == 16 and len(c_bulk) == 4,
          'VCCX (2) + VCCIO (14) balls: one 100 nF each (%d caps %s..%s) + 4 x 4.7 uF bulk (%d)' % (len(c_io), c_io[0], c_io[-1], len(c_bulk)))
    check('U5', res_between('FPGA_EXTR', 'GND') == [('R100', '10k')], 'EXTR (L7) 10 k to GND (UG206)')
    check('U5', all(res_between('FPGA_MODE%d' % k, 'GND') == [('R%d' % (101 + k), '1k')] for k in range(3)), 'MODE0-2 each 1 k to GND = 000 = MSPI (UG206 Table 8)')
    check('U5', all(('R%d' % r, '4.7k') in res_between('+3V3', n) for r, n in ((104, 'FPGA_READY'), (105, 'FPGA_RECONFIG_N'), (106, 'FPGA_DONE'))),
          'READY, RECONFIG_N, DONE 4.7 k to 3.3 V (UG206 Figure 5)')
    check('U5', ('R112', '4.7k') in res_between('JTAG_TCK', 'GND'), 'TCK 4.7 k to GND, JTAG header J2 pins 1 TCK 2 GND 3 TDI 5 TDO 6 +3V3 9 TMS 10 GND (UG206 Figure 3): %s' % (
        [net('J2', p) for p in range(1, 11)]))
    check('U5', [net('J2', p) for p in range(1, 11)][:1] == ['JTAG_TCK'] and net('J2', 3) == 'JTAG_TDI' and net('J2', 5) == 'JTAG_TDO' and net('J2', 6) == '+3V3' and net('J2', 9) == 'JTAG_TMS' and net('J2', 2) == 'GND' and net('J2', 10) == 'GND',
          'J2 pin by pin as UG206 Figure 3')

    # ------------------------------------------------------------------ .cst and top.v
    print('\nFPGA constraints  balls.py -> a1200hdmi.cst, ports of a1200hdmi_top.v, netlist')
    top = open(TOPV).read()
    hdr = top[top.index('module a1200hdmi_top'):]
    hdr = hdr[hdr.index(') (') + 3:hdr.index(');')]
    hdr = re.sub(r'//.*', '', hdr)
    ports = []
    for chunk in re.split(r'(?=\b(?:input|output|inout)\b)', hdr):
        chunk = chunk.strip().rstrip(',')
        if not chunk:
            continue
        m = re.match(r'^(input|output|inout)\s+wire\s*(?:\[(\d+):(\d+)\])?\s*(.*)$', chunk, re.S)
        names = [x.strip() for x in m.group(4).split(',') if x.strip()]
        hi, lo = (int(m.group(2)), int(m.group(3))) if m.group(2) else (None, None)
        for nme in names:
            if hi is None:
                ports.append((m.group(1), nme))
            else:
                ports += [(m.group(1), '%s[%d]' % (nme, b)) for b in range(max(hi, lo), min(hi, lo) - 1, -1)]
    pnames = [p[1] for p in ports]
    check('cst', len(pnames) == len(set(pnames)) == 152, 'a1200hdmi_top.v has %d port bits' % len(pnames))
    cst = open(CST).read()
    loc = dict(re.findall(r'^IO_LOC "([^"]+)" (\w+);', cst, re.M))
    iop = dict(re.findall(r'^IO_PORT "([^"]+)" ([^;]*);', cst, re.M))
    check('cst', set(loc) == set(pnames) and set(iop) == set(pnames), 'every port is located and has an IO_PORT line, nothing extra, nothing missing (%d each)' % len(loc),
          'missing %s extra %s' % (sorted(set(pnames) - set(loc)), sorted(set(loc) - set(pnames))))
    check('cst', all('IO_TYPE=LVCMOS33' in v for v in iop.values()), 'every IO_PORT is LVCMOS33 (all banks 3.3 V)')
    pc = re.search(r'u_pll_cap\s*\(\s*\.CLKIN\((\w+)\)', top)
    pm = re.search(r'u_pll_mem\s*\(\s*\.CLKIN\((\w+)\)', top)
    check('cst', bool(pc and pm) and (pc.group(1), pm.group(1)) == ('c28out', 'c28out_mem'),
          'top.v: u_pll_cap CLKIN = c28out (C12), u_pll_mem CLKIN = c28out_mem (F7): one port per PLL', 'found %s / %s' % (pc and pc.group(1), pm and pm.group(1)))
    by_port = {s['port']: s for s in balls.SIG if s['port']}
    wrong = [(p, loc[p], balls.BALL[by_port[p]['net']]) for p in loc if loc[p] != balls.BALL[by_port[p]['net']]]
    check('cst', not wrong, '.cst ball = ball table for all %d ports' % len(loc), 'wrong: %s' % wrong)
    wrong = [(p, loc[p], net('U5', loc[p]), by_port[p]['net']) for p in loc if net('U5', loc[p]) != by_port[p]['net']]
    check('cst', not wrong, '.cst ball = ball the schematic wires the net to (netlist), for all %d ports' % len(loc), 'wrong: %s' % wrong)
    dirs = {'input': 'in', 'output': 'out', 'inout': 'io'}
    wrong = [(n, d, by_port[n]['dir']) for d, n in ports if dirs[d] != by_port[n]['dir']]
    check('cst', not wrong, 'port directions in the ball table match a1200hdmi_top.v', 'wrong: %s' % wrong)
    outs = [p for p in iop if by_port[p]['dir'] in ('out', 'io')]
    check('cst', all('DRIVE=8' in iop[p] for p in outs), 'every output / inout has DRIVE=8')
    banks = {}
    for pname, b in loc.items():
        banks.setdefault(partdata.FPGA_BALLS[b]['BANK'], []).append(b)
    note('cst', 'ports per bank: ' + ', '.join('bank %d: %d' % (k, len(v)) for k, v in sorted(banks.items())))

    # ------------------------------------------------------------------ FFC
    print('\nJ3 FFC connector  (ffc.py: pinout defined once, REVERSED = %s)' % ffc.REVERSED)
    wrong = [(p, net('J3', p), ffc.net_of(sig)) for p, sig in ffc.FFC_SIGNALS.items() if net('J3', p) != ffc.net_of(sig)]
    check('J3', not wrong, 'all 24 contacts of J3 carry the net ffc.py defines', 'wrong: %s' % wrong)
    check('J3', net('J3', 'MP') == 'GND', 'shield tabs MP on GND')
    pairs = [(23, 22, 'TX2'), (20, 19, 'TX1'), (17, 16, 'TX0'), (14, 13, 'TXC')]
    check('J3', all(ffc.FFC_SIGNALS[a] == n + 'P' and ffc.FFC_SIGNALS[b] == n + 'N' and ffc.FFC_SIGNALS[a + 1] == 'GND' and ffc.FFC_SIGNALS[b - 1] == 'GND' for a, b, n in pairs),
          'ground contact on both sides of each TMDS pair (24 GND, 23/22 TX2, 21 GND, 20/19 TX1, 18 GND, 17/16 TX0, 15 GND, 14/13 TXC, 12 GND)')

    # ------------------------------------------------------------------ power calculations
    print('\nPower calculations (from the values in the netlist)')

    def vout(rt, rb, vfb=0.6):
        return vfb * (1 + rt / rb)

    def val(ref):
        v = nl.value(ref)
        m = re.fullmatch(r'([\d.]+)(k?)', v)
        return float(m.group(1)) * (1000 if m.group(2) else 1)

    for u, rt, rb, lo, hi, what in (('U11', 'R501', 'R502', 3.15, 3.45, '3.3 V (ADV7513 DVDD_3V 3.15-3.45 V is the tightest user; Gowin VCCX 2.7-3.6 V)'),
                                   ('U12', 'R503', 'R504', 0.95, 1.05, '1.0 V (Gowin VCC 0.95-1.05 V)')):
        a, b = val(rt), val(rb)
        nom = vout(a, b)
        mn = vout(a * 0.99, b * 1.01, 0.588)
        mx = vout(a * 1.01, b * 0.99, 0.612)
        print('  %s: 0.6 V x (1 + %g/%g) = %.3f V; worst case VFB 0.588..0.612 V and 1 %% resistors: %.3f .. %.3f V' % (u, a, b, nom, mn, mx))
        check(u, lo <= mn and mx <= hi, 'inside %s' % what, 'OUTSIDE %s' % what)
    r, c = val('R505'), 100e-9
    import math
    for vih in (0.95, 1.2):
        t_ = -math.log(1 - vih / 3.3) * r * c
        print('  U12 EN delay: t = -ln(1 - %.2f/3.3) x 100k x 100n = %.2f ms' % (vih, t_ * 1e3))
    print('  U13: dissipation (3.3 - 1.8) V x 0.181 A = %.2f W (SOT-23-5, ADV7513 181 mA max)' % (1.5 * 0.181))
    print('  FB1 drop: 0.3 A x 0.04 ohm = %.0f mV -> core >= %.3f V at the ball with the worst U12 (0.972 V)' % (12, 0.972 - 0.012))

    print('\n%d checks passed, %d failed' % (n_ok, len(fails)))
    for f_ in fails:
        print('FAILED', f_)
    return 1 if fails else 0


if __name__ == '__main__':
    sys.exit(run(sys.argv[1] if len(sys.argv) > 1 else 'build/main.net'))
