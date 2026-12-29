# ================================================================ 01_hdmi
# HDMI socket board, revision A. Signal flow (cable side to socket side):
#   FFC J2  ->  [0 ohm link, or common-mode choke L1-L4 instead]  ->  TPD12S016 U1 (flow-through ESD clamp pads on the TMDS
#   lines) ->  HDMI type A socket J1.   TMDS nets on the socket side are HDMI_*, on the cable side FFC_* (same names as on the
#   main board, hw/main/ffc.py; REVERSED = True: main-board J3 pin n meets pin 25-n of J2).
# U1 = TI TPD12S016PWR (TSSOP-24 PW), pin table hw/main/partdata.TPD12S016 (SLLSE96F section 5, figure of the PW package;
# the CLK+/CLK- row of the pin-function table disagrees with the figure: the figure is used, see docs/SCHEMATIC_NOTES.md).
#   VCCA = +3V3 (from the FFC, the logic side voltage of the ADV7513 interface), VCC5V = +5V (from the FFC), 5V_OUT = HDMI +5V pin.
#   Data sheet 8.2.1 "Example 1: one control line": HPD_A is wired to LS_OE; CT_HPD is held high (here to VCCA) = load switch
#   and hot-plug path always enabled; 0.1 uF on VCCA, VCC5V and 5V_OUT. Internal pull-ups on SCL/SDA (to 5V_OUT) and CEC, pull-down
#   on HPD_B (data sheet 7.3.9: they conform to the HDMI specification), so none are fitted here.
# J1 = Amphenol 10029449-001RLF (footprint Connector_Video:HDMI_A_Amphenol_10029449-x01xLF_Horizontal; Amphenol drawing
# 10029449 rev Y covers x01x). Pins as HDMI 1.3 Table 4-1 (stock symbol Connector:HDMI_A).
import ffc

SH = '01_hdmi'

# ---- HDMI socket J1
j1 = {1: 'HDMI_D2P', 2: 'GND', 3: 'HDMI_D2N', 4: 'HDMI_D1P', 5: 'GND', 6: 'HDMI_D1N', 7: 'HDMI_D0P', 8: 'GND', 9: 'HDMI_D0N',
      10: 'HDMI_CKP', 11: 'GND', 12: 'HDMI_CKN', 13: 'HDMI_CEC', 14: None, 15: 'HDMI_SCL', 16: 'HDMI_SDA', 17: 'GND',
      18: 'HDMI_5V', 19: 'HDMI_HPD', 'SH': 'GND'}
put(SH, 0, 0, Part('J1', 'Connector:HDMI_A', 'HDMI_A', 'Connector_Video:HDMI_A_Amphenol_10029449-x01xLF_Horizontal', j1, fields=dict(
    MPN('Amphenol ICC', '10029449-001RLF'), LCSC='C428493',
    Description='HDMI type A receptacle, 19 pin, SMD right angle (LCSC C428493). Pins per HDMI 1.3 Table 4-1: 1/3 D2+/-, 4/6 D1+/-, 7/9 D0+/-, '
                '10/12 CLK+/-, 2/5/8/11 TMDS shields (GND), 13 CEC, 14 reserved (open), 15 SCL, 16 SDA, 17 DDC/CEC ground, 18 +5 V, 19 HPD; shell on GND')))

# ---- TPD12S016 U1
u1 = {1: 'FFC_CEC', 2: 'FFC_DDC_SCL', 3: 'FFC_DDC_SDA', 4: 'FFC_HPD', 5: 'FFC_HPD', 6: 'GND', 7: 'HDMI_CEC', 8: 'HDMI_SCL',
      9: 'HDMI_SDA', 10: 'HDMI_HPD', 11: '+5V', 12: '+3V3', 13: 'HDMI_5V', 14: 'GND', 15: 'HDMI_CKN', 16: 'HDMI_CKP',
      17: 'HDMI_D0N', 18: 'HDMI_D0P', 19: 'GND', 20: 'HDMI_D1N', 21: 'HDMI_D1P', 22: 'HDMI_D2N', 23: 'HDMI_D2P', 24: '+3V3'}
put(SH, 0, 0, Part('U1', 'hdmi:TPD12S016', 'TPD12S016PWR', partdata.TPD12S016['fp'], u1, fields=dict(
    MPN('Texas Instruments', 'TPD12S016PWR'), LCSC='C201665',
    Description='HDMI companion: 5 V load switch, DDC/CEC/HPD level shifters, ESD clamps, TSSOP-24 PW (LCSC C201665). '
                'VCCA = +3V3, VCC5V = +5V, CT_HPD high (always on), LS_OE = HPD_A (data sheet Example 1)')))
