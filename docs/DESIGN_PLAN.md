# A1200 internal scandoubler / flicker fixer with HDMI out — design plan

Date: 2026-12-22. Status: plan agreed in outline; gateware started; no schematic yet.

## 1. What it is

A board that presses onto the Lisa chip (U4, PLCC-84, Commodore 391227-01) inside an
Amiga 1200, in the same way as an Indivision AGA. It taps Lisa's digital video and the
chip register bus, stores each frame, and sends it out as HDMI with audio on a
standard 50 Hz or 60 Hz timing. No soldering to the Amiga.

Targets for the first revision:

- PAL and NTSC 15 kHz modes, all AGA colour depths, full 24-bit colour.
- Interlaced screens shown flicker-free (field weave).
- Output 576p50 / 480p60 (exact line double), 720p50/60, 1080p50/60.
- Output frame-locked to the Amiga, so scrolling does not tear or judder.
- Audio on HDMI.
- Every part placed by JLC except the Lisa socket.

Not in the first revision: VGA out, live keyboard control (needs a CIA tap),
DblPAL / Multiscan / Euro72 inputs (the architecture allows them; firmware later).

## 2. What Lisa gives us

Checked against Commodore's Lisa specification (08/15/91) and the A1200 rev 2
schematic (sheet 5 for Lisa, sheet 6 for Paula).

| Signal | Lisa pins | Use |
|---|---|---|
| R0-7 | 48, 49, 50, 51, 52, 54, 55, 57 | Digital red, before the DAC |
| G0-7 | 39, 40, 41, 42, 44, 45, 46, 47 | Digital green |
| B0-7 | 29, 31, 32, 34, 35, 36, 37, 38 | Digital blue |
| C28OUT | 43 | 28 MHz clock "used to synchronize digital video output stream" |
| BLANK | 27 | Blanking (low while blanked; see PINOUT.md) |
| ZD | 28 | Genlock transparency; tapped as a spare |
| RGA1-8 | 19, 18, 17, 16, 15, 14, 13, 12 | Register address, sampled on CCK falling edge |
| D16-D31 (DRD16-31) | 74, 73, 72, 71, 70, 69, 68, 67, 66, 65, 64, 63, 62, 61, 60, 59 | 16-bit register data |
| CCK | 10 | 3.5 MHz colour clock |
| CAS_ | 9 | Data strobe; tapped as a spare |
| RST_ | 24 | Reset |
| VDD / VSS | 30, 56, 83 / 1, 33, 53 | +5 V and ground |

Facts that shape the design:

1. **There are no sync pins on Lisa.** Lisa finds its own line and frame position from
   the strobe addresses Alice puts on RGA each line (STREQU $038, STRVBL $03A,
   STRHOR $03C, STRLONG $03E). The FPGA does the same. That gives line start,
   vertical blank, long/short frame (so the interlace field), and PAL/NTSC by line count.
2. **Video timing is specified against C28OUT**: R/G/B/BLANK change within ±10 ns of
   its falling edge, in a 35 ns period. Sampling near the rising edge leaves about
   7 ns each side before our own skew. Workable, but it needs an adjustable sample
   phase, and the clock must go through the same buffer type as the data.
3. **Video outputs are weak**: rated for 30 pF plus one LS-TTL load, and on the A1200
   each already drives the DAC through 68 Ω. The input buffers must sit within about
   15 mm of the socket pins.
4. **Register data is on D16-D31.** The schematic puts Paula's DRD0-15 on bus lines
   16-31, the same sixteen lines as Lisa's D16-D31, and the spec says Lisa uses only
   D31-D16 unless a wide fetch is in progress. So 16 data taps are enough, and
   Paula's audio words pass the same pins.

54 signals are tapped in total. Four 16-bit buffers give 64 channels.

## 3. Architecture

```
 Lisa socket ──► 4× 74LVC16244A ──► GW2A-18 FPGA ──► ADV7513 ──► FFC ──► HDMI socket board
 (5 V signals)   (5 V-tolerant,      │   ▲              ▲
                  3.3 V out)         ▼   │              │ pixel clock
                              32-bit SDRAM (frame)    Si5351A (frame-lock trim)
 Audio header ──► PCM1808 ADC ──► I2S (fallback audio path)
```

Signal flow in the FPGA:

1. **Capture.** Sample RGB + BLANK at 28.4 MHz on a PLL-shifted copy of C28OUT.
2. **Timing recovery.** Decode RGA strobes on CCK for line start, VBL, field.
3. **Frame store.** Each captured line is written to SDRAM at its true vertical
   position; odd and even fields interleave, which is the flicker fix. One pixel
   per 32-bit word.
