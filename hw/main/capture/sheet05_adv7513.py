# ================================================================ 05_adv7513
# U8 = ADV7513BSWZ (LQFP-64-EP, LCSC C408901). Pin table: Analog Devices ADV7513 Rev. B, Figure 2 / Table 3 (docs/refs/ctrl/wb_adv7513.pdf),
# supply scheme and external parts: ADV7513 Hardware User's Guide (docs/refs/ctrl/wb_adv7513_hardware_user_guide.pdf).
# Video inputs: 24-bit RGB 4:4:4, D[23:16] = R, D[15:8] = G, D[7:0] = B (PINOUT.md). HDMI side: TMDS pairs, DDC, HPD, CEC go to the HDMI
# board over the 24-way FFC J3 (pinout ffc.py); the TPD12S016 and the HDMI socket are on that board.
# 5 V tolerance (ADV7513 Rev B Table 1 / Absolute Maximum Ratings): SDA, SCL, DDCSDA, DDCSCL, HPD, PD tolerate 5.5 V; every other input
# (D[23:0], CLK, DE, HSYNC, VSYNC, MCLK, I2S, SCLK, LRCLK, SPDIF, CEC_CLK, CEC) is limited to 3.63 V and is driven from 3.3 V here.
import ffc
import partdata
SH = '05_adv7513'

n = {}
for num, name, typ, side in partdata.ADV7513['pins']:
    n[num] = None
D = partdata.ADV_D
for b in range(24):
    n[D[b]] = 'VID_D%d' % b
n.update({53: 'VID_CLK', 63: 'VID_DE', 64: 'VID_HS', 2: 'VID_VS',
          3: 'GND', 4: 'ADV_MCLK', 5: 'I2S_SDATA', 6: 'GND', 7: 'GND', 8: 'GND', 9: 'I2S_SCLK', 10: 'I2S_LRCLK',
          14: 'ADV_REXT', 16: 'FFC_HPD', 22: 'ADV_PD', 28: 'ADV_INT', 30: 'ADV_CEC', 32: 'GND',
          33: 'FFC_DDC_SCL', 34: 'FFC_DDC_SDA', 35: 'I2C_SCL', 36: 'I2C_SDA',
          17: 'FFC_TXCN', 18: 'FFC_TXCP', 20: 'FFC_TX0N', 21: 'FFC_TX0P', 23: 'FFC_TX1N', 24: 'FFC_TX1P',
          26: 'FFC_TX2N', 27: 'FFC_TX2P',
          1: '+1V8_DVDD', 11: '+1V8_DVDD', 31: '+1V8_DVDD', 51: '+1V8_DVDD', 12: '+1V8_PVDD', 13: '+1V8_PVDD',
          15: '+1V8_AVDD', 19: '+1V8_AVDD', 25: '+1V8_AVDD', 29: '+3V3_ADV', 65: 'GND'})
assert all(v is not None for v in n.values()), [k for k, v in n.items() if v is None]
put(SH, 0, 0, Part('U8', 'main:ADV7513', 'ADV7513BSWZ', partdata.ADV7513['fp'], n, fields=dict(
    MPN('Analog Devices', 'ADV7513BSWZ'), LCSC='C408901',
    Description='ADV7513 225 MHz HDMI transmitter, LQFP-64-EP (LCSC C408901). I2C address 0x72 (PD low at supply-on). Exposed pad = ground')))

# R_EXT, PD, INT, HPD, CEC
put(SH, 0, 0, res('R300', '887', 'ADV_REXT', 'GND', 'ADV7513 R_EXT, 887 ohm 1 % (Hardware User Guide; sets the internal reference currents)'))
put(SH, 0, 0, res('R301', '10k', 'ADV_PD', 'GND', 'ADV7513 PD pull-down: PD low at supply-on selects I2C address 0x72; the FPGA ball ADV_PD may drive it later'))
put(SH, 0, 0, res('R302', '4.7k', '+3V3', 'ADV_INT', 'ADV7513 INT (open drain) pull-up to 3.3 V (data sheet: 2-5 k)'))
put(SH, 0, 0, res('R303', '10k', 'FFC_HPD', 'GND', 'HPD pull-down (Hardware User Guide: 10 k) so HPD reads low with the FFC unplugged'))
put(SH, 0, 0, res('R304', '0', 'ADV_CEC', 'GND', 'CEC unused in rev A: ADV7513 CEC pin tied to ground by this link (unused CEC to ground)'))
put(SH, 0, 0, res('R305', '0', 'ADV_CEC', 'FFC_CEC', 'CEC to the FFC: not fitted in rev A (remove R304 and fit this link to use CEC; CEC_CLK would then also need a clock)', dnp=True))
# I2C pull-ups: 2.0 k to +3V3 (ADV7513 data sheet: pull-up 2 k +/-10 %; FPGA and Si5351 are 3.3 V devices)
put(SH, 0, 0, res('R306', '2k', '+3V3', 'I2C_SCL', 'I2C SCL pull-up to 3.3 V (ADV7513 2 k; Si5351 >= 1 k)'))
put(SH, 0, 0, res('R307', '2k', '+3V3', 'I2C_SDA', 'I2C SDA pull-up to 3.3 V (ADV7513 2 k; Si5351 >= 1 k)'))

