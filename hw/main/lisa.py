"""Stage-0 clip breakout: the data the symbol generator, the capture and the checks share.

LISA_PIN   Lisa (Commodore 391227-01, PLCC-84) pin number -> signal name. Source: the Lisa specification's pin
           table (08/15/91, section 1.2) and the amigawiki Lisa page, which agree; tools/check_pinout.py compares
           this table with docs/PINOUT.md and docs/DESIGN_PLAN.md section 2 on every `make check`.
BUFFERS    which Lisa signal goes through which channel of which 74LVC16244A. The GROUPING is docs/PINOUT.md
           "Lisa socket taps" (U_BUF1..U_BUF4 = U1..U4); the channel order inside a buffer is this file's choice
           (the order the signals are listed in PINOUT.md). A buffer has 16 channels: channel k is
           (k // 4 + 1)A(k % 4) -> (k // 4 + 1)Y(k % 4); None = spare (input tied to GND, output not connected).
J2 / J3    header pin -> what is on it. J2 = video group (BUF1 + BUF2 signals), J3 = bus group (BUF3 + BUF4),
           +3V3 and +5V twice each on J2. Grounds are interleaved; see the comment at each table.
"""

LISA_PIN = {1: 'VSS', 9: 'CAS_', 10: 'CCK', 11: 'WIDE', 20: 'MDAT', 21: 'MLD_', 22: 'SCLK', 23: 'C14O',
            24: 'RST_', 25: 'C28M', 26: 'SOG', 27: 'BLANK', 28: 'ZD', 29: 'B0', 30: 'VDD', 31: 'B1', 32: 'B2',
            33: 'VSS', 43: 'C28OUT', 53: 'VSS', 54: 'R5', 55: 'R6', 56: 'VDD', 57: 'R7', 58: 'BRST_', 83: 'VDD',
            84: 'D7'}
LISA_PIN.update({2 + i: 'D%d' % (6 - i) for i in range(7)})            # 2..8   D6..D0
LISA_PIN.update({12 + i: 'RGA%d' % (8 - i) for i in range(8)})         # 12..19 RGA8..RGA1
LISA_PIN.update({34 + i: 'B%d' % (3 + i) for i in range(5)})           # 34..38 B3..B7
LISA_PIN.update({39 + i: 'G%d' % i for i in range(4)})                 # 39..42 G0..G3
LISA_PIN.update({44 + i: 'G%d' % (4 + i) for i in range(4)})           # 44..47 G4..G7
LISA_PIN.update({48 + i: 'R%d' % i for i in range(5)})                 # 48..52 R0..R4
LISA_PIN.update({59 + i: 'D%d' % (31 - i) for i in range(16)})         # 59..74 D31..D16
LISA_PIN.update({75 + i: 'D%d' % (15 - i) for i in range(8)})          # 75..82 D15..D8
assert sorted(LISA_PIN) == list(range(1, 85))

PIN_OF = {}
for _p, _n in LISA_PIN.items():
    if _n not in ('VSS', 'VDD'):
        assert _n not in PIN_OF, _n
        PIN_OF[_n] = _p
VDD_PINS = sorted(p for p, n in LISA_PIN.items() if n == 'VDD')       # 30, 56, 83
VSS_PINS = sorted(p for p, n in LISA_PIN.items() if n == 'VSS')       # 1, 33, 53

