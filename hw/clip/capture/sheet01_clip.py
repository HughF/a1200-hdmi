# ================================================================ 01_clip  (the whole board)
# Stage-0 clip breakout for the A1200 HDMI project (docs/DESIGN_PLAN.md section 8, docs/PINOUT.md "Lisa socket taps").
# Capture fragment: it assumes the helpers of gen_capture.py (put, column, R, C,
# LED, MPN, Part, S and the R0402/R0603/C0603/C0805 footprint constants) and SH = '01_clip'.
#
#   Lisa (soldered on the A1200 motherboard) --J1 inverted PLCC-84 socket, 5 V side--> 4 x 74LVC16244A (3.3 V)
#   --33 ohm--> J2 (video group: U1, U2) / J3 (bus group: U3, U4) pin headers for an FPGA dev board.
# Rails: +5V from Lisa's three VDD pins (or J4), +3V3 from U5 (AP2112K-3.3). Grounds: Lisa's three VSS pins.
#
# Net names: LISA_<name> = 5 V side (J1 pin -> buffer input); <name>_B = buffer output before the 33 ohm;
# <name> = 3.3 V side at the header.
#
# Datasheets used: Nexperia 74LVC16244A/74LVCH16244A Rev. 13 (7 Feb 2014): pin table in gen_symbols.py; VCC 1.2-3.6 V,
# 5.5 V tolerant inputs, nOE active low. Diodes AP2112 DS39724 Rev. 2-2 (June 2017): typical application circuit
# CIN = COUT = 1.0 uF ceramic (X7R/X5R), EN high = on (1.5 V min, 6.0 V max, 3 Mohm pull-down), VIN 2.5-6.0 V,
# 600 mA min, dropout 250 mV typ at 600 mA, theta-JA 184 C/W (SOT25).
import lisa
import gen_symbols as gs      # the 74LVC16244A pin table (datasheet transcription + its source)

SH = '01_clip'
FP_J1 = 'clip:PLCC-84_SMD-Socket_Inverted'
FP_TSSOP48 = 'Package_SO:TSSOP-48_6.1x12.5mm_P0.5mm'
FP_HDR40 = 'Connector_PinHeader_2.54mm:PinHeader_2x20_P2.54mm_Vertical'
FP_HDR2 = 'Connector_PinHeader_2.54mm:PinHeader_1x02_P2.54mm_Vertical'
FP_TP = 'TestPoint:TestPoint_Pad_D1.5mm'

# ---------------------------------------------------------------- J1: the Lisa socket (all pins passive: we only listen)
j1 = {}
for pin, name in lisa.LISA_PIN.items():
    if name == 'VDD':
        j1[pin] = '+5V'
    elif name == 'VSS':
        j1[pin] = 'GND'
    elif name in lisa.SIGNALS:
        j1[pin] = 'LISA_' + name
    else:
        j1[pin] = None          # not tapped: D0-D15, WIDE, MDAT, MLD_, SCLK, C14O, SOG, BRST_, C28M
put(SH, 0, 0, Part('J1', 'clip:Lisa_PLCC84', 'Lisa PLCC-84', FP_J1, j1, fields=dict(
    Manufacturer='Generic', MPN='PLCC-84 SMD socket (fitted inverted by hand)',
    Description='Inverted PLCC-84 SMD socket on the BOTTOM of the board, presses onto Lisa (Commodore 391227-01). '
                'Pad n = Lisa pin n only on B.Cu (mirrored footprint, tools/check_socket.py). 54 signals tapped, '
                'VDD 30/56/83 -> +5V, VSS 1/33/53 -> GND, the other 24 pins no-connect. Socket bought and fitted '
                'by hand (JLC stocks no PLCC-84 socket); not placed by JLC')))

