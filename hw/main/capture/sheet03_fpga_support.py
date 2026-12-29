# ================================================================ 03_fpga_support
# Everything around U5 that is not a signal: decoupling and filters (UG206 "Power Filter", Figures 1 and 2), EXTR resistor,
# MODE straps, READY/RECONFIG_N/DONE pull-ups (UG206 Figure 5), MSPI flash (UG206 Figure 4), JTAG header (UG206 Figure 3),
# config LED. Sources: Gowin UG206-1.8.8E, UG290-2.9.2E, DS102-2.7.8E (saved in docs/refs/hw/).
import partdata
SH = '03_fpga_support'

# ---- VCC (core): 1.0 V rail -> ferrite bead -> VCC_CORE; 0.1 uF per VCC ball (6) + 2 x 4.7 uF (UG206 Fig 1: FB + 4.7 uF)
put(SH, 0, 0, bead('FB1', '+1V0', 'VCC_CORE', 'FPGA core supply filter, UG206 Figure 1'))
vcc = [b for b, p in partdata.FPGA_BALLS.items() if p['NAME'] == 'VCC']
vccio = [b for b, p in partdata.FPGA_BALLS.items() if p['NAME'].startswith('VCCIO')]
vccx = [b for b, p in partdata.FPGA_BALLS.items() if p['NAME'] == 'VCCX']
assert (len(vcc), len(vccio), len(vccx)) == (6, 14, 2)
n = 100
for b in sorted(vcc, key=partdata.ball_key):
    n += 1
    put(SH, 0, 0, cap('C%d' % n, '100n', 'VCC_CORE', 'GND', 'U5 VCC ball %s decoupling (UG206: 0.1 uF on every power pin)' % b))
for k in range(2):
    n += 1
    put(SH, 0, 0, cap('C%d' % n, '4u7', 'VCC_CORE', 'GND', 'U5 VCC bulk %d (UG206 Figure 1: 4.7 uF)' % (k + 1)))
# ---- VCCPLL: bead + 4.7 uF, 100 nF + 10 nF per PLL ball (UG206 Fig 2)
put(SH, 0, 0, bead('FB2', '+1V0', 'VCCPLL', 'FPGA PLL supply filter, UG206 Figure 2 (mh2029-221Y class)'))
n += 1
put(SH, 0, 0, cap('C%d' % n, '4u7', 'VCCPLL', 'GND', 'VCCPLL bulk (UG206 Figure 2: 4.7 uF)'))
for ball, nm in (('G10', 'VCCPLLL'), ('K7', 'VCCPLLR')):
    n += 1
    put(SH, 0, 0, cap('C%d' % n, '100n', 'VCCPLL', 'GND', '%s ball %s 100 nF (UG206 Figure 2)' % (nm, ball)))
    n += 1
    put(SH, 0, 0, cap('C%d' % n, '10n', 'VCCPLL', 'GND', '%s ball %s 10 nF (UG206 Figure 2)' % (nm, ball)))
# ---- VCCX (2 balls) and VCCIO (14 balls): 0.1 uF each, bulk on +3V3
for b in sorted(vccx, key=partdata.ball_key):
    n += 1
    put(SH, 0, 0, cap('C%d' % n, '100n', '+3V3', 'GND', 'U5 VCCX ball %s decoupling' % b))
for b in sorted(vccio, key=partdata.ball_key):
    n += 1
    put(SH, 0, 0, cap('C%d' % n, '100n', '+3V3', 'GND', 'U5 %s ball %s decoupling' % (partdata.FPGA_BALLS[b]['NAME'], b)))
for k in range(4):
    n += 1
    put(SH, 0, 0, cap('C%d' % n, '4u7', '+3V3', 'GND', 'U5 3.3 V bulk %d (VCCIO/VCCX)' % (k + 1)))
# ---- EXTR
put(SH, 0, 0, res('R100', '10k', 'FPGA_EXTR', 'GND', 'U5 EXTR ball L7 to GND, 1 % (UG206 "EXTR": 10 k, 1 %)'))
# ---- MODE straps (MODE[2:0] = 000 = MSPI, UG206 Table 8); weak internal pull-ups, so 1 k to GND
for k in range(3):
    put(SH, 0, 0, res('R%d' % (101 + k), '1k', 'FPGA_MODE%d' % k, 'GND', 'MODE%d = 0 (MSPI = 000, UG206 Table 8)' % k))
# ---- READY / RECONFIG_N / DONE pull-ups to the bank voltage (UG206 Figure 5, 4.7 k)
for k, nm in enumerate(('FPGA_READY', 'FPGA_RECONFIG_N', 'FPGA_DONE')):
    put(SH, 0, 0, res('R%d' % (104 + k), '4.7k', '+3V3', nm, '%s pull-up (UG206 Figure 5)' % nm))
put(SH, 0, 0, tp('TP120', 'FPGA_RECONFIG_N', '(short to GND to reload the bitstream)'))
# ---- config LED: DONE high -> Q1 on -> D5 lit
put(SH, 0, 0, Part('Q1', 'Transistor_FET:2N7002', '2N7002', 'Package_TO_SOT_SMD:SOT-23', {1: 'FPGA_DONE', 2: 'GND', 3: 'CFG_LED_K'}, fields=dict(
    MPN('Diodes Incorporated', '2N7002-7-F'), LCSC='C85049',
    Description='DONE indicator driver: gate = FPGA_DONE (VGS(th) 1.0-2.5 V, DONE = 3.3 V), SOT-23 pin 1 G, 2 S, 3 D. Pin numbers: Diodes DS11303 top view '
                'shows G/S/D without digits, numbered by the SOT-23 convention (UNVERIFIED digits)')))