4. **Output.** An independent timing generator on the Si5351 clock fetches lines
   from the frame store, scales them, and drives the ADV7513.
5. **Frame lock.** The phase between Amiga VBL and output VSYNC trims the Si5351
   fractional divider by a few ppm. PAL Amigas run at 49.92 Hz (non-interlaced), so
   the output runs about 0.16 % below nominal.
6. **Audio.** A copy of Paula's four channel state machines, fed from the snooped
   bus, mixed to 48 kHz stereo I2S for the ADV7513.
7. **Control.** Sets up the ADV7513 and Si5351 over I2C (reading the display's EDID is planned
   but not written yet),
   and takes settings from the Amiga through writes to an unused chip register
   address behind an unlock sequence.

The gateware interfaces are in [GATEWARE.md](GATEWARE.md).

### Why a frame store, not a pure line doubler

A line doubler needs only two lines of block RAM, but its output has 624 or 626
total lines at 49.92 Hz with a non-standard pixel clock. PC monitors often take it;
many TVs do not. It also cannot fix interlace. A frame store costs one SDRAM and
gives standard timings, interlace weave, and scaling. Latency is under one frame.

### Why a separate HDMI transmitter

1080p50 needs 1.485 Gbit/s per lane, beyond what this FPGA is rated to drive
directly, and direct FPGA drive is not true TMDS signalling. The ADV7513 gives
compliant output to 165 MHz, takes I2S and builds the audio packets and infoframes
itself, and handles hot-plug and EDID. It is the transmitter MiSTer uses, so open
init sequences exist. It is $18.

## 4. Parts

Stock and price are from JLC's live parts API on 2026-12-22. All are "extended"
parts (a loading fee each).

| Function | Part | Package | JLC # | Stock | Price |
|---|---|---|---|---|---|
| FPGA | Gowin GW2A-LV18PG256C8/I7 | PBGA-256, 1.0 mm | C5799574 | 15 | $40.09 |
| HDMI transmitter | ADV7513BSWZ | LQFP-64 | C408901 | 279 | $18.23 |
| Frame store | Etron EM638325TS-6G (2M × 32 SDRAM) | TSOP-86 | C5344834 | 85 | $2.15 |
| Frame store, alternate | ISSI IS42S32200L-6TLI | TSOP-86 | C521294 | 30 | $6.12 |
| Input buffers ×4 | Nexperia 74LVC16244ADGG | TSSOP-48 | C6070 | 2367 | $0.64 |
| Pixel clock | Si5351A-B-GT | MSOP-10 | C504891 | 21708 | $1.19 |
| Config flash | W25Q128JVSIQ | SOIC-8 | C97521 | 77792 | basic part; replaces W25Q32JVSSIQ, 1 left on 2026-12-28 |
| Audio ADC | PCM1808PWR | TSSOP-14 | C55513 | 41167 | $0.63 |
| HDMI port protection | TPD12S016PWR | TSSOP-24 | C201665 | 4385 | $0.87 |
| Buck regulators | TLV62569DBVR | SOT-23-5 | C141836 | 540338 | $0.08 |

Not yet chosen: the 1.8 V LDO, crystal, HDMI socket and FFC connectors (all have
deep stock in several types).

**FPGA.** GW2A-LV18PG256C8/I7. Checked against the package data in the local Gowin
install: 207 user I/O in eight banks, and supply pins VCC, VCCPLL, VCCX and VCCIO0-7.
Gowin's documents give VCC and VCCPLL as 1.0 V (0.95-1.05) and a 2.7 V minimum for
VCCX, so VCCX and all the I/O banks run from 3.3 V. JLC had 15 on the day; if they
are gone, the part is supplied to JLC rather than picked from their stock.

**I/O budget:** 54 from the socket, 56 SDRAM, 28 video + 5 audio/I2C/interrupt to the
ADV7513, 4 ADC, 2 I2C, about 8 misc. Roughly 157 of 207. (The captured schematic uses 165 balls: 152 are gateware ports and 13 are reserved.)

**Memory bandwidth.** The worst case is an interlaced super-hires screen: 288 lines
of 1536 pixels written and 576 read per 20 ms frame, about 66 Mword/s. At one pixel
per 32-bit word and a 113.5 MHz memory clock (4 × C28) that is about 58 % of the
bus. A 16-bit SDRAM would need about 100 Mword/s, which does not fit.