# ---------------------------------------------------------------- U1..U4: 74LVC16244A buffers, 33 ohm, decoupling
rn = 0
cn = 0
FP_RN = 'Resistor_SMD:R_Array_Convex_4x0402'
for u, chans in lisa.BUFFERS.items():
    nets = {}
    for g in range(1, 5):
        nets[gs.PIN_NUM['%dOE' % g]] = 'GND'                     # nOE tied low: always enabled
    for k, sig in enumerate(chans):
        a, y = lisa.channel(k)
        if sig:
            nets[gs.PIN_NUM[a]] = 'LISA_' + sig
            nets[gs.PIN_NUM[y]] = sig + '_B'
        else:
            nets[gs.PIN_NUM[a]] = 'GND'                    # spare channel: input tied to GND, output open
            nets[gs.PIN_NUM[y]] = None
    for p in gs.VCC_PINS:
        nets[p] = '+3V3'
    for p in gs.GND_PINS:
        nets[p] = 'GND'
    used = [s for s in chans if s]
    put(SH, 0, 0, Part(u, 'clip:74LVC16244ADGG', '74LVC16244ADGG', FP_TSSOP48, nets, fields=dict(
        MPN('Nexperia', '74LVC16244ADGG,118'), LCSC='C6070',
        Description='%s: 16-bit buffer/line driver, 5 V tolerant inputs, VCC 3.3 V, nOE tied low (LCSC C6070). '
                    '%d signals (%s), %d spare channel(s) with input tied to GND' % (
                        lisa.BUF_NAME[u], len(used), ', '.join(used), 16 - len(used)))))
    # 33 ohm arrays, one per group of 4 channels. Channels k..k+3 enter on pads 4, 3, 2, 1 and leave on 5, 6, 7, 8:
    # that is the order in which the pads meet the buffer's output pins with both parts turned as in placement.py.
    parts = []
    for g in range(4):
        group = chans[4 * g:4 * g + 4]
        if not any(group):
            continue
        rn += 1
        nets = {}
        for i, sig in enumerate(group):
            nets[4 - i] = sig + '_B' if sig else None
            nets[5 + i] = sig
        parts.append(Part('RN%d' % rn, 'Device:R_Pack04', '33', FP_RN, nets, fields=dict(
            MPN('UNI-ROYAL', '4D02WGJ0330TCE'), LCSC='C25501',
            Description='4 x 33 ohm series damping, %s outputs %s (LCSC C25501)' % (
                u, ', '.join(x for x in group if x)))))
    column(SH, 0, 0, parts)
    caps = []
    for p in gs.VCC_PINS:
        cn += 1
        caps.append(C('C%d' % cn, '100n', '+3V3', 'GND', C0402, **dict(
            MPN('Samsung Electro-Mechanics', 'CL05B104KO5NNNC'), LCSC='C1525',
            Description='%s VCC (pin %d) decoupling, 100 nF X7R 16 V (LCSC C1525)' % (u, p))))
    cn += 1
    caps.append(C('C%d' % cn, '10u', '+3V3', 'GND', C0805, **dict(
        MPN('Samsung Electro-Mechanics', 'CL21A106KAYNNNE'), LCSC='C15850',
        Description='%s bulk, 10 uF X5R 25 V (LCSC C15850)' % u)))
    column(SH, 0, 0, caps)

# ---------------------------------------------------------------- U5: 3.3 V LDO from +5V (AP2112K-3.3, 600 mA)
put(SH, 0, 0, Part('U5', 'Regulator_Linear:AP2112K-3.3', 'AP2112K-3.3', 'Package_TO_SOT_SMD:SOT-23-5',
                   {1: '+5V', 2: 'GND', 3: '+5V', 5: '+3V3'}, fields=dict(
    MPN('Diodes Inc', 'AP2112K-3.3TRG1'), LCSC='C51118',
    Description='3.3 V 600 mA CMOS LDO, VIN 2.5-6.0 V, EN tied to VIN (LCSC C51118). Datasheet DS39724 Rev 2-2: '
                'CIN = COUT = 1 uF ceramic X7R/X5R. Load: 4 x 74LVC16244A (< 100 mA); dissipation (5 V - 3.3 V) x I, '
                'about 0.15 W at 90 mA = 28 C rise at 184 C/W (SOT25)')))
column(SH, 0, 0, [
    C('C21', '1u', '+5V', 'GND', C0603, **dict(MPN('Samsung Electro-Mechanics', 'CL10A105KB8NNNC'), LCSC='C15849',
        Description='U5 input, 1 uF X5R 50 V (LCSC C15849); AP2112 datasheet CIN = 1.0 uF ceramic')),
    C('C22', '1u', '+3V3', 'GND', C0603, **dict(MPN('Samsung Electro-Mechanics', 'CL10A105KB8NNNC'), LCSC='C15849',
        Description='U5 output, 1 uF X5R 50 V (LCSC C15849); AP2112 datasheet COUT = 1.0 uF ceramic; the four 10 uF '
                    'buffer capacitors on +3V3 come on top of it')),
])

