# Pin plan (preliminary)

**The ball-level assignment now exists:** `hw/main/balls.py` is the single table
that generates both the FPGA schematic sheet and `fpga/gowin/a1200hdmi.cst`.
Where this file and that table differ, the table is right.

Ball-level FPGA assignment waits for placement, which waits for the mechanical
measurements. This file fixes what is already known: which Lisa pins are tapped,
how they group into buffers, the ADV7513 pinout, and which side of the FPGA each
group uses.

## Lisa socket taps (54 signals)

Lisa pin numbers from the A1200 rev 2 schematic sheet 5 and the Lisa specification;
the two agree.

| Buffer | Signals (Lisa pin) |
|---|---|
| U_BUF1: red, green high, clock | C28OUT (43), G4 (44), G5 (45), G6 (46), G7 (47), R0 (48), R1 (49), R2 (50), R3 (51), R4 (52), R5 (54), R6 (55), R7 (57), 3 spare, one of them carrying C28OUT a second time |
| U_BUF2: green low, blue, strobes | G3 (42), G2 (41), G1 (40), G0 (39), B7 (38), B6 (37), B5 (36), B4 (35), B3 (34), B2 (32), B1 (31), B0 (29), ZD (28), BLANK (27), 2 spare |
| U_BUF3: register data | D16 (74), D17 (73), D18 (72), D19 (71), D20 (70), D21 (69), D22 (68), D23 (67), D24 (66), D25 (65), D26 (64), D27 (63), D28 (62), D29 (61), D30 (60), D31 (59) |
| U_BUF4: address, control | CAS_ (9), CCK (10), RGA8 (12), RGA7 (13), RGA6 (14), RGA5 (15), RGA4 (16), RGA3 (17), RGA2 (18), RGA1 (19), RST_ (24), 5 spare |

**Clip board grouping.** The stage 0 board (`hw/clip`) introduced this split and channel
order, so that each buffer's signals arrive in Lisa's pin order. The main board took it
over at layout (2026-12-28); the only difference is the second C28OUT channel. The nine
spare channels no longer go to FPGA balls.

| Clip buffer | Signals in channel order (Lisa pin) |
|---|---|
| CLIP_BUF1: red, green high, clock | C28OUT (43), G4 (44), G5 (45), G6 (46), G7 (47), R0 (48), R1 (49), R2 (50), R3 (51), R4 (52), R5 (54), R6 (55), R7 (57), 3 spare |
| CLIP_BUF2: green low, blue, strobes | G3 (42), G2 (41), G1 (40), G0 (39), B7 (38), B6 (37), B5 (36), B4 (35), B3 (34), B2 (32), B1 (31), B0 (29), ZD (28), BLANK (27), 2 spare |
| CLIP_BUF3: register data | D16 (74), D17 (73), D18 (72), D19 (71), D20 (70), D21 (69), D22 (68), D23 (67), D24 (66), D25 (65), D26 (64), D27 (63), D28 (62), D29 (61), D30 (60), D31 (59) |
| CLIP_BUF4: address, control | CAS_ (9), CCK (10), RGA8 (12), RGA7 (13), RGA6 (14), RGA5 (15), RGA4 (16), RGA3 (17), RGA2 (18), RGA1 (19), RST_ (24), 5 spare |

Rules:

- C28OUT goes through the same buffer package as red, so clock and data see the
  same delay. Video is spread over only two packages for the same reason.
- A standard PLCC-84 has pin 1 at the centre of a side, so the sides are pins
  75-11, 12-32, 33-53 and 54-74. On that layout: side 12-32 carries RGA1-8, RST_,
  BLANK, ZD and B0-B2; side 33-53 carries B3-B7, all of green, C28OUT and R0-R4;
  side 54-74 carries R5-R7 and D16-D31; side 75-11 carries only CCK and CAS_.
  Video therefore wraps round three sides. Each buffer sits as close to its
  pins as placement allows, stubs under 15 mm.
- **Pin 1 is settled (2026-12-28).** The figure in the Lisa specification draws
  pin 1 at a corner; that is a drawing shortcut. In the published copy of
  Commodore's rev 1D4 board (hertell.nu, A1200-CLONE) the copper was traced from
  every Lisa pad to the power planes. Of all 168 possible numberings only one
  puts pins 1, 33, 53 on ground and 30, 56, 83 on +5 V: pin 1 at the centre of
  the side facing the keyboard, numbers running anticlockwise from above, which
  is the standard PLCC-84. The signal pins used here also trace to the parts
  they should: colour to the video DAC, D16-D31 to Alice, Budgie and Paula,
  RGA1-8 to Alice and Paula. D0-D15 go to Budgie and do not reach Paula.
- **BLANK is low while blanked**, although the specification does not say so. It
  passes through U23 (74F139) without inversion to the DAC's active-low _BLANK
  input. Traced on the copper and on the rev 2 schematic; the CD32 connects the
  two directly.
