# Gateware structure and module interfaces

This is the contract between the modules. Change it here first, then in the code.

## Conventions

- Verilog-2001, one module per file, file name = module name. No vendor primitives
  under `rtl/`; PLLs, I/O cells and tristates live in `fpga/gowin/`.
- Synchronous, active-high reset named `rst`. All outputs registered unless stated.
- "Pulse" / `_stb` means high for exactly one clock of the module's clock.
- Memories are inferred from plain synchronous-read RAM templates so Gowin maps
  them to block RAM.
- Every setting that depends on real-bus timing is an input port (`cfg_*`), not a
  constant. Nothing about the A1200 bus has been measured yet.
- Tests: `sim/<area>/`, run with `make test` using Icarus Verilog (`iverilog -g2005`,
  `vvp`). Self-checking; print `PASS`/`FAIL` per test and exit non-zero on any fail.

## Clock domains

| Clock | Source | Rate | Used by |
|---|---|---|---|
| `clk28` | PLL from Lisa C28OUT, phase adjustable | 28.37516 MHz PAL, 28.63636 MHz NTSC | bus snoop, beam sync, capture, audio |
| `clk_mem` | same PLL, ×4 | 113.5 MHz | SDRAM |
| `clk_pix` | Si5351 | 27 / 74.25 / 148.5 MHz | output timing, scaler |

Treat all three as asynchronous to each other. Only `framestore` crosses domains.

## Amiga facts the logic relies on

- CCK = clk28 / 8. One CCK cycle is one chip-bus slot.
- Alice puts a register address on RGA[8:1] every slot (idle = $1FE). Lisa samples
  RGA on the falling edge of CCK. Write data is on DRD[31:16] later in the slot.
- The first refresh slot of every line carries a strobe address: STREQU $038 on
  equalisation lines, STRVBL $03A on the other vertical-blank lines, STRHOR $03C on
  all remaining lines. NTSC long lines also carry STRLONG $03E in the next slot.
- A line is 227 CCK (1816 clk28 cycles); NTSC alternates 227 and 228.
- Frames are 312 or 313 lines (PAL), 262 or 263 (NTSC). Interlace alternates the
  two lengths; non-interlaced screens repeat one length.
- Paula register data and Lisa register data use the same 16 lines.

## Frame store geometry

- `FB_W` = 1536 pixels per line (maximum), `FB_LINES` = 592.
- A frame-store line number is `2*row + field` for interlaced input and `2*row` for
  non-interlaced input, where `row` counts captured lines within a field.
- SDRAM: 2M × 32, 4 banks × 2048 rows × 256 columns. Word address =
  `{line[9:0], x[10:0]}`; bits [31:24] of each word are unused.

## Modules

### `bus_snoop` (clk28) — `rtl/snoop/`

Recovers register accesses from the tapped bus.

| Port | Dir | Meaning |
|---|---|---|
| `cck_i`, `rga_i[8:1]`, `drd_i[15:0]` | in | Pins, already registered once at the I/O |
| `cfg_rga_tap[3:0]`, `cfg_dat_tap[3:0]` | in | Sample points, in clk28 cycles after the detected CCK fall. Defaults 0 and 4 |
| `cck_tick` | out | Pulse once per CCK cycle (at phase 0) |
| `cck_ph[3:0]` | out | Phase counter, 0 at the detected fall, saturates at 15 if CCK stops |
| `reg_stb` | out | Pulse: one bus slot decoded |
| `reg_addr[8:0]` | out | Register offset `{rga, 1'b0}`, $000-$1FE |
| `reg_data[15:0]` | out | Data sampled for that slot |

`core_top` delays RGA and DRD by four clocks ahead of this module, one more than
the CCK synchroniser, so tap 0 samples the pins just before the true CCK fall and
tap 4 samples them 105-140 ns after it. Those match the Lisa spec windows (RGA
30 ns either side of the fall; data from 90 ns after the fall to 10 ns after the
next rise).

CCK is synchronised with two flops. RGA is latched when `cck_ph == cfg_rga_tap`,
data when `cck_ph == cfg_dat_tap`. `reg_stb` fires at the data latch and pairs the
data with the address most recently latched before that clock edge. Every slot
produces a `reg_stb`, including idle ($1FE) and read slots.

### `beam_sync` (clk28) — `rtl/snoop/`