# ---------------------------------------------------------------- J2 / J3 headers, J4 aux power, LED, test points
HDR = dict(MPN('JXTCONN', 'PZ2.54-2X20P-H25'), LCSC='C42431816')
for ref, fn, tbl, what in (('J2', 'VIDEO', lisa.J2, 'video group (U1, U2: R0-7, G0-7, B0-7, C28OUT, BLANK, ZD), +3V3 on pins 37 and 38, +5V on pins 39 and 40'),
                           ('J3', 'BUS', lisa.J3, 'bus group (U3, U4: D16-D31, RGA1-8, CCK, CAS_, RST_)')):
    nets = {pin: tbl[pin] for pin in range(1, 41)}
    put(SH, 0, 0, Part(ref, 'Connector_Generic:Conn_02x20_Odd_Even', fn, FP_HDR40, nets, fields=dict(
        HDR, Description='2x20 2.54 mm pin header, 3.3 V side: %s. Grounds interleaved. Hand-fitted '
                         '(LCSC C42431816: male, through hole, 2.5 mm plastic, 6 mm pins). Leave off for the closed-case trial' % what)))
put(SH, 0, 0, Part('J4', 'Connector_Generic:Conn_01x02', 'AUX_5V', FP_HDR2, {1: '+5V', 2: 'GND'}, fields=dict(
    MPN('JXTCONN', 'PH2.54-1X2P-H25'), LCSC='C42431798',
    Description='Auxiliary 5 V input / 5 V measurement point (DESIGN_PLAN section 6, Power): pin 1 +5V, pin 2 GND. '
                'Do not feed a supply here while the Amiga is powering the board through Lisa unless it is the same '
                'rail (LCSC C42431798: male, through hole)')))
put(SH, 0, 0, R('R55', '1k', '+3V3', 'LED_A', R0603, **dict(MPN('UNI-ROYAL', '0603WAF1001T5E'), LCSC='C21190',
    Description='D1 series resistor: (3.3 V - about 2.0 V) / 1 k = 1.3 mA (LCSC C21190)')))
put(SH, 0, 0, Part('D1', 'Device:LED', 'red', 'LED_SMD:LED_0603_1608Metric', {1: 'GND', 2: 'LED_A'}, rot=90, fields=dict(
    MPN('Hubei KENTO', 'KT-0603R'), LCSC='C2286', Description='+3V3 power LED, red, about 1.3 mA (LCSC C2286)')))
for ref, net in (('TP1', '+5V'), ('TP2', '+3V3'), ('TP3', 'GND'), ('TP4', 'C28OUT')):
    put(SH, 0, 0, Part(ref, 'Connector:TestPoint', net, FP_TP, {1: net}, fields=dict(
        Manufacturer='-', MPN='-', Description='Test point %s%s' % (net, ' (buffered, 3.3 V side, after the 33 ohm)'
                                                                   if net == 'C28OUT' else ''))))

S.note(SH, 25.4, 22.86,
       'STAGE 0 CLIP BREAKOUT. J1 = inverted PLCC-84 socket on the BOTTOM (B.Cu ONLY: mirrored pad numbers, see lib/clip.pretty and tools/check_socket.py); presses onto Lisa.\n'
       '54 Lisa signals -> 4 x 74LVC16244A (U1..U4 = CLIP_BUF1..CLIP_BUF4 of docs/PINOUT.md), nOE tied low, unused inputs to GND -> 33 ohm -> J2 (video) / J3 (bus).\n'
       'Net names: LISA_<name> = 5 V side, <name>_B = buffer output, <name> = header (3.3 V). +5V from Lisa VDD 30/56/83 or J4; +3V3 from U5 AP2112K-3.3.\n'
       'J2 pins 37/38 = +3V3, 39/40 = +5V: do not connect these to FPGA I/O. J4: auxiliary +5V in / measurement point, do not feed it while Lisa powers the board unless it is the same rail.\n'
       'Keep the buffers within about 15 mm of the socket pins (DESIGN_PLAN section 2, fact 3). Socket and pin headers are fitted by hand; everything else is SMD.')
