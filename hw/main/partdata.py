"""Pin tables of every multi-pin part on the main board, typed from the makers' data sheets.

One table per part: PARTS[name] = dict(doc=..., pins=[(pin number, pin name, KiCad electrical type, side)], ...).
gen_symbols.py draws the KiCad symbols from these tables, tools/check_parts.py compares each table with the text of
the saved data sheet (docs/refs/...) and with the exported netlist. `side` only places the pin on the symbol
(L/R/T/B); it carries no electrical meaning.

Data sheets (all saved under docs/refs/hw/ unless noted; the ADV7513 and Si5351 documents are in docs/refs/ctrl/):

  ADV7513    Analog Devices ADV7513 Rev. B, Figure 2 "Pin Configuration" (page 6 of 12) and Table 3 "Pin Function
             Descriptions" (pages 6-7). Package: 64-lead LQFP_EP, 12 mm x 12 mm incl. leads, 10 mm body, 0.5 mm
             pitch, exposed pad 5.2 mm square (Outline Dimensions, page 9).
  GW2A18     Gowin GW2A-LV18PG256: the maker's package data /opt/gowin/IDE/data/device/GW2A-18C/PBGA256.json (ball
             name, bank, type, configuration function), and UG111-2.2.6E Table 3-4 (power / ground balls of PG256).
             The symbol is generated from the JSON; tools/check_parts.py compares the power balls with UG111.
  EM638325   Etron EM638325 Rev. 3.2 (Aug 2015), Figure 1 "Pin Assignment (Top View)", page 2; ISSI IS42S32200L
             Rev. C (06/23/2023), "PIN CONFIGURATIONS, 86 pin TSOP - Type II for x32", page 3: IDENTICAL pin for pin.
  W25Q128JV   Winbond W25Q128JV Rev. I, Figure 1a: 8-pin SOIC 208-mil.
  Si5351A    Skyworks Si5351-B Rev. 1.3, Table 20 "Si5351A 10-MSOP Pin Descriptions", page 33.
  PCM1808    TI PCM1808 SLES177B, section 5 "Pin Configuration and Functions", page 3 (14-pin TSSOP, PW).
  TPD12S016  TI TPD12S016 SLLSE96F, section 5 "Pin Configuration and Functions" "Pin Functions" table, page 4 (PW =
             24-pin TSSOP; the RKT column is the QFN and is not used).
  TLV62569   TI TLV62569 (DBV, SOT-23-5): "Pin Functions" table, page 3.
  TLV75518P  TI TLV755P family, SBVS320D, DBV (SOT-23-5) "Pin Functions" table, page 3.
  74LVC16244A  Nexperia/NXP 74LVC16244A Rev. 13 (see the long comment in gen_symbols.py of hw/clip): Table 2 and Fig 4.
"""
import json
import os

HERE = os.path.dirname(os.path.abspath(__file__))
PBGA256_JSON = '/opt/gowin/IDE/data/device/GW2A-18C/PBGA256.json'

# ---------------------------------------------------------------------------------------------------------------
# ADV7513 (LQFP-64-EP)
# ---------------------------------------------------------------------------------------------------------------
_adv_rows = [
    # number, name, type, side
    (2, 'VSYNC', 'input', 'L'), (64, 'HSYNC', 'input', 'L'), (63, 'DE', 'input', 'L'), (53, 'CLK', 'input', 'L'),
]
# D23..D16 = pins 37..44, D15..D8 = 45,46,47,48,49,50,52,54, D7..D0 = 55..62   ("37 to 50, 52, 54 to 62" = D[23:0])
_dpins = list(range(37, 51)) + [52] + list(range(54, 63))
assert len(_dpins) == 24
ADV_D = {23 - i: n for i, n in enumerate(_dpins)}     # D23 = 37 ... D0 = 62
_adv_rows += [(ADV_D[b], 'D%d' % b, 'input', 'L') for b in range(23, -1, -1)]
_adv_rows += [(3, 'SPDIF', 'input', 'L'), (4, 'MCLK', 'input', 'L'), (5, 'I2S0', 'input', 'L'),
              (6, 'I2S1', 'input', 'L'), (7, 'I2S2', 'input', 'L'), (8, 'I2S3', 'input', 'L'),
              (9, 'SCLK', 'input', 'L'), (10, 'LRCLK', 'input', 'L')]
