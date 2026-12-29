# ================================================================ 07_power
# 5 V: from Lisa's three VDD pins (+5V_LISA) through ferrite bead BL1 (fitted) OR from the 2-pin aux header J4 through the 0 ohm
# link R500 (not fitted): FIT ONE OF THE TWO, NEVER BOTH. (A diode-OR was rejected: PCM1808 VCC needs >= 4.5 V and the TPD12S016
# VCC5V >= 4.5 V, a Schottky drop would break both.)
# 3.3 V: U11 TLV62569DBV buck (SOT-23-5), 1.0 V: U12 TLV62569DBV buck, 1.8 V: U13 TLV75518P LDO from 3.3 V.
# TLV62569 (TI, docs/refs/hw/tlv62569.pdf): VIN 2.5-5.5 V, VFB 0.588/0.6/0.612 V, VOUT = 0.6 V x (1 + R1/R2), 1.5 MHz, tSS 800 us typ
# (DBV), EN VIH 0.95-1.2 V / must not float, L 2.2 uH, Cout 10-47 uF, Cin >= 4.7 uF.
# Sequence (Gowin UG206 Table 2: VCC ramp 0.1-10 mV/us, VCCIO/VCCX ramp 0.01-100 mV/us, monotonic, all in range before configuration):
#   +5V -> U11 starts at once (EN = VIN): 3.3 V in 0.8 ms = 4.1 mV/us; U13 (EN = +3V3) follows the 3.3 V rail;
#   U12 (core, EN from +3V3 through 100k + 100n, VIH max 1.2 V): starts 3.4-4.5 ms after +3V3 exists, 1.0 V in 0.8 ms = 1.25 mV/us.
#   So VCCIO/VCCX are stable before VCC rises and the FPGA's power-on reset (VCC 0.8 V) releases only afterwards.
SH = '07_power'

put(SH, 0, 0, bead('BL1', '+5V_LISA', '+5V', 'Lisa 5 V input link (fit this OR R500, never both); 3 A, 40 mohm'))
put(SH, 0, 0, res('R500', '0', '+5V_AUX', '+5V', 'aux 5 V input link: NOT fitted; fit instead of BL1 to power the board from J4 (remove BL1 first)', dnp=True))
put(SH, 0, 0, Part('J4', 'Connector_Generic:Conn_01x02', 'AUX_5V', 'Connector_PinHeader_2.54mm:PinHeader_1x02_P2.54mm_Vertical', {1: '+5V_AUX', 2: 'GND'}, fields=dict(
    MPN('JXTCONN', 'PH2.54-1X2P-H25'), LCSC='C42431798',
    Description='Auxiliary 5 V input, pin 1 +5V_AUX, pin 2 GND; only used with R500 fitted and BL1 removed. Hand-fitted (LCSC C42431798)')))
put(SH, 0, 0, cap('C500', '10u25', '+5V', 'GND', '+5V input bulk 1 (U11 and U12 input; TLV62569 Cin >= 4.7 uF)'))
put(SH, 0, 0, cap('C501', '10u25', '+5V', 'GND', '+5V input bulk 2'))
put(SH, 0, 0, cap('C502', '100n50', '+5V', 'GND', '+5V input high-frequency'))

# ---- U11 3.3 V buck: 0.6 x (1 + 68k / 15k) = 3.32 V
put(SH, 0, 0, Part('U11', 'main:TLV62569', 'TLV62569DBVR', 'Package_TO_SOT_SMD:SOT-23-5', {1: '+5V', 2: 'GND', 3: 'SW_3V3', 4: '+5V', 5: 'FB_3V3'}, fields=dict(
    MPN('Texas Instruments', 'TLV62569DBVR'), LCSC='C141836',
    Description='3.3 V 2 A step-down converter, SOT-23-5 (LCSC C141836); EN tied to VIN')))
put(SH, 0, 0, ind('L500', PT.L_2U2, 'SW_3V3', '+3V3', '3.3 V buck inductor: dIL = 3.3 x (1 - 3.3/5) / (2.2 uH x 1.5 MHz) = 0.34 A'))
put(SH, 0, 0, res('R501', '68k', '+3V3', 'FB_3V3', '3.3 V FB divider top: Vout = 0.6 x (1 + 68k/15k) = 3.32 V'))
put(SH, 0, 0, res('R502', '15k', 'FB_3V3', 'GND', '3.3 V FB divider bottom'))
put(SH, 0, 0, cap('C503', '22u', '+3V3', 'GND', '+3V3 output 1 (TLV62569 Cout 10-47 uF)'))
put(SH, 0, 0, cap('C504', '22u', '+3V3', 'GND', '+3V3 output 2'))

# ---- U12 1.0 V buck: 0.6 x (1 + 20k / 30k) = 1.000 V, enable delayed from +3V3
put(SH, 0, 0, Part('U12', 'main:TLV62569', 'TLV62569DBVR', 'Package_TO_SOT_SMD:SOT-23-5', {1: 'EN_1V0', 2: 'GND', 3: 'SW_1V0', 4: '+5V', 5: 'FB_1V0'}, fields=dict(
    MPN('Texas Instruments', 'TLV62569DBVR'), LCSC='C141836',
    Description='1.0 V core supply step-down converter, SOT-23-5 (LCSC C141836); EN delayed from +3V3 by R505/C507')))