# 1.8 V supply filters: +1V8 -> 10 uH -> domain, 10 uF at the domain, 100 nF per supply pin
doms = [('DVDD', [1, 11, 31, 51], 'L301'), ('PVDD', [12, 13], 'L302'), ('AVDD', [15, 19, 25], 'L303')]
ci = 300
for dom, pins, lref in doms:
    net = '+1V8_' + dom
    put(SH, 0, 0, ind(lref, PT.L_10U, '+1V8', net, 'ADV7513 %s 1.8 V supply filter (Hardware User Guide Figure 21: LC filter per supply domain)' % dom))
    ci += 1
    put(SH, 0, 0, cap('C%d' % ci, '10u10', net, 'GND', 'ADV7513 %s domain bulk' % dom))
    for p in pins:
        ci += 1
        put(SH, 0, 0, cap('C%d' % ci, '100n', net, 'GND', 'ADV7513 %s pin %d decoupling' % (dom, p)))
put(SH, 0, 0, ind('L304', PT.L_10U, '+3V3', '+3V3_ADV', 'ADV7513 DVDD_3V (pin 29) supply filter'))
ci += 1
put(SH, 0, 0, cap('C%d' % ci, '10u10', '+3V3_ADV', 'GND', 'ADV7513 DVDD_3V bulk'))
ci += 1
put(SH, 0, 0, cap('C%d' % ci, '100n', '+3V3_ADV', 'GND', 'ADV7513 DVDD_3V pin 29 decoupling'))

# FFC connector J3 (main-board numbering = ffc.FFC_SIGNALS)
f = {}
for p, sig in ffc.FFC_SIGNALS.items():
    f[p] = ffc.net_of(sig)
f['MP'] = 'GND'
put(SH, 0, 0, Part('J3', 'main:FFC24_MAIN', 'FH12-24S-0.5SH(55)', 'Connector_FFC-FPC:Hirose_FH12-24S-0.5SH_1x24-1MP_P0.50mm_Horizontal', f, fields=dict(
    MPN('Hirose', 'FH12-24S-0.5SH(55)'), LCSC='C202112',
    Description='24-way 0.5 mm FFC connector to the HDMI board, bottom contact, right angle (LCSC C202112). Pinout ffc.py; cable is a straight FFC, '
                'so pin n here meets pin 25-n on the HDMI board (ffc.REVERSED)')))
put(SH, 0, 0, tp('TP301', 'FFC_HPD', '(HPD from the HDMI board, 3.3 V)'))

S.note(SH, 25.4, 22.86,
       'ADV7513 + FFC. Supplies (Hardware User Guide, Figure 21): +1V8 (sheet 07) through a 10 uH / 10 uF LC filter per domain: DVDD (pins 1, 11, 31, 51), PVDD + BGVDD (12, 13), AVDD (15, 19, 25); DVDD_3V (29) from +3V3 through 10 uH / 10 uF; 100 nF per supply pin. No sequencing required.\n'
       'R_EXT 887 ohm 1 %. PD: 10k pull-down (address 0x72). I2C: 2.0k pull-ups to +3V3. HPD 10k pull-down. Unused inputs (SPDIF, I2S1-3, CEC_CLK) tied to GND; CEC to GND by R304 (R305 DNP). MCLK to the FPGA (ball ADV_MCLK), not driven by the current RTL.\n'
       '5 V tolerant pins (data sheet): SDA, SCL, DDCSDA, DDCSCL, HPD, PD. All other ADV7513 pins are max 3.63 V and see 3.3 V logic. TMDS pairs, DDC, HPD, CEC and +5V / +3V3 / GND run over J3 to the HDMI board (TPD12S016 + HDMI socket).\n'
       'J3 pin numbers are the MAIN-board side of the FFC; the HDMI board connector uses pin 25-n (ffc.py, checked by hw/hdmi/tools/check_ffc.py).')