| Port | Dir | Meaning |
|---|---|---|
| `reg_stb`, `reg_addr[8:0]` | in | From `bus_snoop` |
| `line_stb` | out | Pulse at each line start (strobe $038/$03A/$03C seen, or flywheel) |
| `hcnt[10:0]` | out | clk28 cycles since `line_stb`; 0 on the cycle after it; saturates |
| `vcnt[9:0]` | out | Line number in the frame; 0 = first STREQU line after a non-STREQU line |
| `vbl` | out | Current line is a STREQU or STRVBL line |
| `frame_stb` | out | Pulse, coincident with the `line_stb` of line 0 |
| `frame_lines[9:0]` | out | Length of the frame that just ended |
| `interlaced` | out | The last two frames differed in length |
| `cur_long` | out | The current frame is the long one (predicted: opposite of the last frame when interlaced, same as the last frame otherwise) |
| `pal` | out | `frame_lines` > 288 |
| `locked` | out | Two consecutive frames of 250-320 lines with real strobes |

Flywheel: if no strobe arrives within the previous line length plus 8 clk28 cycles,
generate `line_stb` anyway; drop `locked` after 16 consecutive missing strobes.
`vcnt`, `vbl` and the frame outputs change on the same edge as `line_stb`. Strobes
less than a quarter line after a line start are ignored. `cur_long` is valid from
the third frame. STRLONG is ignored. Open point for the bench: if a real Amiga
issues two separate runs of STREQU lines in one frame, `vcnt` would restart at the
second.

### `paula_audio` (clk28) — `rtl/snoop/`