put(SH, 0, 0, led('D5', 'yellow', 'CFG_LED_A', 'CFG_LED_K', 'FPGA configured (DONE high)'))
put(SH, 0, 0, res('R107', '1k', '+3V3', 'CFG_LED_A', 'D5 series resistor: (3.3 V - 2.1 V - about 0.1 V) / 1 k = 1.1 mA'))
# ---- MSPI flash U6 (UG206 Figure 4)
put(SH, 0, 0, Part('U6', 'main:W25Q128JV', 'W25Q128JVSIQ', 'Package_SO:SOIC-8_5.275x5.275mm_P1.27mm', {
    1: 'CFG_MCS_N', 2: 'CFG_MI', 3: 'FLASH_WP', 4: 'GND', 5: 'CFG_MO', 6: 'CFG_MCLK', 7: 'FLASH_HOLD', 8: '+3V3'}, fields=dict(
    MPN('Winbond', 'W25Q128JVSIQ'), LCSC='C97521',
    Description='128 Mbit SPI configuration flash, SOIC-8 208 mil (LCSC C97521). Pins as Winbond W25Q128JV Rev I Figure 1a')))
put(SH, 0, 0, res('R108', '4.7k', '+3V3', 'FLASH_WP', 'U6 /WP pull-up (UG206 Figure 4)'))
put(SH, 0, 0, res('R109', '4.7k', '+3V3', 'FLASH_HOLD', 'U6 /HOLD pull-up (UG206 Figure 4)'))
put(SH, 0, 0, res('R110', '4.7k', '+3V3', 'CFG_MCS_N', 'U6 /CS pull-up so that CS follows VCC while the FPGA pins are high-Z (decision by the capture agent; not in UG206 Figure 4)'))
put(SH, 0, 0, res('R111', '1k', 'CFG_MCLK', 'GND', 'MCLK pull-down, required by UG206 Figure 4 note'))
put(SH, 0, 0, cap('C160', '100n', '+3V3', 'GND', 'U6 VCC decoupling (UG206 Figure 4: 100 nF)'))
# ---- JTAG header J2 (UG206 Figure 3): 1 TCK, 2 GND, 3 TDI, 4 -, 5 TDO, 6 3V3, 7 -, 8 -, 9 TMS, 10 GND
put(SH, 0, 0, Part('J2', 'Connector_Generic:Conn_02x05_Odd_Even', 'JTAG', 'Connector_PinHeader_2.54mm:PinHeader_2x05_P2.54mm_Vertical', {
    1: 'JTAG_TCK', 2: 'GND', 3: 'JTAG_TDI', 4: None, 5: 'JTAG_TDO', 6: '+3V3', 7: None, 8: None, 9: 'JTAG_TMS', 10: 'GND'}, fields=dict(
    MPN('XFCN', 'PZ254V-12-10P'), LCSC='C492422',
    Description='JTAG header, 2x5 2.54 mm, pinout of Gowin UG206 Figure 3 (1 TCK, 2 GND, 3 TDI, 5 TDO, 6 VCC3P3, 9 TMS, 10 GND). Bench only: leave it off when the case is closed (keyboard clearance)')))
put(SH, 0, 0, res('R112', '4.7k', 'JTAG_TCK', 'GND', 'TCK to GND, UG206 Figure 3 (R1 4.7 k, accuracy not worse than 5 %)'))
put(SH, 0, 0, cap('C161', '100n', '+3V3', 'GND', 'JTAG header pin 6 supply decoupling (UG206 Figure 3 C1)'))

S.note(SH, 25.4, 22.86,
       'FPGA SUPPORT. Power filters per Gowin UG206 "Power Filter": VCC through FB1 (220 ohm@100 MHz 3 A, 40 mohm: 0.3 A x 0.04 = 12 mV) + 4.7 uF; VCCPLLL/R through FB2 + 4.7 uF + 100 nF + 10 nF per ball; 0.1 uF on EVERY power ball (6 VCC, 2 VCCX, 14 VCCIO, 2 VCCPLL).\n'
       'FB1 may be replaced by a 0 ohm link if the measured core voltage at the FPGA is below 0.95 V.\n'
       'Configuration: MODE[2:0] = 000 = MSPI (UG206 Table 8) via 1k to GND; READY, RECONFIG_N, DONE 4.7k to +3V3; flash U6 as UG206 Figure 4 (4.7k on /WP and /HOLD, 100 nF, 1k pull-down on MCLK) plus a 4.7k pull-up on /CS.\n'
       'JTAG J2 = UG206 Figure 3 (4.7k from TCK to GND, 100 nF on the VCC pin). The optional ESD part (SP3003-04XTG) is not fitted in rev A. D5 lights when DONE is high.\n'
       'To reload the bitstream: touch TP120 (RECONFIG_N) to GND for at least 25 ns.')