_adv_rows += [(17, 'TXC-', 'output', 'R'), (18, 'TXC+', 'output', 'R'), (20, 'TX0-', 'output', 'R'),
              (21, 'TX0+', 'output', 'R'), (23, 'TX1-', 'output', 'R'), (24, 'TX1+', 'output', 'R'),
              (26, 'TX2-', 'output', 'R'), (27, 'TX2+', 'output', 'R'),
              (16, 'HPD', 'input', 'R'), (22, 'PD', 'input', 'R'), (28, 'INT', 'open_collector', 'R'),
              (36, 'SDA', 'bidirectional', 'R'), (35, 'SCL', 'bidirectional', 'R'),
              (34, 'DDCSDA', 'bidirectional', 'R'), (33, 'DDCSCL', 'bidirectional', 'R'),
              (30, 'CEC', 'bidirectional', 'R'), (32, 'CEC_CLK', 'input', 'R'), (14, 'R_EXT', 'passive', 'R')]
_adv_rows += [(1, 'DVDD', 'power_in', 'T'), (11, 'DVDD', 'power_in', 'T'), (31, 'DVDD', 'power_in', 'T'),
              (51, 'DVDD', 'power_in', 'T'), (12, 'PVDD', 'power_in', 'T'), (13, 'BGVDD', 'power_in', 'T'),
              (15, 'AVDD', 'power_in', 'T'), (19, 'AVDD', 'power_in', 'T'), (25, 'AVDD', 'power_in', 'T'),
              (29, 'DVDD_3V', 'power_in', 'T'), (65, 'EPAD', 'power_in', 'B')]
ADV7513 = dict(name='ADV7513BSWZ', ref='U', fp='Package_QFP:LQFP-64-1EP_10x10mm_P0.5mm_EP5x5mm',
               desc='Analog Devices ADV7513 225 MHz HDMI transmitter, 64-lead LQFP_EP (12 mm incl. leads, 0.5 mm '
                    'pitch, exposed pad 5.2 mm square = ground)',
               ds='https://www.analog.com/media/en/technical-documentation/data-sheets/ADV7513.pdf',
               doc='ctrl/wb_adv7513.txt Rev. B pp. 6-7 (Figure 2, Table 3)', pins=_adv_rows)

# ---------------------------------------------------------------------------------------------------------------
# SDRAM: Etron EM638325TS-6G = ISSI IS42S32200L-6TLI (86-pin TSOP-II, 0.5 mm pitch), 64 Mbit = 512K x 32 x 4 banks
# ---------------------------------------------------------------------------------------------------------------
_sd = {1: 'VDD', 2: 'DQ0', 3: 'VDDQ', 4: 'DQ1', 5: 'DQ2', 6: 'VSSQ', 7: 'DQ3', 8: 'DQ4', 9: 'VDDQ', 10: 'DQ5',
       11: 'DQ6', 12: 'VSSQ', 13: 'DQ7', 14: 'NC', 15: 'VDD', 16: 'DQM0', 17: 'WE#', 18: 'CAS#', 19: 'RAS#',
       20: 'CS#', 21: 'NC', 22: 'BA0', 23: 'BA1', 24: 'A10/AP', 25: 'A0', 26: 'A1', 27: 'A2', 28: 'DQM2',
       29: 'VDD', 30: 'NC', 31: 'DQ16', 32: 'VSSQ', 33: 'DQ17', 34: 'DQ18', 35: 'VDDQ', 36: 'DQ19', 37: 'DQ20',
       38: 'VSSQ', 39: 'DQ21', 40: 'DQ22', 41: 'VDDQ', 42: 'DQ23', 43: 'VDD', 44: 'VSS', 45: 'DQ24', 46: 'VSSQ',
       47: 'DQ25', 48: 'DQ26', 49: 'VDDQ', 50: 'DQ27', 51: 'DQ28', 52: 'VSSQ', 53: 'DQ29', 54: 'DQ30',
       55: 'VDDQ', 56: 'DQ31', 57: 'NC', 58: 'VSS', 59: 'DQM3', 60: 'A3', 61: 'A4', 62: 'A5', 63: 'A6',
       64: 'A7', 65: 'A8', 66: 'A9', 67: 'CKE', 68: 'CLK', 69: 'NC', 70: 'NC', 71: 'DQM1', 72: 'VSS', 73: 'NC',
       74: 'DQ8', 75: 'VDDQ', 76: 'DQ9', 77: 'DQ10', 78: 'VSSQ', 79: 'DQ11', 80: 'DQ12', 81: 'VDDQ',
       82: 'DQ13', 83: 'DQ14', 84: 'VSSQ', 85: 'DQ15', 86: 'VSS'}