put(SH, 0, 0, ind('L501', PT.L_2U2, 'SW_1V0', '+1V0', '1.0 V buck inductor: dIL = 1.0 x (1 - 1.0/5) / (2.2 uH x 1.5 MHz) = 0.24 A'))
put(SH, 0, 0, res('R503', '20k', '+1V0', 'FB_1V0', '1.0 V FB divider top: Vout = 0.6 x (1 + 20k/30k) = 1.000 V'))
put(SH, 0, 0, res('R504', '30k', 'FB_1V0', 'GND', '1.0 V FB divider bottom'))
put(SH, 0, 0, res('R505', '100k', '+3V3', 'EN_1V0', 'U12 enable delay: EN reaches 1.2 V (VIH max) after 0.452 x 100k x 100n = 4.5 ms'))
put(SH, 0, 0, cap('C507', '100n', 'EN_1V0', 'GND', 'U12 enable delay capacitor'))
put(SH, 0, 0, cap('C505', '22u', '+1V0', 'GND', '+1V0 output 1 (TLV62569 table: 0.6-1.2 V use 2 x 22 uF)'))
put(SH, 0, 0, cap('C506', '22u', '+1V0', 'GND', '+1V0 output 2'))

# ---- U13 1.8 V LDO from +3V3 (TLV75518P: 1.8 V, 500 mA, dropout 380 mV at 500 mA)
put(SH, 0, 0, Part('U13', 'main:TLV75518', 'TLV75518PDBVR', 'Package_TO_SOT_SMD:SOT-23-5', {1: '+3V3', 2: 'GND', 3: '+3V3', 4: None, 5: '+1V8'}, fields=dict(
    MPN('Texas Instruments', 'TLV75518PDBVR'), LCSC='C2877863',
    Description='1.8 V 500 mA LDO, SOT-23-5 (LCSC C2877863); EN tied to IN. Dissipation (3.3 - 1.8) V x 0.18 A = 0.27 W')))
put(SH, 0, 0, cap('C508', '1u', '+3V3', 'GND', 'U13 input 1 uF (data sheet CIN 1 uF)'))
put(SH, 0, 0, cap('C509', '1u', '+1V8', 'GND', 'U13 output 1 uF (data sheet COUT 1-200 uF)'))
put(SH, 0, 0, cap('C510', '10u25', '+1V8', 'GND', '+1V8 bulk'))

# ---- test points
for i, net in enumerate(('+5V_LISA', '+5V', '+3V3', '+1V0', '+1V8', 'VCC_CORE', 'VCCPLL', 'GND', 'GND')):
    put(SH, 0, 0, tp('TP%d' % (501 + i), net, '(rail test point)'))

# ---- status LEDs: led[3:0] of a1200hdmi_top.v and a +3V3 power LED
put(SH, 0, 0, res('R510', '1k', '+3V3', 'PWR_LED_A', 'power LED series: (3.3 - 2.0) / 1 k = 1.3 mA'))
put(SH, 0, 0, led('D1', 'green', 'PWR_LED_A', 'GND', '+3V3 power LED'))
for k, (col, what) in enumerate((('green', 'LED0: HDMI chips programmed and SDRAM up'), ('green', 'LED1: Amiga sync found'),
                                 ('green', 'LED2: frame lock'), ('red', 'LED3: fault'))):
    put(SH, 0, 0, res('R%d' % (511 + k), '1k', 'LED%d' % k, 'LED%d_A' % k, 'LED%d series: (3.3 - 2.0) / 1 k = 1.3 mA (FPGA 8 mA drive)' % k))
    put(SH, 0, 0, led('D%d' % (6 + k), col, 'LED%d_A' % k, 'GND', what))

S.note(SH, 25.4, 22.86,
       'POWER. 5 V from Lisa VDD (30/56/83) via ferrite bead BL1; OR from J4 via R500 (not fitted). FIT ONE, NEVER BOTH. 5 V load: 3.3 V rail 0.7 A design x 3.3 / 5 / 0.9 = 0.51 A, 1.0 V 0.5 A x 1.0 / 5 / 0.9 = 0.11 A, PCM1808 ICC 11 mA max, HDMI sink 55 mA: 0.69 A.\n'
       '3.3 V: U11 TLV62569, L 2.2 uH, 68k/15k -> 3.32 V (3.20-3.44 V over VFB and resistor tolerance), 2 x 22 uF. 1.0 V: U12, 20k/30k -> 1.000 V (0.972-1.028 V), enable delayed 3.4-4.5 ms by R505/C507 so that VCCIO/VCCX are up before VCC (Gowin UG206 ramp rules).\n'
       '1.8 V: U13 TLV75518P from +3V3 (ADV7513: 142 mA typ, 181 mA max from 256 / 326 mW at 1.8 V). Test points on every rail (TP501-TP509). LEDs: D1 power, D6-D9 = FPGA led[0..3], D5 = DONE (sheet 03).')