# Channel order = the order Lisa's pins pass the buffer on the board (same as hw/clip), so inputs and outputs do not cross.
BUFFERS = {
    'U1': [None, None, None, 'C28OUT', 'G4', 'G5', 'G6', 'G7', 'R0', 'R1', 'R2', 'R3', 'R4', 'R5', 'R6', 'R7'],
    'U2': ['G3', 'G2', 'G1', 'G0', 'B7', 'B6', 'B5', 'B4', 'B3', 'B2', 'B1', 'B0', 'ZD', 'BLANK', None, None],
    'U3': ['D%d' % n for n in range(16, 32)],
    'U4': ['CAS_', 'CCK', 'RGA8', 'RGA7', 'RGA6', 'RGA5', 'RGA4', 'RGA3', 'RGA2', 'RGA1', 'RST_', None, None, None,
           None, None],
}
BUF_NAME = {'U1': 'U_BUF1', 'U2': 'U_BUF2', 'U3': 'U_BUF3', 'U4': 'U_BUF4'}
# hw/main only (not in hw/clip): spare channels that carry a Lisa signal a SECOND time. (buffer, channel) -> signal.
# The two channel inputs are tied to the same LISA_<signal> net at the buffer; the second output is <signal>_MEM_B, goes
# through its own 33 ohm to the FPGA net <signal>_MEM. C28OUT goes to the capture PLL and, through this channel, to the
# memory PLL, each on that PLL's own dedicated input pad. BUFFERS keeps None for the channel (PINOUT.md counts it as spare).
DUPLICATES = {('U1', 2): 'C28OUT'}
DUP_SUFFIX = '_MEM'
SIGNALS = [s for u in ('U1', 'U2', 'U3', 'U4') for s in BUFFERS[u] if s]
assert len(SIGNALS) == 54 and len(set(SIGNALS)) == 54 and all(s in PIN_OF for s in SIGNALS)
BUF_OF = {s: u for u, l in BUFFERS.items() for s in l if s}


def channel(k):
    """buffer channel k (0..15) -> (A pin name, Y pin name) in the 74LVC16244A symbol"""
    g, b = k // 4 + 1, k % 4
    return '%dA%d' % (g, b), '%dY%d' % (g, b)


# ---------------------------------------------------------------- headers
# Pin n of a 2x20 header: odd n in one column, even n in the other, row (n+1)//2. A ribbon cable lays the
# wires in pin order, so "next to" is pin n-1 / n+1 (along the cable) or the pin in the same column above/below
# or in the same row (n-2, n+2, row mate). 40 pins - 27 signals - 13 other leaves J3 13 grounds; J2 has 4 power
# pins, so 9 grounds for 27 signals: not every signal can have a ground on both sides. The pattern below gives
# every signal a ground neighbour either along the cable or across the header, and C28OUT grounds on both
# sides along the cable (pins 12 and 14), plus its row mate.
J2 = {1: 'ZD', 2: 'R0', 3: 'GND', 4: 'R1', 5: 'R2', 6: 'R3', 7: 'GND', 8: 'R4', 9: 'R5', 10: 'R6', 11: 'R7',
      12: 'GND', 13: 'C28OUT', 14: 'GND', 15: 'G0', 16: 'G1', 17: 'G2', 18: 'GND', 19: 'G3', 20: 'G4', 21: 'GND',
      22: 'G5', 23: 'G6', 24: 'G7', 25: 'B0', 26: 'GND', 27: 'B1', 28: 'B2', 29: 'GND', 30: 'B3', 31: 'B4',
      32: 'B5', 33: 'B6', 34: 'GND', 35: 'B7', 36: 'BLANK', 37: '+3V3', 38: '+3V3', 39: '+5V', 40: '+5V'}
# J3: two signals then a ground all the way, with CCK alone between two grounds (pins 24 / 26).
J3 = {}
_data = ['D%d' % n for n in range(16, 32)]
_ctrl = ['RGA%d' % n for n in range(1, 9)] + ['CAS_', 'RST_']
_pins = [p for p in range(1, 24) if p % 3 != 0]                  # 1,2,4,5,...,22,23: 16 pins below the CCK slot
for _p, _s in zip(_pins, _data):
    J3[_p] = _s
for _p in range(3, 25, 3):
    J3[_p] = 'GND'                                               # 3,6,...,24
J3[25] = 'CCK'
J3[26] = 'GND'
for _p, _s in zip([27, 28, 30, 31, 33, 34, 36, 37, 39, 40], _ctrl):
    J3[_p] = _s
for _p in (29, 32, 35, 38):
    J3[_p] = 'GND'
assert sorted(J2) == sorted(J3) == list(range(1, 41))
assert sorted(s for s in J2.values() if s not in ('GND', '+3V3', '+5V')) == sorted(
    s for u in ('U1', 'U2') for s in BUFFERS[u] if s)
assert sorted(s for s in J3.values() if s != 'GND') == sorted(s for u in ('U3', 'U4') for s in BUFFERS[u] if s)
