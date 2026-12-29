"""Stage-0 clip breakout: the data the symbol generator, the capture and the checks share.

LISA_PIN   Lisa (Commodore 391227-01, PLCC-84) pin number -> signal name. Source: the Lisa specification's pin
           table (08/15/91, section 1.2) and the amigawiki Lisa page, which agree; tools/check_pinout.py compares
           this table with docs/PINOUT.md and docs/DESIGN_PLAN.md section 2 on every `make check`.
BUFFERS    which Lisa signal goes through which channel of which 74LVC16244A. The GROUPING is docs/PINOUT.md
           "Clip board grouping" (CLIP_BUF1..CLIP_BUF4 = U1..U4); the channel order inside a buffer is this file's
           choice. A buffer has 16 channels: channel k is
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

# Channel order = the order Lisa's pins pass the buffer on the board (placement.py), so inputs and outputs do not cross.
BUFFERS = {
    'U1': [None, None, None, 'C28OUT', 'G4', 'G5', 'G6', 'G7', 'R0', 'R1', 'R2', 'R3', 'R4', 'R5', 'R6', 'R7'],
    'U2': ['G3', 'G2', 'G1', 'G0', 'B7', 'B6', 'B5', 'B4', 'B3', 'B2', 'B1', 'B0', 'ZD', 'BLANK', None, None],
    'U3': ['D%d' % n for n in range(16, 32)],
    'U4': ['CAS_', 'CCK', 'RGA8', 'RGA7', 'RGA6', 'RGA5', 'RGA4', 'RGA3', 'RGA2', 'RGA1', 'RST_', None, None, None,
           None, None],
}
BUF_NAME = {'U1': 'CLIP_BUF1', 'U2': 'CLIP_BUF2', 'U3': 'CLIP_BUF3', 'U4': 'CLIP_BUF4'}
SIGNALS = [s for u in ('U1', 'U2', 'U3', 'U4') for s in BUFFERS[u] if s]
assert len(SIGNALS) == 54 and len(set(SIGNALS)) == 54 and all(s in PIN_OF for s in SIGNALS)
BUF_OF = {s: u for u, l in BUFFERS.items() for s in l if s}


def channel(k):
    """buffer channel k (0..15) -> (A pin name, Y pin name) in the 74LVC16244A symbol"""
    g, b = k // 4 + 1, k % 4
    return '%dA%d' % (g, b), '%dY%d' % (g, b)


# ---------------------------------------------------------------- headers
# Pin n of a 2x20 header: odd n in the front row, even n in the rear row, column (n+1)//2 counted from the Lisa end.
# The order follows the tracks as they arrive from the buffers (see placement.py): the outermost track of the bundle
# goes to the far end of the header, so they do not cross. A ribbon cable lays the wires in pin order, so "next to" is
# pin n-1 / n+1 (along the cable) or n-2 / n+2 / the row mate (across the header). tools/signal_chain.py reports which
# signals have a ground next to them. C28OUT has one on both sides along the cable.
_J2_FRONT = ['BLANK', 'GND', 'GND', 'ZD', 'B0', 'B1', 'GND', 'B2', 'B3', 'B4', 'B5', 'GND', 'B6', 'B7', 'G0', 'G1', 'G2',
             'G3', '+3V3', '+5V']
_J2_REAR = ['GND', 'C28OUT', 'G4', 'G5', 'GND', 'G6', 'G7', 'R0', 'GND', 'R1', 'R2', 'R3', 'R4', 'GND', 'R5', 'GND', 'R6',
            'R7', '+3V3', '+5V']
_J3_FRONT = ['D31', 'D30', 'D29', 'D28', 'D27', 'D26', 'GND', 'D25', 'D24', 'GND', 'D23', 'D22', 'GND', 'D21', 'D20',
             'GND', 'D19', 'D18', 'D17', 'D16']
_J3_REAR = ['GND', 'CAS_', 'GND', 'CCK', 'GND', 'RGA8', 'RGA7', 'GND', 'RGA6', 'RGA5', 'GND', 'RGA4', 'RGA3', 'GND',
            'RGA2', 'RGA1', 'GND', 'RST_', 'GND', 'GND']


def _header(front, rear):
    assert len(front) == len(rear) == 20
    return {2 * i + 1 + r: row[i] for r, row in enumerate((front, rear)) for i in range(20)}


J2 = _header(_J2_FRONT, _J2_REAR)
J3 = _header(_J3_FRONT, _J3_REAR)
assert sorted(J2) == sorted(J3) == list(range(1, 41))
assert sorted(s for s in J2.values() if s not in ('GND', '+3V3', '+5V')) == sorted(
    s for u in ('U1', 'U2') for s in BUFFERS[u] if s)
assert sorted(s for s in J3.values() if s != 'GND') == sorted(s for u in ('U3', 'U4') for s in BUFFERS[u] if s)