- C28OUT feeds the DAC clock through 68 ohm and 22 pF (E132) on the underside of
  the A1200 board. The socket tap is on Lisa's side of the resistor. Our two
  buffer inputs add about 10 pF there; Lisa's timing is specified into 30 pF.
- Unused buffer inputs tied to ground. Buffer enables tied low.
- Power: VDD pins 30, 56, 83 and VSS pins 1, 33, 53 all connected.

**Socket footprint is mirrored.** The socket is soldered to the underside of this
board and Lisa enters it top-first, the opposite way to a chip in a normal socket.
Seen from above through the board, each contact must sit over the Lisa pin of the
same number, so the numbers run anticlockwise in that view. A stock PLCC-84 socket
footprint flipped to the back layer runs clockwise. The project needs its own
footprint with mirrored pad numbers, and a script check that pad *n* on the back
layer lands at the X-ray position of Lisa pin *n*. Getting this wrong swaps every
signal and puts +5 V on signal pins.

Not tapped: D0-D15 (pins 8-2, 84, 82-75), WIDE, MDAT, MLD_, SCLK, C14O, SOG,
BRST_, C28M.

## ADV7513 (LQFP-64)

Pin numbers from the data sheet pin configuration figure.

| Function | Pins |
|---|---|
| D23..D16 = R7..R0 | 37, 38, 39, 40, 41, 42, 43, 44 |
| D15..D8 = G7..G0 | 45, 46, 47, 48, 49, 50, 52, 54 |
| D7..D0 = B7..B0 | 55, 56, 57, 58, 59, 60, 61, 62 |
| CLK, DE, HSYNC, VSYNC | 53, 63, 64, 2 |
| I2S0, SCLK, LRCLK, MCLK | 5, 9, 10, 4 |
| SDA, SCL, INT | 36, 35, 28 |
| DDCSDA, DDCSCL, HPD, CEC | 34, 33, 16, 30 |
| TXC−/+, TX0−/+, TX1−/+, TX2−/+ | 17/18, 20/21, 23/24, 26/27 |
| PD, R_EXT, CEC_CLK | 22, 14, 32 |
| DVDD 1.8 V | 1, 11, 31, 51 |
| PVDD, BGVDD 1.8 V | 12, 13 |
| AVDD 1.8 V | 15, 19, 25 |
| DVDD_3V | 29 |
| Ground | exposed pad |

From Analog Devices' hardware guide (taken from search extracts; the PDF would not
download here, so check these against it at schematic capture):

- R_EXT: 887 Ω 1 % to ground. This is one of the few places an E96 value is needed.
- PD strapped low at power-up selects I2C address 0x72 (7-bit 0x39) and makes PD
  active high. Wait 200 ms after power before I2C.
- HPD: 10 kΩ pull-down.
- DDC lines: 1.5 kΩ to 2 kΩ pull-ups to the HDMI +5 V.
- Supplies: one 1.8 V regulator, with separate filters to DVDD, AVDD and PVDD/BGVDD.

## FPGA: GW2A-LV18PG256, by package side

Bank positions from the Gowin package data for PBGA256.

| Package side | Banks | User I/O | Assigned |
|---|---|---|---|
| Rows A-F (top) | 6, 7 | 34 | Video taps: U_BUF1, U_BUF2 (28). C28OUT on C12 (PLL 1 input pad) for the capture PLL and again, through a second buffer channel, on F7 (PLL 2 input pad) for the memory PLL |
| Rows L-T (bottom) | 2, 3 | 52 | Bus taps: U_BUF3, U_BUF4 (27). Configuration flash, mode, DONE, READY, RECONFIG_N |
| Columns 1-6 (left) | 4, 5 | 72 | SDRAM (56) |
| Columns 11-16 (right) | 0, 1 | 49 | ADV7513 (33), Si5351 clock in on H11 or K14, PCM1808 (4), I2C (2), LEDs, test points |

JTAG: TCK A7, TMS B8, TDI A6, TDO C6.
Configuration flash: MCLK L10, MCS_N M9, MI P10, MO R10.
All banks, and VCCX, at 3.3 V. VCC and both VCCPLL at 1.0 V.

Checked with a Gowin place-and-route of a test design for this part: the tool
accepts C12 as a PLL clock input, and both PLL settings below.

| PLL | In | Settings | Out |
|---|---|---|---|
| Capture | C28OUT 28.375 MHz | IDIV 1, FBDIV 1, ODIV 32, dynamic phase on | CLKOUTP 28.375 MHz, 22.5° (2.2 ns) phase steps plus 0.125 ns fine delay |
| Memory | C28OUT 28.375 MHz | IDIV 1, FBDIV 4, ODIV 8 | 113.5 MHz |

Both run the VCO at 908 MHz.