## 5. Audio

Primary path: rebuild Paula's output digitally from the snooped bus. It is exact,
noise-free and needs no wire. Two limits: it does not hear anything mixed in after
Paula (PCMCIA or CD audio), and it cannot see the audio filter switch, which is a
CIA pin. The filter becomes a setting.

Fallback path: a PCM1808 stereo ADC with a 3-pin header, wired to the audio at the
A1200's RCA jacks. It is 63 cents and removes the audio risk from revision A. If
the digital path works, the ADC is left unfitted on later builds.

For reference, Individual Computers still call HDMI audio on the Indivision AGA MK3
"experimental", and report that enabling it upsets some DVI monitors. Audio must be
switchable off, and off automatically when EDID says the display is DVI. (The
automatic part is not written yet: the gateware does not read EDID.)

## 6. Boards and mechanics

Two boards in one JLC order.

**Main board**, L-shaped, following the outline Indivision AGA MK3 has already
proved in this machine. Read from photographs (about 3 mm either way), relative
to the centre of Lisa with the rear of the case up: 19 mm to the left, 80 mm to
the right, 27 mm to the rear and 26 mm to the front, with the part beyond 25 mm
right limited to 10 mm rear. That is about the same area as the 60 x 60 mm first
assumed. The FFC connector goes at the right-hand end, nearest the HDMI opening.
The 1.0 mm BGA fans out with ordinary dog-bone vias (no via-in-pad); the
board has 6 layers: signal, GND, signal, supplies (+3V3 with areas of 1.0 V and
+5 V), GND, signal. Four were tried at layout: about half of the nets left to the
router could not be finished without cutting up the planes. Lisa socket on
the underside, the four buffers above it on top. Decoupling for the FPGA, SDRAM
and HDMI transmitter is on the underside, everything else on top. Both sides
assembled by JLC.

**Height.** No published clearance figure was found. The working rule is to stay
within the MK3 stack: a PLCC-84 socket on Lisa, one board, and parts no taller
than about 2 mm on top. All fitted parts meet that except the 2.54 mm headers J2
(JTAG), J4 (5 V) and J5 (audio), which are therefore bench only and left off when
the case is closed. The upper RF shield must be removed or cut, as for the MK3.

**HDMI board**, about 25 × 20 mm: HDMI type A socket, TPD12S016, and an FFC
connector. Joined to the main board by a 0.5 mm-pitch FFC of about 24 ways, with a
ground between each TMDS pair. It mounts in the rear expansion opening, behind the
blanking plate. That is the only blank plate on the machine, and it is at the far
left seen from behind (beside the mouse port, under the floppy drive), so
"far left" is no longer ambiguous. Scaled from a photograph using the connector
spacing, the plate is about 59 x 21 mm; the HDMI socket is 15 x 6 mm. The
Indivision adapter mounts in the same place, screwed down and aligned left so the
lower shield supports it.

**Cable: 300 mm, not 100-200 mm.** The opening is beyond the right-hand edge of the
motherboard (seen from the front), about 390 to 445 mm from the board's left edge.
Lisa is at 92 mm. From a connector 80 mm right of Lisa the run is about 230 to
270 mm, so a 300 mm cable leaves some slack. A 60 x 60 mm board centred on Lisa
would have needed 350 to 400 mm. Use a 100 ohm shielded FFC. By calculation
(conductor and dielectric loss, not measured) 300 mm costs about 1 to 1.5 dB at
742 MHz, the fundamental of a 1.485 Gbit/s lane; the HDMI specification allows a
whole external cable 5 dB up to 825 MHz. Loss should therefore not stop 1080p. The
real risks are impedance steps at the connectors, pair skew and interference, so
1080p stays unproven until tested; 720p and 576p have much more margin. The
fallback is a ready-made internal HDMI lead in place of the FFC.

**Lisa socket.** This is the weak point for JLC assembly. JLC stock no PLCC-84
socket (0 hits), and a standard one needs its floor cut out to sit inverted over a
soldered-down chip. Plan: buy sockets separately, modify by hand, solder by hand.
Everything else arrives assembled.

