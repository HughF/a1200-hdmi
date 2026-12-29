# ================================================================ 01_lisa
# Lisa tap: inverted PLCC-84 socket J1, 4 x 74LVC16244A (U1..U4), 33 ohm series resistors in arrays of four (RN1..RN15),
# 100 nF per VCC pin and 10 uF per package. Unused channels: input to GND, output open.
# U1 channel 2 is a second C28OUT channel (lisa.DUPLICATES): net C28OUT_MEM, FPGA ball F7 (LPLL2_T_IN).
# Same circuit, channel order and arrays as hw/clip (stage 0), so its placement can be reused; plus the second C28OUT channel.
# Buffers fed from the main +3V3 rail, Lisa VDD -> +5V_LISA (-> ferrite bead on sheet 07).
#
# Net names: LISA_<name> = 5 V side (J1 pin -> buffer input); <name>_B = buffer output before the 33 ohm;
# <name> = 3.3 V side, goes to the FPGA ball of balls.py.
# Datasheet: Nexperia 74LVC16244A Rev. 13 (docs/refs/hw/74LVC16244A_nxp_rev13.pdf): VCC 1.2-3.6 V, inputs 5.5 V tolerant,
# nOE active LOW; pin table in gen_symbols.py / partdata.py.
import lisa
import gen_symbols as gs
import balls

SH = '01_lisa'

j1 = {}
for pin, name in lisa.LISA_PIN.items():
    if name == 'VDD':
        j1[pin] = '+5V_LISA'
    elif name == 'VSS':
        j1[pin] = 'GND'
    elif name in lisa.SIGNALS:
        j1[pin] = 'LISA_' + name
    else:
        j1[pin] = None          # not tapped: D0-D15, WIDE, MDAT, MLD_, SCLK, C14O, SOG, BRST_, C28M
put(SH, 0, 0, Part('J1', 'main:Lisa_PLCC84', 'Lisa PLCC-84', 'main:PLCC-84_SMD-Socket_Inverted', j1, fields=dict(
    Manufacturer='Generic', MPN='PLCC-84 SMD socket (fitted inverted by hand)',
    Description='Inverted PLCC-84 SMD socket on the BOTTOM of the board, presses onto Lisa (Commodore 391227-01). '
                'Pad n = Lisa pin n only on B.Cu (mirrored footprint, tools/check_socket.py). 54 signals tapped, '
                'VDD 30/56/83 -> +5V_LISA, VSS 1/33/53 -> GND, the other 24 pins no-connect. Socket bought and fitted '
                'by hand (JLC stocks no PLCC-84 socket); not placed by JLC')))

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
        elif (u, k) in lisa.DUPLICATES:         # second channel for a Lisa signal already tapped in this package
            dsig = lisa.DUPLICATES[(u, k)]
            nets[gs.PIN_NUM[a]] = 'LISA_' + dsig                       # input tied to the first channel's input net
            nets[gs.PIN_NUM[y]] = dsig + lisa.DUP_SUFFIX + '_B'
        else:
            nets[gs.PIN_NUM[a]] = 'GND'          # spare channel: input tied to GND, output open
            nets[gs.PIN_NUM[y]] = None
    for p in gs.VCC_PINS:
        nets[p] = '+3V3'
    for p in gs.GND_PINS:
        nets[p] = 'GND'
    used = [s for s in chans if s]
    dups = [lisa.DUPLICATES[(u, k)] for k in range(16) if (u, k) in lisa.DUPLICATES]
    put(SH, 0, 0, Part(u, 'main:74LVC16244ADGG', '74LVC16244ADGG', 'Package_SO:TSSOP-48_6.1x12.5mm_P0.5mm', nets, fields=dict(
        MPN('Nexperia', '74LVC16244ADGG,118'), LCSC='C6070',
        Description='%s: 16-bit buffer/line driver, 5 V tolerant inputs, VCC 3.3 V, nOE tied low (LCSC C6070). '
                    '%d signals (%s)%s, %d spare channel(s) with input tied to GND' % (
                        lisa.BUF_NAME[u], len(used), ', '.join(used),
                        (' + %d second channel(s) (%s: input tied to the first channel, output %s to its own FPGA ball)' % (
                            len(dups), ', '.join(dups), ', '.join(d + lisa.DUP_SUFFIX for d in dups))) if dups else '',
                        16 - len(used) - len(dups)))))
    # 33 ohm arrays, one per group of 4 channels. Channels k..k+3 enter on pads 4, 3, 2, 1 and leave on 5, 6, 7, 8:
    # that is the order in which the pads meet the buffer's output pins with both parts turned as in placement.py.
    out = [sig or (lisa.DUPLICATES[(u, k)] + lisa.DUP_SUFFIX if (u, k) in lisa.DUPLICATES else None) for k, sig in enumerate(chans)]
    parts = []
    for g in range(4):
        group = out[4 * g:4 * g + 4]
        if not any(group):
            continue
        rn += 1
        nets = {}
        for i, sig in enumerate(group):
            nets[4 - i] = sig + '_B' if sig else None
            nets[5 + i] = sig
        parts.append(Part('RN%d' % rn, 'Device:R_Pack04', '33', FP_RN, nets, fields=dict(
            MPN('UNI-ROYAL', '4D02WGJ0330TCE'), LCSC='C25501',
            Description='4 x 33 ohm series damping, %s outputs %s (LCSC C25501)' % (u, ', '.join(x for x in group if x)))))
    column(SH, 0, 0, parts)
    caps = []
    for p in gs.VCC_PINS:
        cn += 1
        caps.append(cap('C%d' % cn, '100n', '+3V3', 'GND', '%s VCC (pin %d) decoupling' % (u, p)))
    cn += 1
    caps.append(cap('C%d' % cn, '10u25', '+3V3', 'GND', '%s bulk' % u))
    column(SH, 0, 0, caps)

assert rn == 15, rn

S.note(SH, 25.4, 22.86,
       'LISA TAP. J1 = inverted PLCC-84 socket on the BOTTOM (B.Cu ONLY: mirrored pad numbers, see lib/main.pretty and tools/check_socket.py); presses onto Lisa.\n'
       '54 Lisa signals -> 4 x 74LVC16244A (U1..U4 = U_BUF1..U_BUF4 of docs/PINOUT.md), nOE tied low -> 33 ohm -> FPGA (sheet 02). Nothing from the Amiga reaches the FPGA except through these buffers.\n'
       'Net names: LISA_<name> = 5 V side, <name>_B = buffer output, <name> = FPGA side (3.3 V). Lisa VDD 30/56/83 = +5V_LISA (sheet 07, ferrite bead BL1 -> +5V); VSS 1/33/53 = GND.\n'
       'C28OUT goes through TWO channels of U1 (channels 3 and 2 counting from 0; the two inputs are tied to the same LISA_C28OUT net at the pins): C28OUT -> FPGA C12 (LPLL1_T_IN, capture PLL) and C28OUT_MEM -> FPGA F7 (LPLL2_T_IN, memory PLL), each through its own 33 ohm. Extra load on Lisa C28OUT: second buffer input, CI = 5.0 pF typ each (Nexperia Rev. 13 Table 6), 10 pF for the two (decision by the capture agent).\n'
       'The other channels are unused: input to GND, output open (the nine spare FPGA inputs of the first capture were dropped at layout, decision by Claude).\n'
       'Keep the buffers within about 15 mm of the socket pins (DESIGN_PLAN section 2, fact 3); tie the two C28OUT buffer inputs together right at the package. Socket is fitted by hand.')
