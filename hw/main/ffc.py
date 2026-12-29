"""The FFC between the main board and the HDMI board: ONE pinout table for both boards.

Connector: Hirose FH12-24S-0.5SH(55) on BOTH boards (24 contacts, 0.5 mm pitch, bottom-contact, right-angle SMD,
FPC opening towards the cable; Hirose catalogue FH12, docs/refs/hw/FH12_hirose.pdf). Cable: 24-way 0.5 mm FFC, same
face contacts at both ends ("type A", straight), 0.3 mm thick.

Pin order. Both boards are flat and face up, the two connectors sit on the facing edges with their openings towards each
other, and the cable runs straight between them with its contact face down at both ends. Looking at the cable from one
side, its conductors are in the same order from left to right at both ends; but one board sees its connector turned
through 180 degrees relative to the other (the openings face each other), so pin 1 of one connector is at the left of the
cable and pin 1 of the other connector is at the RIGHT. A straight FFC therefore joins pin k of one connector to pin
25-k of the other. REVERSED = True records that decision; the main board uses the table below as written, the HDMI
board's connector pin for table entry n is 25 - n. tools/check_ffc.py (in hw/hdmi) reads both netlists and checks this.
If the connectors are ever turned round on one board so that pin 1 meets pin 1 (a 'crossed' cable or a connector
rotated on the board), flip REVERSED and nothing else changes.

Signals (main-board pin numbers). Ground on both sides of every TMDS pair. The order was turned end for end at layout
(2026-12-28, decision by Claude): in the first capture (TX2 on pins 2 and 3) the four pairs crossed on BOTH boards. Now they run
from the ADV7513 (pins 17 to 27) to J3, and from J2 to the HDMI socket, without crossing and without swapping P and N.
"""
REVERSED = True
NPINS = 24

# main-board connector pin -> logical signal on the cable
FFC_SIGNALS = {
    1: 'GND', 2: '5V', 3: '5V', 4: 'GND', 5: '3V3', 6: 'GND', 7: 'CEC', 8: 'HPD', 9: 'GND', 10: 'DDC_SDA', 11: 'DDC_SCL',
    12: 'GND', 13: 'TXCN', 14: 'TXCP', 15: 'GND', 16: 'TX0N', 17: 'TX0P', 18: 'GND', 19: 'TX1N', 20: 'TX1P', 21: 'GND',
    22: 'TX2N', 23: 'TX2P', 24: 'GND',
}
assert sorted(FFC_SIGNALS) == list(range(1, NPINS + 1))


def net_of(signal):
    """net name used on both boards for a cable signal"""
    if signal == 'GND':
        return 'GND'
    if signal in ('3V3', '5V'):
        return '+' + signal
    return 'FFC_' + signal


def hdmi_pin(main_pin):
    """connector pin on the HDMI board that the cable joins to main-board pin `main_pin`"""
    return NPINS + 1 - main_pin if REVERSED else main_pin


def table(side):
    """connector pin -> cable signal, for side 'main' or 'hdmi'"""
    if side == 'main':
        return dict(FFC_SIGNALS)
    return {hdmi_pin(p): s for p, s in FFC_SIGNALS.items()}


# the single connector part (Hirose FH12-24S-0.5SH(55)) pin names for the symbol
def symbol_rows(side):
    t = table(side)
    return [(str(p), '%s' % t[p], 'passive') for p in range(1, NPINS + 1)]