**Power.** The schematic-stage budget is 0.69 A from 5 V (about 3.5 W), up from
the first estimate of 0.45 A. The socket has three VDD and three VSS contacts, so
about 230 mA per contact, against a 1 A rating for PLCC-84 sockets. A stock A1200
is reported to draw about 1.4 A of its supply's 3 A at 5 V, so the total is about
2.1 A; a machine with a fast accelerator needs a better supply. Measure it anyway: revision A also gets
a 2-pin 5 V header so the drop can be measured and bypassed if needed. Rails: 3.3 V
buck (I/O, VCCX, SDRAM, buffers), 1.0 V buck (core and PLL), 1.8 V LDO (ADV7513).

## 7. Risks, honestly

| Risk | How likely | What settles it |
|---|---|---|
| Socket contact unreliable or will not seat | The main risk. Indivision had to modify their socket, and trace some "bad contact" reports to cold joints on Lisa itself | Stage 0 board |
| Board fouls the keyboard, shield or nearby parts | Low to moderate if it stays inside the MK3 outline and height | Stage 0 board in a closed case |
| Sample window too narrow (±10 ns in 35 ns) | Moderate; solvable with PLL phase trim and matched buffers | Stage 0 with a logic analyser |
| Bus sample points (RGA and data relative to CCK) guessed wrong | Moderate; both are settings, not fixed in logic | Stage 0 with a logic analyser |
| TV rejects 49.92 Hz | Low on TVs sold in 50 Hz regions, higher on PC monitors | Bench test on several displays; 576p and 720p are the safest |
| Paula rebuild inaccurate in edge cases | Moderate; the ADC covers it | Compare against the analogue output |
| 148.5 MHz output logic on the GW2A-18 | Low to moderate; not yet built for this part | Gowin place-and-route of the output path |
| Extra load on Lisa's outputs | Low if buffers are close | Layout rule |
| FPGA stock at JLC | 15 on 2026-12-22 | Supply the part if needed |

Will it work? The tap is proven: this is where the Indivision connects, and the
spec describes these pins as a digital video port. Nothing in the electronics is
novel. The project is decided by the socket and the available height.

## 8. Stages

**Stage 0 — clip breakout (recommended before the real board).** A small 4-layer
board: Lisa socket, the four buffers, a 3.3 V regulator and pin headers. It proves
socket fit and contact, the height available, sample timing, and the strobes, using
an FPGA dev board already on the bench. It settles the top risks before the main
board is laid out.

*Status 2026-12-28:* schematic and board are generated by script in `hw/clip/`
(`make check` for the schematic, `make layout` for the board, `make fab` for the
JLC files). The board is 99 x 53 mm, fully routed, and passes KiCad's design rules and
our own checks. Not ordered or built. The router's result varies a little from run to
run, so `clip.kicad_pcb` is the checked board: do not re-run `make layout` over it
without reading the checks again. Decisions made at layout (by Claude):

- **Outline** is the full MK3 shape from section 6, so the closed-case trial also
  answers for the main board.
- **Closed-case trial first, headers second.** The pin headers are far too tall for
  a closed case. Solder the socket, try the board in the machine with the case
  shut, then solder the headers for bench work. The keyboard has to be off or
  lifted once they are fitted.
- **4 layers, not 2**: a whole ground plane under the 28 MHz clock costs little and
  removes a doubt from the timing measurements.
- **Buffers on top, above the socket pads** (which are on the underside only), so
  the 5 V stubs stay under 15 mm (`hw/clip/tools/check_lengths.py`).
- J2 keeps 9 grounds for 27 signals, with the clock between two of them. Use a lead
  of 10 cm or less to the FPGA board. TP4 (clock) has a ground point beside it for a
  scope.
- The AP2112K starts into the 41 uF: its data sheet gives 50 mA into a short, so
  the capacitors charge in under 3 ms.
- J4 (5 V) is joined to the Amiga's 5 V with no diode. Use it to measure, or to power
  the board on the bench with no Amiga attached; never feed it while the board is on
  Lisa.

**Stage 1 — revision A main board + HDMI board.** *Status 2026-12-23:* both
schematics are captured by script in `hw/main/` and `hw/hdmi/` (`make check` in
each); decisions, sums and unverified items are in docs/SCHEMATIC_NOTES.md. The
gateware builds with the real pin locations and meets timing. *2026-12-29:* both
boards are laid out and pass the design rule check (`make layout`, `make drc` and
`make fab` in each directory). Nothing has been ordered.
 Bring-up order: rails, FPGA
configuration over JTAG, ADV7513 test pattern, capture to frame store, 576p output,
frame lock, scaling modes, audio.

**Stage 2 — firmware features.** Amiga-side config tool, on-screen overlay,
per-mode settings in flash, firmware update from the Amiga with a fallback image,
scanline effects, 31 kHz input modes.