put(SH, 0, 0, cap('C1', '100n', '+3V3', 'GND', 'U1 VCCA decoupling (data sheet Figure 15: 0.1 uF)'))
put(SH, 0, 0, cap('C2', '100n50', '+5V', 'GND', 'U1 VCC5V decoupling (data sheet Figure 15: 0.1 uF)'))
put(SH, 0, 0, cap('C3', '100n50', 'HDMI_5V', 'GND', 'U1 5V_OUT / HDMI +5 V pin decoupling (data sheet Figure 15: 0.1 uF)'))
put(SH, 0, 0, cap('C4', '10u25', '+5V', 'GND', 'FFC +5 V bulk (decision by the capture agent: cable inductance, load switch inrush)'))

# ---- TMDS: one 0 ohm link per line (fitted), one common-mode choke footprint per pair (not fitted, same nets)
pairs = [('2', 'D2', 'HDMI_D2P', 'HDMI_D2N', 'FFC_TX2P', 'FFC_TX2N'),
         ('1', 'D1', 'HDMI_D1P', 'HDMI_D1N', 'FFC_TX1P', 'FFC_TX1N'),
         ('0', 'D0', 'HDMI_D0P', 'HDMI_D0N', 'FFC_TX0P', 'FFC_TX0N'),
         ('C', 'CLK', 'HDMI_CKP', 'HDMI_CKN', 'FFC_TXCP', 'FFC_TXCN')]
for i, (tx, name, hp, hn, fp_, fn) in enumerate(pairs):
    put(SH, 0, 0, res('R%d' % (1 + 2 * i), '0', hp, fp_, 'TMDS %s+ link (replace by choke L%d: remove R%d and R%d)' % (name, i + 1, 1 + 2 * i, 2 + 2 * i)))
    put(SH, 0, 0, res('R%d' % (2 + 2 * i), '0', hn, fn, 'TMDS %s- link' % name))
    put(SH, 0, 0, Part('L%d' % (i + 1), 'hdmi:CMC_DLW21S', 'DLW21SN900SQ2L', 'hdmi:CMC_Murata_DLW21S_2.0x1.2mm', {
        1: hp, 2: fp_, 4: hn, 3: fn}, dnp=True, fields=dict(
        MPN('Murata', 'DLW21SN900SQ2L'), LCSC='C97856',
        Description='Optional common-mode choke for TMDS %s, 90 ohm @ 100 MHz 330 mA 0805 (LCSC C97856), not fitted: the 0 ohm links R%d/R%d '
                    'carry the pair; to use the choke remove those two links and fit this part' % (name, 1 + 2 * i, 2 + 2 * i))))

# ---- FFC J2: the HDMI-board side of the shared table (pin 25-n of the main board's J3)
t = ffc.table('hdmi')
f = {p: ffc.net_of(sig) for p, sig in t.items()}
f['MP'] = 'GND'
put(SH, 0, 0, Part('J2', 'hdmi:FFC24_HDMI', 'FH12-24S-0.5SH(55)', 'Connector_FFC-FPC:Hirose_FH12-24S-0.5SH_1x24-1MP_P0.50mm_Horizontal', f, fields=dict(
    MPN('Hirose', 'FH12-24S-0.5SH(55)'), LCSC='C202112',
    Description='24-way 0.5 mm FFC connector to the main board, bottom contact, right angle (LCSC C202112). Pinout ffc.py, HDMI-board side: pin n here '
                'meets pin 25-n of the main board (straight same-side-contact cable, ffc.REVERSED)')))

# ---- test points
for i, net in enumerate(('+5V', '+3V3', 'HDMI_5V', 'FFC_HPD', 'GND')):
    put(SH, 0, 0, tp('TP%d' % (1 + i), net, '(HDMI board)'))

S.note(SH, 25.4, 22.86,
       'HDMI SOCKET BOARD rev A. J2 (FFC from the main board) -> 0 ohm links R1-R8 (or common-mode chokes L1-L4 instead, not fitted) -> U1 TPD12S016 -> HDMI socket J1.\n'
       'FFC pinout: hw/main/ffc.py, ONE table for both boards. The cable is a straight 24-way 0.5 mm FFC with contacts on the same side at both ends, so main-board J3 pin n meets J2 pin 25-n '
       '(ffc.REVERSED = True; hw/hdmi/tools/check_ffc.py reads both netlists and checks it). A ground contact sits on each side of every TMDS pair.\n'
       'U1: VCCA = +3V3, VCC5V = +5V from the FFC; CT_HPD tied to VCCA (always on); LS_OE tied to HPD_A (data sheet Example 1); CEC_A goes to the FFC (the main board leaves it unconnected in rev A, R305 DNP). '
       'DDC pull-ups, CEC pull-up and HPD pull-down are inside U1 (data sheet 7.3.9).\n'
       'TMDS pairs: 100 ohm differential; U1 pins are flow-through clamp pads: route the pair through the pad, no stub (data sheet 10.1). Socket J1 pin 14 (reserved) is open; the shell is on GND.')