SDRAM_PINS = _sd


def _sd_type(n):
    if n == 'NC':
        return 'no_connect'
    if n in ('VDD', 'VDDQ', 'VSS', 'VSSQ'):
        return 'power_in'
    if n.startswith('DQ') and not n.startswith('DQM'):
        return 'bidirectional'
    return 'input'


_sd_rows = []
for _n in sorted(_sd):
    # left column = chip pins 1..43 (left side of the figure), right column = 86..44 (right side), as the figure
    _sd_rows.append((_n, _sd[_n], _sd_type(_sd[_n]), 'L' if _n <= 43 else 'R'))
SDRAM = dict(name='EM638325TS-6G', ref='U', fp='main:TSOP-II-86_22.22x10.16mm_P0.5mm',
             desc='Etron EM638325TS-6G 64 Mbit (512K x 32 x 4 bank) 3.3 V SDR SDRAM, 166 MHz, 86-pin TSOP-II 0.5 mm; '
                  'pin-for-pin identical to ISSI IS42S32200L-6TLI',
             ds='https://www.etron.com/en/products/EM638325TS_Detail.php',
             doc='hw/EM638325_etron_rev3.2.txt p.2 Fig 1; hw/IS42S32200L_issi.txt p.3', pins=_sd_rows)

# ---------------------------------------------------------------------------------------------------------------
# W25Q128JVSIQ (SOIC-8 208 mil)
# ---------------------------------------------------------------------------------------------------------------
W25Q128JV = dict(name='W25Q128JVSIQ', ref='U', fp='Package_SO:SOIC-8_5.275x5.275mm_P1.27mm',
                desc='Winbond W25Q128JV 128 Mbit 3 V SPI flash, SOIC-8 208 mil',
                ds='https://www.winbond.com/hq/product/code-storage-flash-memory/serial-nor-flash/',
                doc='hw/W25Q128JV_winbond.txt Figure 1a',
                pins=[(1, '/CS', 'input', 'L'), (2, 'DO(IO1)', 'bidirectional', 'L'),
                      (3, '/WP(IO2)', 'bidirectional', 'L'), (4, 'GND', 'power_in', 'B'),
                      (5, 'DI(IO0)', 'bidirectional', 'R'), (6, 'CLK', 'input', 'R'),
                      (7, '/HOLD,/RESET(IO3)', 'bidirectional', 'R'), (8, 'VCC', 'power_in', 'T')])

# ---------------------------------------------------------------------------------------------------------------
# Si5351A-B-GT (10-MSOP)
# ---------------------------------------------------------------------------------------------------------------
SI5351A = dict(name='Si5351A-B-GT', ref='U', fp='Package_SO:MSOP-10_3x3mm_P0.5mm',
               desc='Skyworks Si5351A-B-GT I2C programmable 3-output clock generator, 10-MSOP',
               ds='https://www.skyworksinc.com/-/media/Skyworks/SL/documents/public/data-sheets/Si5351-B.pdf',
               doc='ctrl/si5351.txt Rev. 1.3 Table 20 (p.33)',
               pins=[(2, 'XA', 'passive', 'L'), (3, 'XB', 'passive', 'L'), (4, 'SCL', 'input', 'L'),
                     (5, 'SDA', 'bidirectional', 'L'), (10, 'CLK0', 'output', 'R'), (9, 'CLK1', 'output', 'R'),
                     (6, 'CLK2', 'output', 'R'), (1, 'VDD', 'power_in', 'T'), (7, 'VDDO', 'power_in', 'T'),
                     (8, 'GND', 'power_in', 'B')])