**Stage 3 — revision B.** Shrink, remove the ADC and 5 V header if unneeded,
consider the keyboard tap for live adjustment. If the 144-pin QFP version with
built-in 32-bit SDRAM (GW2AR-LV18EQ144) can be bought, it removes both the BGA and
the SDRAM; with 16 data taps the I/O count fits.

## 9. Decisions

| Decision | By | Why |
|---|---|---|
| Gowin GW2A-LV18PG256 rather than ECP5 | Owner, 2026-12-22 | Existing Gowin flow; 1.0 mm BGA; one fewer rail |
| Tap D16-D31 only | Claude | Schematic shows register and Paula data on those lines |
| One 32-bit SDRAM, one pixel per word | Claude | A 16-bit part cannot carry interlaced super-hires at 24-bit colour |
| Capture always on the 35 ns grid | Claude | AGA positions pixels to 35 ns in every resolution |
| HDMI socket in the rear expansion opening, far left | Owner, 2026-12-22 | Existing opening, no case cutting |
| Bus sample points are settings | Claude | The spec leaves the write-data timing unclear; fix on the bench |
| FPGA balls chosen from the layout, in the order the tracks arrive | Claude, 2026-12-28 | Red, green, data and address reach the FPGA on the top layer without vias; timing still met |
| Nine spare buffer channels removed | Claude, 2026-12-28 | Room; every signal the design uses is tapped |
| 33 ohm series resistors as arrays of four | Claude, 2026-12-28 | Same buffer layout as the stage 0 board |
| FFC pin order reversed on both boards | Claude, 2026-12-28 | The HDMI pairs run straight across, 2.3 mm, no crossing |

## 10. Owner questions, answered from documents (2026-12-28)

| Question | Answer |
|---|---|
| Clearance around Lisa | No figure published. Stay inside the MK3 outline and height (section 6) |
| Rear opening and cable | Far left seen from behind, about 59 x 21 mm, 300 mm cable (section 6) |
| Lisa pin 1 | Standard PLCC-84, proved from Commodore's copper (PINOUT.md) |
| Stage 0 first? | Yes (decided by Claude). Socket grip and closed-case fit are the two things no document can answer, and it is the cheap way to find out |

Nothing here blocks laying out Stage 0. Before ordering the main board, try the
Stage 0 board with the case closed.

## Sources

- Commodore rev 1D4 board copy and ReAmiga 1200 files (positions, copper): http://www.reamiga.info/webfiles/R1200/
- MK3 mounting instructions: https://www.manualslib.com/manual/2049797/Individual-Computers-Indivision-Aga-Mk3-1200.html
- MK3 fitted in an A1200 (photographs): https://www.edsa.uk/blog/indivision-aga-mk3-part-2 and https://lyonsden.net/indivision-aga-mk3-flicker-fixer/
- A1200 rear and interior photographs: http://www.primrosebank.net/computers/amiga/photos/amiga_photos.htm
- Supply current by configuration: https://www.ianstedman.co.uk/amiga-power-supply-guide/
- PLCC-84 socket rating: https://www.digikey.com/en/products/detail/3m/8484-11B1-RK-TP/1026476

- Commodore, *Integrated Circuit Specification for the Lisa Display Controller*, 08/15/91:
  https://www.devili.iki.fi/mirrors/haynie/chips/aa/lisaspec.pdf
- A1200 rev 2 schematic: https://www.amigawiki.org/dnl/schematics/A1200_R2.pdf
- Lisa pin table: https://www.amigawiki.org/doku.php?id=en:parts:lisa
- Gowin GW2A data sheet DS102: https://www.mouser.com/datasheet/2/1033/DS102E-2820901.pdf
- Gowin GW2A/GW2AR schematic manual UG206:
  https://dl.sipeed.com/TANG/Nano_20K/8_Gowin_manual/EN/UG206-1.8.8E_GW2A(R)%20series%20of%20FPGA%20Products%20Schematic%20Manual.pdf
- ADV7513 data sheet: https://www.analog.com/media/en/technical-documentation/data-sheets/adv7513.pdf
- ADV7513 programming guide: https://www.analog.com/media/en/technical-documentation/user-guides/ADV7513_Programming_Guide.pdf
- Indivision AGA MK3: https://wiki.icomp.de/wiki/Indivision_AGA_MK3
- Review with HDMI-audio notes: https://www.iljitsch.com/2020/09-23-review-indivision-aga-mk3-for-the-amiga-1200.html