A register-accurate copy of Paula's four audio channels, driven only by
`reg_stb/reg_addr/reg_data` and `cck_tick`. Follows the channel state diagram in
the Amiga Hardware Reference Manual (states 000, 001, 101, 010, 011). After DMA
is switched on the first data word is discarded and play starts with the second,
as the manual states ("Because of pipelining in Agnus, the first data word must be
thrown away"); the copy has to do the same to stay in step with the real chip.
Not modelled: AUDxLEN and the end-of-block interrupt, so after DMA is switched off
the copy may stop one word earlier or later than the real chip. Mirrors
DMACON ($096), ADKCON ($09E), INTREQ ($09C, audio bits 7-10, including the bits the
channel itself sets), and per channel AUDxPER, AUDxVOL, AUDxDAT ($0A6/$0A8/$0AA
+ $10 per channel). Volume and period modulation (ADKCON attach) are in scope.

Outputs `left[15:0]`, `right[15:0]`, signed, updated every `cck_tick`.
Left = channels 0 + 3, right = channels 1 + 2. Each channel is sample (−128..127)
× volume (0..64); the sum of two channels is scaled to use 16 bits without clipping.

### `audio_out` (clk28) — `rtl/snoop/`

Box-averages `left/right` over each 48 kHz period (exact division by the number of
`cck_tick`s in the period) and emits `pcm_l[15:0]`, `pcm_r[15:0]`, `pcm_stb`.
The 48 kHz period comes from a phase accumulator on clk28 with separate increments
for the PAL and NTSC clock (`pal` input). Also contains `i2s_tx`: standard I2S,
64 × fs bit clock, 16-bit data left-justified in 32-bit slots, MSB one bit after
the LRCLK edge; outputs `i2s_sclk`, `i2s_lrclk`, `i2s_sdata`.

### `lisa_capture` (clk28) — `rtl/video/`

| Port | Dir | Meaning |
|---|---|---|
| `rgb_i[23:0]`, `blank_i` | in | Pins, registered once at the I/O. `{R,G,B}`. `blank_i` is high while blanked; the Lisa pin is the opposite (low while blanked) and `core_top` inverts it |
| `line_stb`, `hcnt`, `vcnt`, `frame_stb`, `interlaced`, `cur_long`, `locked` | in | From `beam_sync` |
| `cfg_h_start[10:0]`, `cfg_h_width[10:0]` | in | First captured `hcnt` and pixel count (≤ 1536). Defaults 360, 1440 |
| `cfg_v_start[9:0]`, `cfg_v_rows[9:0]` | in | First captured `vcnt` and row count (≤ 296). Defaults 26, 286 (26 + 288 would run past a 312-line frame) |
| `cfg_field_swap`, `cfg_force_prog` | in | Swap field order; treat input as non-interlaced |
| `wr_line_stb`, `wr_line[9:0]` | out | Start of a line and its frame-store line number |
| `wr_px_stb`, `wr_px[23:0]` | out | One pixel, in order |
| `wr_line_end` | out | Pulse after the last pixel |
| `st_interlaced`, `st_rows[9:0]` | out | Latched at `frame_stb`, for the output side |

Pixels are forced to black while `blank_i` is high. Interlace state is latched at
`frame_stb` so it cannot change part-way down a frame. Nothing is written while
`locked` is low. Field order is an assumption until seen on a real machine: the
long frame is field 0, and `cfg_field_swap` inverts it.

### `framestore` (clk28, clk_mem, clk_pix) — `rtl/video/`

Write side (clk28): `wr_line_stb`, `wr_line[9:0]`, `wr_px_stb`, `wr_px[23:0]`,
`wr_line_end`. The line is collected in one of two dual-clock line buffers and
written to SDRAM after `wr_line_end`. Two are needed: writing a 1536-pixel line
takes about 14 µs and the gap between lines is about 10 µs. At least 64 clk28
cycles separate `wr_line_end` from the next `wr_line_stb`. If a line starts while
its buffer is still full, that line is dropped and `wr_overrun` sets (sticky).

Read side (clk_pix): two line buffers ("banks").

| Port | Dir | Meaning |
|---|---|---|
| `rd_req`, `rd_line[9:0]`, `rd_bank` | in | Pulse: fill bank `rd_bank` with line `rd_line` |
| `rd_ack` | out | Pulse: that fill has finished |
| `rd_sel`, `rd_addr[10:0]` | in | Bank and pixel to read |
| `rd_data[23:0]` | out | Valid one clk_pix cycle after `rd_sel/rd_addr` |

One request at a time: no new `rd_req` before `rd_ack`. A bank must not be read
while it is being filled.

Memory side (clk_mem): `cfg_line_words[10:0]` (pixels per line to transfer, ≤ 1536),
and SDRAM pins `sd_cke, sd_cs_n, sd_ras_n, sd_cas_n, sd_we_n, sd_ba[1:0],
sd_a[10:0], sd_dqm[3:0], sd_dq_o[31:0], sd_dq_oe, sd_dq_i[31:0]`. `sd_ready` after
initialisation.

Controller: full-page (256-word) bursts, CAS latency 3, parameter `CLK_HZ` for all
timing. Reads take priority over writes. Auto-refresh 4096 per 64 ms (both
data sheets), fitted between bursts. A 1536-pixel line read completes within
16.4 µs of `rd_req` at `CLK_HZ` = 113.5 MHz, including a write burst in progress
and two forced refreshes (measured in simulation). Read-data capture latency is
CAS latency + 2 clocks plus the `RD_EXTRA` parameter, to be set on real hardware.

### `video_out` (clk_pix) — `rtl/out/`

Timing generator, line fetcher and nearest-neighbour scaler.

Settings (quasi-static): `cfg_h_active, cfg_h_fp, cfg_h_sync, cfg_h_bp,
cfg_v_active, cfg_v_fp, cfg_v_sync, cfg_v_bp` (12 bits each), `cfg_hs_pol,
cfg_vs_pol` (1 = positive); picture window in output pixels `cfg_win_x, cfg_win_y,
cfg_win_w, cfg_win_h`; source origin `cfg_src_x[10:0]`, `cfg_src_line[9:0]`;
`cfg_h_step[15:0]`, `cfg_v_step[15:0]` as unsigned 4.12 fixed point (source pixels
per output pixel, frame-store lines per output line); `cfg_progressive` (source is
non-interlaced: use only even frame-store lines).

Settings are sampled only around reset: set them, then pulse `rst`. The exception
is `cfg_progressive`, because interlace can start and stop while the output runs.
It must be synchronous to clk_pix. It is sampled at the start of the last window
row of each frame and applies to the whole of the next frame.

Outputs: `vid_rgb[23:0]`, `vid_de`, `vid_hs`, `vid_vs`, aligned to each other;
`out_frame_stb` (pulse at the start of vertical sync) for the frame lock; and the
`framestore` read-side ports.

Source line for output row `r` inside the window: `cfg_src_line + floor(r * v_step)`,
with bit 0 cleared when `cfg_progressive`. Source pixel for column `c`:
`cfg_src_x + floor(c * h_step)`. Outside the window the output is black.

Fetch rule: request the next different source line into the idle bank at the moment
the current line is first displayed, so the fill has one whole output line (two
or more when each source line is shown more than once). The first row of a frame
is requested as soon as the previous frame's window ends, so it has the whole
vertical blanking; straight after reset it has `cfg_win_y + 1` lines.

The frame store's worst fill time is 16.4 µs. The shortest budgets in the
`mode_rom` formats are 22 µs (720p60) and 29.6 µs (1080p, each source line shown
twice). A 1080p60 format with `cfg_v_step` of 1.0 or more would have 14.8 µs and
would not fit.

### `core_top` — `rtl/top/`

Wires the modules together, registers the socket inputs, delays RGA/DRD (see
`bus_snoop`), holds `video_out` in reset until the SDRAM is ready, and takes the
output format from `mode_rom` (six fixed CEA formats) until the control block
exists. The Gowin wrapper is `fpga/gowin/a1200hdmi_top.v`.

### `cfg_regs` (clk28) — `rtl/cfg/`

Settings written from the Amiga. The board only listens to the chip bus, so
settings are write-only and nothing can be read back. The Amiga writes words to
the unused chip register $1F0: first the magic word $A1C0, then
`{index, value}` for one byte of a shadow set. Index $FF value $5A copies the
shadow set to the live settings in one clock; index $FE value $A5 reloads the
defaults into the shadow set. The byte map is in the file header.

A bad `cfg_rga_tap`/`cfg_dat_tap` can stop the block hearing further writes.
Recovery is a power cycle, which reloads the defaults. An Amiga keyboard reset
does not clear the settings. Keeping settings in flash is a later stage.

A third flag, `blank_inv`, reverses the BLANK polarity and is for the bench only.
Until 2026-12-28 the gateware read BLANK the wrong way round, and the testbenches
made the same mistake, so they passed; on a real machine the picture would have
been black. The old design now fails `sim/top`.

Two flags were added on 2026-12-24: `dvi` (send no HDMI packets, for monitors
that mis-handle them; this also means no sound) and `audio_adc` (pass the
PCM1808's I2S output to the ADV7513 instead of the rebuilt Paula sound).

`tools/amiga/mksettings.py` makes a small AmigaDOS program that sends a chosen
set of settings. Its 68000 code is hand-assembled and has not been run on an
Amiga or an emulator.

### Resets

`rst_sync` asserts at once, without a clock, and releases two clock edges after
its input goes low. This matters for clk_pix, which does not run until `ctrl`
has programmed the Si5351. The clk_pix side of `framestore` (`rd_rst`) and
`video_out` are both held in reset while the pixel clock is absent or being
changed. `sim/sys` found the original fault: with a clocked-only reset the first
line request after power-up was lost and no picture ever appeared.

### `sys_top` — `rtl/top/`

Joins `core_top`, `cfg_regs` and `ctrl`. Every settings commit holds the output
stage in reset for a short time while the new values settle, and `ctrl` holds
it while the pixel clock is being reprogrammed. The lock phase setting is in
units of 32 clk28 ticks; the default of 8 input lines is provisional.

### `ctrl` — `rtl/ctrl/`

I2C master, Si5351A and ADV7513 set-up, hot-plug handling and the frame-lock
loop. Four files: `ctrl.v`, `ctrl_i2c.v`, `ctrl_rom.v` (the register program)
and `ctrl_lock.v`. The header of `ctrl.v` lists every register value with the
document and page it came from.

- **Start-up.** Waits 200 ms, polls the Si5351 until it is ready, programs PLLA
  and output 0 for the mode (27, 74.25 or 148.5 MHz from the 25 MHz crystal),
  then programs the ADV7513 (about 80 register writes in all). The ADV7513 loses most
  of its registers when hot-plug goes low, so it is polled every 20 ms and
  reprogrammed after a hot plug.
- **Mode change.** Any change of `mode`, `cfg_wide`, `cfg_dvi` or `cfg_audio_adc` raises `pix_rst_req`,
  reprograms both chips and releases the output stage once the clock is back.
- **Frame lock.** Measures the delay from the Amiga's frame strobe to the output
  frame strobe and trims the Si5351 fractional divider (registers 30-33 only, no
  PLL reset) to hold it at `cfg_lock_phase`. At full size in simulation it locks
  in 162 frames (3.2 s) with no residual rate error. If the input is more than
  about 0.4 % off the output rate (for example PAL into a 60 Hz mode) it free-runs
  with no trim and sets `st_free_run`.
- **Input clock delay.** Writes ADV7513 register 0xBA = 0x70: bits 7:5 = 011
  ("no delay"), bit 4 left at its reset value of 1 (internal HDCP EEPROM and its
  pull-ups).
- **DVI.** With `cfg_dvi` set, register 0xAF is written 0x14 (DVI) instead of
  0x16 (HDMI): no packets, so no sound and no format code. This is the manual
  answer for monitors that mis-handle HDMI packets, since EDID is not read.
- **ADC clock.** With `cfg_audio_adc` set, Si5351 output 1 gives exactly
  12.288 MHz for the PCM1808, from the second PLL (25 MHz x (35 + 1217/3125),
  divided by 72) so the frame-lock trim does not move it. Otherwise output 1 is
  off.
- **Size.** 1416 logic cells in a synthesis-only build before the DVI and ADC
  clock additions, about two thirds of it the lock arithmetic.

Limits: EDID is not read, so the choice between HDMI and DVI is a setting, not
automatic. The audio MCLK is not supplied;
the programming guide says it is optional for I2S, so the open question is
whether bit and word clocks divided from clk28 are clean enough. The crystal
load setting (`XTAL_CL`) is 8 pF, to match NDK STD-CSR-6.

Questions only the bench can answer: whether the Si5351 output stays clean while
the divider is rewritten, whether displays hold lock while the clock is trimmed
(up to 226 ppm per frame while pulling in), clock jitter at 148.5 MHz, and how
displays treat forced HDMI with full-range RGB.

### Not yet written

EDID read and automatic DVI selection; saving settings in flash. The PCM1808
path is a straight pass-through of the ADC's I2S pins in `a1200hdmi_top.v` and
is not simulated.

## Verification status

Nothing has run on real hardware. Simulation and build results, last re-run 2026-12-24:

| Check | Result |
|---|---|
| `sim/snoop` (bus snoop, beam sync, Paula, audio out) | 278 checks pass |
| `sim/video` (capture, frame store, SDRAM controller) | 176 checks pass; SDRAM model reports no timing violations |
| `sim/cfg` (settings from the Amiga) | 34 checks pass; 26 of 26 mutants caught (`python3 mutants.py`) |
| `sim/out` (timing generator, scaler, fetch) | 128 checks pass, 47 of 47 mutants caught; all six CEA formats measured from the pins |
| `sim/ctrl` (I2C, Si5351 and ADV7513 programming, frame lock, DVI and ADC-clock settings) | 1347 checks pass (192 + 877 + 51 + 111 + 116); fault injection as reported by the agents that ran it: 64 of the first 67 caught (3 argued to be harmless), then 30 of 30 for the later additions. The first 67 were not all re-run on the final files |
| `sim/top` (pins in, pixels out, bus timed to the Lisa spec limits) | see below |
| `sim/sys` (as `sim/top`, plus settings written over the simulated chip bus, control block programming Si5351 and ADV7513 models over I2C, and a mode change to 720p from the Amiga) | passes |
| Gowin place-and-route, whole design, real pin locations (`a1200hdmi.cst`), GW2A-LV18PG256C8/I7 | 19 % logic, 13 of 46 block RAMs, 152 I/O; timing met |

Achieved clock rates from place-and-route with pins fixed. There are no
input or output delay constraints yet, so timing at the Lisa, SDRAM and ADV7513
pins is not checked by the tool:

| Clock | Needed | Achieved |
|---|---|---|
| clk_pix | 148.5 MHz | 215 MHz |
| clk28 | 28.4 MHz | 90 MHz |
| clk_mem | 113.5 MHz | 118 MHz |

The memory clock figure has ranged from 114 to 141 MHz over the builds so far,
moving with placement. It has always met 113.5 MHz but the margin is thin; the
SDRAM controller's longest path wants a pipeline stage before this is relied on.

A 141.9 MHz memory clock (5 × C28) missed timing by 0.3 ns, so 113.5 MHz stands.

### SDRAM pin timing (hand calculation, 2026-12-23)

The Gowin tool treats a clock forwarded to a pin as having no delay, so it
cannot check the SDRAM pins by itself. A trial build with input and output
delays (not kept in `a1200hdmi.sdc`) was used to read the real path delays, and
the sums below were done by hand. Times are in ns after the ideal `clk_mem`
edge, at 113.5 MHz (period 8.81), with the SDRAM clock at 180 degrees.

| Quantity | Slow corner | Fast corner | Source |
|---|---|---|---|
| Clock arrival at FPGA flops | 4.36 | 2.90 | tool |
| Command/address at the pin after the launching edge | 9.18 to 10.34 | 5.9 to 6.65 | tool (slow), scaled (fast) |
| Data input pin to flop (flops are in the I/O cells) | 2.31 | 1.39 | tool |
| SDRAM clock rise at the pin | 12.68 | 9.7 | **estimated**: flop clock arrival + I/O cell output delay + half a period |

SDRAM needs 1.5 set-up and 1.0 hold on its inputs, and gives data from 5.4
after its clock until 2.5 after the next (Etron EM638325-6, CL 3).

| Check | Slow | Fast | Needed |
|---|---|---|---|
| Command/address set-up at the SDRAM | 2.3 | 3.0 | 1.5 |
| Command/address hold at the SDRAM | 5.3 | 5.0 | 1.0 |
| Read data set-up at the FPGA flop | 1.6 | 4.0 | about 0.1 |
| Read data hold at the FPGA flop | 4.3 | 1.9 | about 0.1 |

The read data is captured four clocks after the edge that launches the READ
command, which is what the controller does with `RD_EXTRA` = 0. So the default
clock phase and latency are consistent on paper, with the smallest margin 0.8 ns
(command set-up) before board trace delay. The SDRAM clock pin delay is an
estimate because the tool does not report it; the phase can be moved in 0.55 ns
steps (PLL `PSDA_SEL`) if the bench shows otherwise. The ISSI IS42S32200L-6
alternative has the same figures (5.4, 2.5, 1.5) and a shorter hold (0.8), so
the same sums cover it.

### ADV7513 pin timing (hand calculation, 2026-12-23)

All 27 video outputs and the forwarded clock leave from flops in the I/O cells
on the same clock, so they reach the pins together (8.3 ns after the clock pin,
slow corner; the tool shows the same figure for every data pin). The forwarded
clock is inverted, so its rising edge is half a pixel period after the data
changes: 3.37 ns at 148.5 MHz. The ADV7513 needs 1.8 ns set-up and 1.3 ns hold
(data sheet), leaving about 1.6 ns and 2.1 ns before pin-to-pin and board skew.

This assumes the chip's input clock delay is set to "no delay" (register 0xBA
bits 7:5 = 011). Its power-on value is -1.2 ns, which would cut the set-up
margin to about 0.4 ns, so `ctrl` writes 0xBA = 0x70. The delay moves in 0.4 ns
steps if the bench needs it.

### Lisa pin timing and the capture phase

Lisa's video may change within 10 ns either side of the falling edge of C28OUT
(Lisa spec), so the stable window is centred on the rising edge and is 15 ns
wide. Clock and data pass through the same buffer package, so they arrive at
the FPGA pins with that relationship. Inside the FPGA the capture clock reaches
the input flops about 3 to 4 ns after the data does (place-and-route figures
for the clock pad, PLL and clock net against the data pad). The capture PLL
phase is therefore a setting (`cfg_cap_phase`, settings byte $0D, 2.2 ns
steps) with a default of 15, which is 2.2 ns early and puts the sample point
1 to 2 ns after the middle of the window on paper.

The first version had this phase fixed at 180 degrees, which samples just after
the falling edge, inside the region where the data may be changing. The
simulations could not show that, because they model the bus and not the FPGA's
internal clock delays. The real margin has to be found on the bench by stepping
the phase and looking for the two edges of the working range. Changing the
phase may glitch clk28 once.

Limits of this evidence:

- The SDRAM model and the Paula expectations were written for this project, so
  they are not independent references. The SDRAM timing numbers were taken from
  the Etron and ISSI data sheets.
- `sim/top` is independent of the module tests: its bus timing comes from the Lisa
  spec, and it checks every output pixel against what was driven on the pins. It
  uses a reduced raster (50 CCK lines, 40-line frames), not full PAL frames.
- Each agent-written module was mutation-tested by its author; all planted faults
  were caught except one shown to be equivalent.