# ---------------------------------------------------------------------------------------------------------------
# PCM1808PWR (14-pin TSSOP)
# ---------------------------------------------------------------------------------------------------------------
PCM1808 = dict(name='PCM1808PWR', ref='U', fp='Package_SO:TSSOP-14_4.4x5mm_P0.65mm',
               desc='TI PCM1808 24-bit 96 kHz stereo ADC, 5 V analog / 3.3 V digital, TSSOP-14',
               ds='https://www.ti.com/lit/ds/symlink/pcm1808.pdf', doc='hw/pcm1808.txt p.3 Pin Functions',
               pins=[(14, 'VINR', 'input', 'L'), (13, 'VINL', 'input', 'L'), (1, 'VREF', 'passive', 'L'),
                     (12, 'FMT', 'input', 'L'), (11, 'MD1', 'input', 'L'), (10, 'MD0', 'input', 'L'),
                     (6, 'SCKI', 'input', 'R'), (7, 'LRCK', 'bidirectional', 'R'), (8, 'BCK', 'bidirectional', 'R'),
                     (9, 'DOUT', 'output', 'R'), (3, 'VCC', 'power_in', 'T'), (4, 'VDD', 'power_in', 'T'),
                     (2, 'AGND', 'power_in', 'B'), (5, 'DGND', 'power_in', 'B')])

# ---------------------------------------------------------------------------------------------------------------
# TPD12S016PW (24-pin TSSOP)  -- used on the HDMI board; defined here so both boards share one table
# ---------------------------------------------------------------------------------------------------------------
TPD12S016 = dict(name='TPD12S016PWR', ref='U', fp='Package_SO:TSSOP-24_4.4x7.8mm_P0.65mm',
                 desc='TI TPD12S016 HDMI transmit-side companion: 5 V load switch, DDC/CEC/HPD level shifters, '
                      'ESD clamps, TSSOP-24 (PW)',
                 ds='https://www.ti.com/lit/ds/symlink/tpd12s016.pdf', doc='hw/tpd12s016.txt p.4 Pin Functions',
                 pins=[(1, 'CEC_A', 'bidirectional', 'L'), (2, 'SCL_A', 'bidirectional', 'L'),
                       (3, 'SDA_A', 'bidirectional', 'L'), (4, 'HPD_A', 'output', 'L'),
                       (5, 'LS_OE', 'input', 'L'), (12, 'CT_HPD', 'input', 'L'),
                       (7, 'CEC_B', 'bidirectional', 'R'), (8, 'SCL_B', 'bidirectional', 'R'),
                       (9, 'SDA_B', 'bidirectional', 'R'), (10, 'HPD_B', 'input', 'R'),
                       (13, '5V_OUT', 'power_out', 'R'),
                       (15, 'CLK-', 'passive', 'R'), (16, 'CLK+', 'passive', 'R'), (17, 'D0-', 'passive', 'R'),
                       (18, 'D0+', 'passive', 'R'), (20, 'D1-', 'passive', 'R'), (21, 'D1+', 'passive', 'R'),
                       (22, 'D2-', 'passive', 'R'), (23, 'D2+', 'passive', 'R'),
                       (24, 'VCCA', 'power_in', 'T'), (11, 'VCC5V', 'power_in', 'T'),
                       (6, 'GND', 'power_in', 'B'), (14, 'GND', 'power_in', 'B'), (19, 'GND', 'power_in', 'B')])

# ---------------------------------------------------------------------------------------------------------------
# TLV62569DBV (SOT-23-5 buck), TLV75518PDBV (SOT-23-5 LDO)
# ---------------------------------------------------------------------------------------------------------------
TLV62569 = dict(name='TLV62569DBVR', ref='U', fp='Package_TO_SOT_SMD:SOT-23-5',
                desc='TI TLV62569 2 A 1.5 MHz step-down converter, adjustable (FB 0.6 V), SOT-23-5',
                ds='https://www.ti.com/lit/ds/symlink/tlv62569.pdf', doc='hw/tlv62569.txt p.3 Pin Functions',
                pins=[(1, 'EN', 'input', 'L'), (4, 'VIN', 'power_in', 'L'), (3, 'SW', 'passive', 'R'),
                      (5, 'FB', 'input', 'R'), (2, 'GND', 'power_in', 'B')])
TLV75518 = dict(name='TLV75518PDBVR', ref='U', fp='Package_TO_SOT_SMD:SOT-23-5',
                desc='TI TLV75518P 500 mA LDO, 1.8 V fixed, SOT-23-5',
                ds='https://www.ti.com/lit/ds/symlink/tlv755p.pdf', doc='hw/TLV75518_ti.txt p.3 Pin Functions',
                pins=[(1, 'IN', 'power_in', 'L'), (3, 'EN', 'input', 'L'), (5, 'OUT', 'power_out', 'R'),
                      (4, 'NC', 'no_connect', 'R'), (2, 'GND', 'power_in', 'B')])

# ---------------------------------------------------------------------------------------------------------------
# GW2A-LV18PG256 from the maker's package file
# ---------------------------------------------------------------------------------------------------------------
CFG_PINS = {'TDI', 'TCK', 'TMS', 'TDO', 'READY', 'RECONFIG_N', 'MODE0', 'MODE1', 'MODE2', 'DONE', 'SCLK', 'MCLK/D4',
            'MCS_N/D5', 'SO/D1', 'SSPI_CS_N/D0', 'DOUT/WE_N', 'MI/D7', 'FASTRD_N/D3', 'MO/D6', 'DIN/CLKHOLD_N',
            'SI/D2'}


def ball_key(b):
    return (b[0], int(b[1:]))


def load_fpga():
    """ball -> dict(name, type, bank, cfg, ...) from the Gowin package data"""
    d = json.load(open(PBGA256_JSON))['PIN_DATA']
    return {p['INDEX']: p for p in d}


FPGA_BALLS = load_fpga()
assert len(FPGA_BALLS) == 256


def fpga_pin_name(p):
    if p['TYPE'] == 'I/O':
        return p['NAME'] + ('/' + p['CFG'] if p.get('CFG') else '')
    return p['NAME']


def fpga_units():
    """unit number -> (unit name, [(ball, name, type)])  : 1..8 = bank 0..7, 9 = configuration, 10 = power"""
    units = {u: [] for u in range(1, 11)}
    for ball, p in sorted(FPGA_BALLS.items(), key=lambda kv: ball_key(kv[0])):
        name = fpga_pin_name(p)
        if p['TYPE'] == 'I/O':
            if p.get('CFG') in CFG_PINS:
                typ = {'TDO': 'output', 'MODE0': 'input', 'MODE1': 'input', 'MODE2': 'input', 'TCK': 'input',
                       'TMS': 'input', 'TDI': 'input'}.get(p['CFG'], 'bidirectional')
                units[9].append((ball, name, typ))
            else:
                units[p['BANK'] + 1].append((ball, name, 'bidirectional'))
        elif p['NAME'] == 'EXTR':
            units[10].append((ball, 'EXTR', 'passive'))
        else:
            units[10].append((ball, p['NAME'], 'power_in'))
    return units


FPGA_UNIT_NAMES = {u: 'BANK %d' % (u - 1) for u in range(1, 9)}
FPGA_UNIT_NAMES.update({9: 'CONFIG / JTAG', 10: 'POWER'})
FPGA = dict(name='GW2A-LV18PG256C8/I7', ref='U', fp='Package_BGA:BGA-256_17.0x17.0mm_Layout16x16_P1.0mm_Ball0.5mm_Pad0.4mm_NSMD',
            desc='Gowin GW2A-LV18PG256C8/I7 FPGA, PBGA256 17 x 17 mm 1.0 mm (LCSC C5799574); symbol generated from '
                 'Gowin PBGA256.json',
            ds='https://www.gowinsemi.com/en/support/database/')

# ---------------------------------------------------------------------------------------------------------------
# ALL tables used by the generic box-symbol drawer
# ---------------------------------------------------------------------------------------------------------------
BOXES = {'ADV7513': ADV7513, 'SDRAM_86': SDRAM, 'W25Q128JV': W25Q128JV, 'Si5351A': SI5351A, 'PCM1808': PCM1808,
         'TPD12S016': TPD12S016, 'TLV62569': TLV62569, 'TLV75518': TLV75518}
