`timescale 1ns/1ps
// ctrl - control block of the A1200 scandoubler / HDMI board.
//
// Three jobs, one clock (clk28) and one I2C bus:
//   1. I2C master, about 100 kHz, open drain, clock stretching, NACK detection.
//   2. Sets up the Si5351A pixel clock (CLK0 = 27, 74.25 or 148.5 MHz from a 25 MHz
//      crystal; optionally also CLK1 = 12.288 MHz for an audio ADC) and the ADV7513
//      HDMI transmitter, from a table (ctrl_rom.v).  No processor; the sequencer is a
//      small state machine that steps through the table.
//   3. Frame lock: trims the Si5351A PLL so that the output frame rate equals the
//      Amiga's frame rate and the output frame starts a fixed time after the input
//      frame (ctrl_lock.v).
//
// EDID is NOT read.  The video mode comes from `mode` and `cfg_wide`; the sink is
// assumed to accept the chosen mode.  The ADV7513 is forced into HDMI mode, or into
// DVI mode when `cfg_dvi` is set.
//
// ---------------------------------------------------------------- ports
//   clk28              28.375 MHz (PAL) or 28.636 MHz (NTSC); everything except the
//                      output frame strobe runs on it
//   rst                synchronous reset, active high
//   scl_oe, sda_oe     1 = pull the line low, 0 = release (external pull-ups)
//   scl_i, sda_i       the pin levels (synchronised inside)
//   mode[2:0]          0,1 = 27 MHz (576p50, 480p60); 2,3 = 74.25 MHz (720p50, 720p60);
//                      4,5 = 148.5 MHz (1080p50, 1080p60); 6,7 behave as 0
//   cfg_wide           16:9 picture in the two 27 MHz modes (VIC 18/3 instead of 17/2);
//                      ignored in the HD modes
//   cfg_dvi            1 = DVI output: ADV7513 register 0xAF is written 0x14 (DVI, the
//                      reset value) instead of 0x16 (HDMI).  Nothing else changes.
//                      Counts in every mode
//   cfg_audio_adc      1 = the Si5351A also outputs exactly 12.288 MHz on CLK1 (clock of
//                      an audio ADC), from PLLB, so that the frame-lock trim of PLLA does
//                      not move it.  0 = CLK1 stays powered down and disabled.  Counts in
//                      every mode.  (cfg_dvi and cfg_audio_adc are in the clk28 domain and
//                      must be stable, like cfg_wide; no synchroniser inside.)
//   cfg_lock_phase     wanted time from in_frame_stb to the output frame strobe, in clk28
//                      ticks.  Include the 3 to 5 tick latency of the strobe crossing.
//   hpd_i, int_i       ADV7513 hot-plug and INT pins; only hints (a change makes the
//                      block poll register 0x42 at once instead of at the next 20 ms poll)
//   in_frame_stb       one clk28 pulse per Amiga frame (per field when interlaced)
//   in_locked          the Amiga video timing is valid; low = free run
//   clk_pix            the Si5351A output clock
//   out_frame_stb_pix  one clk_pix pulse per output frame (from video_out)
//   pix_rst_req        high = hold the pixel-clock logic (video_out) in reset: set at
//                      reset, before any change to the Si5351A, released 10 ms after
//                      CLK0 is enabled.  The parent must OR it into the video_out reset
//   st_hpd             hot plug seen at the last poll of ADV7513 register 0x42
//   st_ready           ADV7513 fully programmed and hot plug present
//   st_frame_locked    output frame start is within 0.39 % of a frame of the target
//   st_free_run        clock at its nominal frequency (rates differ, input invalid, or
//                      not yet settled)
//   st_i2c_err         sticky: a transaction failed after 3 retries; the whole sequence
//                      is repeated every second until it works; the flag stays set
//   st_seq_err         sticky: a Si5351A status bit did not clear in 100 ms (extra
//                      output, not in the original port list)
//   dbg_trim[19:0]     signed PLL trim in steps of 0.055 ppm (positive = faster clock)
//
// ---------------------------------------------------------------- sequence
//   reset -> pix_rst_req = 1 -> wait 200 ms (ADV7513 start-up) -> bus clear (nine SCL
//   pulses, STOP) -> ADV7513 power down -> Si5351A programmed in the order of the data
//   sheet's Figure 10 -> wait 10 ms -> pix_rst_req = 0 -> wait for hot plug (poll 0x42
//   bit 6; the pins only hint) -> ADV7513 power up, fixed registers, video, audio.
//   Then it polls 0x42 every 20 ms (and 0x41, to catch a glitch that reset the chip) and
//   writes the PLL trim when the loop changes it.
//   Hot plug lost -> ADV7513 power down, whole ADV7513 program repeated when it returns
//   (the chip resets its registers when HPD is low); the Si5351A is not touched.
//   mode, cfg_wide, cfg_dvi or cfg_audio_adc changed (modes 6/7 count as 0; cfg_wide counts
//   only in modes 0/1; cfg_dvi and cfg_audio_adc count in every mode)
//   -> pix_rst_req first, then both chips are reprogrammed.
//   I2C failure -> 3 retries, each after a bus clear; then st_i2c_err and a restart of
//   the whole sequence after 1 s.  A slave holding SCL low for 20 ms counts as a NACK.
//
// ---------------------------------------------------------------- clock domains
//   out_frame_stb_pix goes through rst_sync and pulse_xing (rtl/common) into clk28.
//   pulse_xing is held in reset by pix_rst_req.  The strobe arrives 3 to 5 ticks late;
//   that delay is part of cfg_lock_phase.  No other signal crosses clock domains.
//
// ---------------------------------------------------------------- registers
// Documents (copies in docs/refs/ctrl/):
//   PG   ADV7513 Programming Guide, Rev. B, March 2012 (page = PDF page = printed page)
//   HUG  ADV7513 Hardware User's Guide, Rev. 0
//   AN   Skyworks AN619 "Manually Generating an Si5351 Register Map", Rev. 0.8
//   DS   Si5351A/B/C-B data sheet, Rev. 1.3
// Every value below was read in those documents; nothing is from memory.
//
// ADV7513 (7-bit address 0x39).  Registers 0x00-0x93 and 0xAF-0xCC reset when HPD is
// low (PG Table 74, p.103).
//   0x41 = 0x50, then 0x10   power down, then power up (bit 6); default 0x50     PG p.14, p.149
//   wait 200 ms after power-up before the first access                          PG sec 4.1, p.14-15
//   0x98 = 0x03   0x9A = 0xE0   0x9C = 0x30   0x9D = 0x61   0xA2 = 0xA4   0xA3 = 0xA4
//   0xE0 = 0xD0   0xF9 = 0x00   fixed registers (0x9D[1:0] = 01, reset value of
//                      [7:4] is 0110; 0x9A[7:5] = 111)                          PG p.14, Table 14 p.25
//   0x15 = 0x20   input ID 0 (24-bit RGB 4:4:4, separate syncs), audio fs 48 kHz  PG p.141, Table 22 p.34
//   0x16 = 0x30   4:4:4 output, 8 bit; input style left at 00: "no need to set the
//                      Input Style" for ID 0                                    PG p.142, Table 16 p.27
//   0x17 = 0x00 / 0x02   bit 1: picture aspect ratio 4:3 / 16:9                   PG p.14, p.142
//   0x18 = 0x46   colour space converter off (bit 7 = 0), RGB in and out         PG p.143, sec 4.3.7
//   0x3B = 0xC0   bits 6:5 = 10: VIC set by register 0x3C (bit 7 reserved, kept 1)  PG sec 4.3.4 p.40, p.145
//   0x3C = VIC    17 (576p50 4:3), 18 (16:9); 2 (480p60 4:3), 3 (16:9); 19 (720p50);
//                      4 (720p60); 31 (1080p50); 16 (1080p60)                    PG p.145, sec 4.3.4
//   0x55 = 0x02   AVI InfoFrame: RGB, scan information S = 10 ("PC")            PG p.152
//   0x56 = 0x20 / 0x10   AVI picture aspect M = 10 (16:9) / 01 (4:3), R = 0000   PG p.152-153
//   0x57 = 0x08   AVI RGB quantisation range Q = 10, full range                 PG p.153
//   0xAF = 0x16   bit 1 = 1: HDMI mode (reset value 0x14 = DVI)                  PG p.14, sec 4.2.2, p.161
//   0xAF = 0x14   with cfg_dvi: bit 1 = 0 is DVI mode, no packets are sent; the other
//                      bits keep their reset values (bit 4 = 1, bits 3:2 = 01, bit 0 = 0,
//                      "must be set to default value").  DVI needs RGB; the
//                      colour space converter is off and the data are RGB   PG sec 4.2.2 p.18, p.161
//   0x01, 0x02, 0x03 = 0x00, 0x18, 0x00   N = 0x001800 = 6144 (48 kHz)           PG p.14
//   0x0A = 0x01   audio select I2S (bits 6:4 = 000), CTS automatic, MCLK ratio
//                      256 fs (bits 1:0, reset value)                           PG p.138, p.70
//   0x0B = 0x0E   reset value; bit 5 = 0: MCLK internally generated             PG p.71
//   0x0C = 0xBC   reset value: fs from register 0x15, I2S0-3 pins enabled, format 00
//                      = standard I2S                                           PG p.14, p.71
//   0x14 = 0x02   16-bit audio sample words                                     PG p.141
//   0x73 = 0x01   two audio channels                                            PG p.155
//   0xBA = 0x70   input video clock delay, bits 7:5 = 011 "no delay" (reset value 000
//                      is -1.2 ns).  Bits 4:0 keep their reset values, because they are not
//                      zero: bit 4 = 1 (internal HDCP EEPROM, on-chip pull-ups on MCL and
//                      MDA), bit 3 fixed 0, bit 2 = 0 (do not show AKSV), bit 1 = 0 (Ri
//                      two point check off), bit 0 not described, kept 0.  0x60 would also
//                      switch bit 4 off.  Reset by HPD low (range 0xAF-0xCC, Table 74
//                      p.103), so it is part of the program that is repeated after a hot
//                      plug.                           PG sec 4.3.2.1 p.32, p.35, register map p.162
//   The AVI InfoFrame, audio InfoFrame, audio sample and N/CTS packets are enabled by
//   reset (0x44 bits 3 to 6 = 1, PG p.150); nothing is written for them.
//
// Si5351A (7-bit address 0x60), 25 MHz crystal.  PLLA makes the pixel clock (CLK0) and is
// the one the frame-lock trim moves.  PLLB makes the 12.288 MHz audio clock (CLK1).
//   reg 0 bit 7 (SYS_INIT) polled until 0 before any write                       DS Fig 10 p.21, AN reg 0
//   reg 3 = 0xFF; regs 16-23 = 0x80; reg 15 = 0x00                               DS Fig 10 p.21, AN
//                      (reg 23 = 0x80 leaves FBB_INT = 0: PLLB in fractional mode)   AN reg 22-23 p.25-26
//   regs 26-33  PLLA feedback a + b / c with c = 2^19: P3 = 0x80000, P1 = 128a - 512 +
//                      b[18:12], P2 = {b[11:0], 7'b0}.  Modes 0,1: a = 34, b = 293601
//                      (VCO 864 MHz).  Modes 2-5: a = 35, b = 335544 (VCO 891 MHz).
//                      Register bytes: 26 = 0x00, 27 = 0x00, 28 = 0x00, 29 = 0x0F,
//                      30 = {a35, b[18:12]}, 31 = 0x80 + b[11:9], 32 = b[8:1],
//                      33 = {b[0], 7'b0}                                          AN sec 3.2 and regs 26-33
//   regs 34-41  PLLB feedback a + b / c for the audio clock, always written (also with
//                      cfg_audio_adc = 0, then PLLB runs unused): 25 MHz x (35 + 1217/3125)
//                      = 884.736 MHz, inside the 600-900 MHz VCO range (AN p.2).  c = 3125
//                      makes b/c exact: 1217/3125 = 0.38944.  P1 = 128*35 +
//                      floor(128*1217/3125) - 512 = 4480 + 49 - 512 = 4017 = 0x00FB1,
//                      P2 = 128*1217 - 3125*49 = 2651 = 0x00A5B, P3 = 3125 = 0x00C35.
//                      Register bytes: 34 = 0x0C, 35 = 0x35, 36 = 0x00, 37 = 0x0F,
//                      38 = 0xB1, 39 = 0x00, 40 = 0x0A, 41 = 0x5B   AN sec 3.2 p.3, regs 34-41 p.30-33
//   regs 42-49  multisynth 0, integer divider 32 (modes 0,1), 12 (modes 2,3), 6 (modes
//                      4,5), P3 = 1, P2 = 0: 42 = 0x00, 43 = 0x01, 44 = 0x00,
//                      45 = 0x0E / 0x04 / 0x01, 46-49 = 0x00                      AN sec 3.2 and regs 42-49
//   regs 50-57  multisynth 1, integer divider 72, R1 = 1, always written: 884.736 MHz / 72
//                      = 12.288 MHz exactly.  P1 = 128*72 - 512 = 8704 = 0x02200, P3 = 1,
//                      P2 = 0 (integer divides use the same equations with b = 0).
//                      50 = 0x00, 51 = 0x01, 52 = 0x00 (R1_DIV = 000, DIVBY4 off,
//                      P1[17:16] = 0), 53 = 0x22, 54 = 0x00, 55-57 = 0x00
//                      AN sec 4.1.2 p.5, regs 50-57 p.36-39
//   reg 16 = 0x4F   CLK0 powered up, integer mode, PLLA, source multisynth 0,
//                      drive 11 = 8 mA                                            AN reg 16 p.19
//   reg 17          CLK1 control.  cfg_audio_adc = 0: 0x80, powered down (as regs 18-23).
//                      cfg_audio_adc = 1: 0x6F = CLK1_PDN 0 (powered up), MS1_INT 1
//                      (integer mode, the divide of 72 is an even integer),
//                      MS1_SRC 1 (PLLB), CLK1_INV 0, CLK1_SRC 11 (multisynth 1),
//                      CLK1_IDRV 11 (8 mA)                                          AN reg 17 p.20, sec 4.1.2.1 p.5
//   reg 149 = 0x00  spread spectrum off                                          AN reg 149
//   reg 183 = 0x92  crystal load 10 = 8 pF , bits 5:0 written as 010010          AN reg 183 p.60
//   reg 187 = 0xD0  fanout enables, bits 7, 6, 4 "set to 1"                      AN reg 187 p.61
//   reg 177 = 0xAC  PLLA and PLLB soft reset: bit 7 = PLLB_RST, bit 5 = PLLA_RST,
//                      the data sheet's Figure 10 value ("Apply PLLA and PLLB soft
//                      reset, Reg. 177 = 0xAC")                                   DS Fig 10 p.21, AN reg 177 p.60
//   reg 0 mask polled to 0, then reg 3 written.  Bits of reg 0: 7 SYS_INIT, 6 LOL_B,
//                      5 LOL_A, 3 LOS_XTAL.  cfg_audio_adc = 0: mask 0xA8 (SYS_INIT,
//                      LOL_A, LOS_XTAL) and reg 3 = 0xFE (CLK0 enabled, CLK1 disabled).
//                      cfg_audio_adc = 1: mask 0xE8 (adds LOL_B) and reg 3 = 0xFC
//                      (CLK0 and CLK1 enabled; bit n = 0 enables CLKn)            DS Fig 10, AN reg 0 p.13, reg 3 p.17
//   Nominal error of the pixel clock: -0.015 ppm (27 MHz), -0.017 ppm (74.25 and
//   148.5 MHz).  The PLL trim rewrites registers 30-33 only: no PLL reset, so the
//   output keeps running; one trim step is 0.0552 ppm (modes 0,1) or 0.0535 ppm
//   (modes 2-5).  The VCO of PLLA stays below 895.5 MHz (limit 900 MHz); PLLB is at
//   884.736 MHz.  A trim write moves CLK0 only: CLK1 is on PLLB.
//
// Choices and open points about these values (what the documents settle and what not):
//   - Drive 8 mA (reg 16): the encoding is documented (AN p.19: 00 2 mA ... 11 8 mA).
//     The data sheet recommends a 50 ohm trace with an optional 0 ohm series resistor
//     for the default high drive (DS sec 7.6 Fig 16 p.25); load at most 15 pF (DS Table
//     7 p.10).  Whether the real trace rings is not known: NOT settled.
//   - AVI S = 10 (0x55): PG names the values 01 "TV" and 10 "PC" and does not say
//     overscan or underscan; PC = no overscan is a design choice.  NOT settled.
//   - AVI Q = 10 full range (0x57): documented encoding (PG p.153).  The video data
//     are 0 to 255 RGB, so "full" is the correct label; whether the sink honours it is
//     not known.
//   - Crystal load (reg 183, parameter XTAL_CL): internal load 6, 8 or 10 pF (AN p.60,
//     DS Table 8 p.11, sec 4.1.1 p.15).  The crystal is NDK NX3225SA-25MHz-STD-CSR-6:
//     Arrow, DigiKey, Mouser and LCSC all list STD-CSR-6 as 8 pF, so 8 pF is used.  (The
//     JLC listing says 10 pF.  A wrong guess shifts the clock by some tens of ppm, which
//     the frame-lock trim absorbs.)
//   - Reg 187 = 0xD0: settled by AN p.61 (set bits 7, 6 and 4).
//   - Reg 0xBA = 0x70 (input clock delay): the delay encoding is documented (PG p.35,
//     p.162: 011 = no delay, steps of 0.4 ns).  Whether no delay is right depends on the
//     board: the data sheet (Rev. B p.3) wants 1.8 ns set-up and 1.3 ns hold at 0.9 V,
//     the hardware user guide (Rev. 0) says 1 ns and 0.7 ns.  Measure when the board
//     exists.  NOT settled for the real board.
//   - 0x0C = 0xBC is the documented reset value, so nothing changes; the unused I2S
//     pins are enabled as after reset.  Board wiring of unused pins is not known.
//   - Audio without MCLK: settled.  PG Table 53 p.69 lists MCLK as optional for standard
//     I2S, HUG sec 1.3 p.8 "No audio Master Clock (MCLK) required", 0x0B bit 5 = 0
//     means MCLK internally generated.  The audio format the block expects is standard
//     I2S (0x0C bits 1:0 = 00), 16-bit words, 48 kHz, SCLK and LRCLK required.  How
//     0x0A bits 1:0 (256 fs, reset value) interact with the internal MCLK is not
//     documented beyond that; the reset value is kept.  Jitter on SCLK/LRCLK made by
//     dividing clk28 is not specified anywhere: NOT settled.
//   - INT pin: open drain (HUG sec 6.2.4 p.32).  The documents say only "active" and
//     "inactive", not which level.  The HPD and monitor-sense interrupts are enabled at
//     reset (0x94 bits 7:6 = 1, PG p.17) and the pin stays active until 0x96 is cleared
//     (PG p.131); this block never clears it, so int_i gives at most one early hint
//     and then does nothing.  Hot plug is found by polling, so this costs at most
//     20 ms.  hpd_i is the useful hint.  NOT settled: polarity.
//   - Input style (0x16 bits 3:2): settled, PG Table 16 p.27 says no need to set it.
//   - HDMI mode forced (0xAF = 0x16) unless cfg_dvi is set, because audio and the VIC need
//     it (DVI mode sends no packets, PG sec 4.2.2 p.18).  A DVI-only sink may not accept
//     the data islands; EDID is not read to find out, the user chooses with cfg_dvi.
//     NOT settled.
//   - The audio clock: PLLB is always programmed, even with cfg_audio_adc = 0.  Its VCO
//     (884.736 MHz) is then running without an output.  Whether PLLA (864 or 891 MHz) and
//     PLLB at those distances disturb each other's jitter is not in the documents read:
//     NOT settled.  Whether the ADC wants 12.288 MHz at 8 mA (drive) on its board is not
//     known either.
//
// ---------------------------------------------------------------- frame lock
//   One update per output frame (an update is 4 I2C writes, about 1.2 ms at 100 kHz).
//   The loop (ctrl_lock.v) is a velocity-form integrator: the trim moves by the
//   difference between the measured frequency error and a frequency target derived
//   from the phase error (target = minus one eighth of the two-event phase sum,
//   limited to a frequency offset of 0.39 %, which is also the pull-in speed limit).
//   Two-event averaging cancels the alternating length of interlaced fields (313 and
//   312 lines).
//   Limits: trim +-90112 steps (+-0.5 %), at most 4096 steps (226 ppm) per frame.
//   Free run (trim 0, st_free_run = 1) when in_locked is low, when no frame strobes
//   arrive, or when the input and output nominal frame rates differ by more than about
//   0.4 to 0.6 % (for example a PAL Amiga with a 60 Hz mode).  Tracking starts after 8
//   consecutive frames inside 0.39 % and ends outside 0.59 %.  st_frame_locked: mean
//   phase error below 0.39 % of a frame for 16 frames.
//   Loop bandwidth and settling: the slowest closed-loop pole is at |z| = 0.91 per frame
//   (numerical check over all six modes and both clocks), a time constant of 10.6 frames,
//   equivalent to a bandwidth of about 0.015 cycles per frame (0.75 Hz at 50 Hz).
//   Lock in simulation, real size (make full: real frame sizes, real I2C speed, Si5351A
//   model, interlaced PAL input to 576p50, start phase 0.45 of a frame):  locked after
//   162 frames (3.2 s); then the output frame rate matches the input to 0.00 ppm (the
//   resolution of the measurement is 0.018 ppm), mean phase 3.6 clk28 ticks from the
//   target (about 4 of those are the pulse synchroniser), trim 136 steps (7.5 ppm); the
//   trim reached 70368 steps (0.39 %) while pulling in; 796 trim writes in the run.
//   Scaled runs (frame sizes / 32, loop gain x32; make test): lock in 44 to 184 frames
//   over all start phases and modes; a numerical worst case for the loop gives 272.
//   Phase jitter: raw 0.4 to 0.5 clk28 ticks for non-interlaced input; interlaced input
//   alternates by half a line in the raw phase (inherent), 0.2 to 0.7 ticks after the
//   two-frame average.
//
// ---------------------------------------------------------------- size and checks
//   Gowin synthesis (V1.9.12.03, GW2A-LV18PG256C8/I7, synthesis only, no place and
//   route): 988 LUT + 428 ALU = 1416 logic cells (7 % of the device), 863 registers,
//   1 block RAM (the ROM); clk28 Fmax 112.7 MHz (28.6 MHz needed).  About two thirds
//   is the frame-lock datapath.  This is under 1500 but not "well under" it.  These
//   figures are from before cfg_dvi and cfg_audio_adc were added (17 more ROM entries,
//   two more flip-flops, a few more gates); synthesis was not repeated.
//   Tests: sim/ctrl.  make test = lint + 192 (I2C engine) + 877 (all modes, hot plug,
//   reset, I2C failure, cfg_dvi and cfg_audio_adc at power-up and changed while running)
//   + 51 (power-up timing, retries) + 111 (lock loop on an ideal plant) + 116 (lock loop
//   through the Si5351A model, also with the audio clock on) checks, all passing; make
//   full = the real-size lock case above, 14 checks (not repeated after the audio clock
//   was added).  Mutation test (sim/ctrl/mutants.py): 90 single-point changes to the four
//   files.  The first 67 were all run before cfg_dvi and cfg_audio_adc were added: 64
//   caught; the 3 that are not caught (r11, l04, l14) are explained in
//   sim/ctrl/CHECKPOINT.md.  After the addition only the 23 new ones (a01-a23) and the
//   7 whose text had to change (r05, r06, r09, r12, r13, r15, r16) were run: all 30
//   caught.  The other 60 were not run again.  Not run on hardware.

module ctrl #(
    parameter MS_DIV       = 28375,     // clk cycles per millisecond
    parameter I2C_DIV      = 71,        // clk cycles per quarter I2C bit (about 100 kHz)
    parameter STRETCH_MAX  = 567500,    // clk cycles a slave may hold SCL low (20 ms)
    parameter T_INIT_MS    = 200,       // wait after reset before the first I2C access
    parameter T_RETRY_MS   = 1000,      // wait before the whole sequence is retried
    parameter T_CLK_MS     = 10,        // wait after the Si5351 outputs are enabled
    parameter POLL_MS      = 20,        // hot-plug poll interval
    parameter GAP_MS       = 1,         // gap between polls of a Si5351 status bit
    parameter POLL_MAX     = 100,       // polls of a Si5351 status bit before giving up
    parameter RETRIES      = 3,         // repeats of a failed I2C transaction
    parameter [1:0] XTAL_CL = 2'b10,    // Si5351 crystal load: 01 6 pF, 10 8 pF, 11 10 pF
    parameter GS           = 0,         // loop gain shift, 0 except in scaled simulation
    parameter TRIM_MAX     = 90112,     // trim limit, steps of 0.055 ppm (0.5 %)
    parameter SLEW         = 4096       // largest trim change per frame, steps
) (
    input  wire        clk28,
    input  wire        rst,

    output wire        scl_oe,
    output wire        sda_oe,
    input  wire        scl_i,
    input  wire        sda_i,

    input  wire [2:0]  mode,
    input  wire        cfg_wide,
    input  wire        cfg_dvi,
    input  wire        cfg_audio_adc,
    input  wire [20:0] cfg_lock_phase,

    input  wire        hpd_i,
    input  wire        int_i,

    input  wire        in_frame_stb,
    input  wire        in_locked,
    input  wire        clk_pix,
    input  wire        out_frame_stb_pix,

    output reg         pix_rst_req,
    output wire        st_hpd,
    output wire        st_ready,
    output wire        st_frame_locked,
    output wire        st_free_run,
    output wire        st_i2c_err,
    output wire        st_seq_err,
    output wire signed [19:0] dbg_trim
);
    localparam [3:0] Q_INIT = 4'd0, Q_FETCH = 4'd1, Q_ISSUE = 4'd2, Q_WAITI = 4'd3,
                     Q_BCLR = 4'd4, Q_BCLRW = 4'd5, Q_GAP = 4'd6, Q_CLKW = 4'd7,
                     Q_SVC = 4'd8, Q_ERRW = 4'd9;
    localparam [1:0] P_WR = 2'd0, P_POLL = 2'd1, P_HPD = 2'd2, P_PWR = 2'd3;

    // ------------------------------------------------------------ configuration
    wire [2:0] m_e  = (mode >= 3'd6) ? 3'd0 : mode;
    wire       w_e  = cfg_wide & (m_e < 3'd2);
    wire [5:0] cfg_now = {m_e, w_e, cfg_dvi, cfg_audio_adc};
    reg  [5:0] cfg_q;
    wire       cfg_chg = (cfg_now != cfg_q);

    // ------------------------------------------------------------ ms timer
    reg [15:0] ms_cnt;
    wire       ms_tick = (ms_cnt == MS_DIV - 1);
    always @(posedge clk28) begin
        if (rst || ms_tick) ms_cnt <= 16'd0;
        else                ms_cnt <= ms_cnt + 16'd1;
    end

    reg [11:0] tm;                  // counts down in ms; 0 = expired
    reg [7:0]  poll_cnt;

    // ------------------------------------------------------------ hot-plug hints
    wire [1:0] hint_s;
    reg  [1:0] hint_q;
    sync2 #(.W(2)) u_hint (.clk(clk28), .d({hpd_i, int_i}), .q(hint_s));
    always @(posedge clk28) hint_q <= hint_s;
    wire hint_edge = (hint_s != hint_q);

    // ------------------------------------------------------------ I2C
    reg  [1:0] cur_op;
    reg  [6:0] cur_dev;
    reg  [7:0] cur_reg;
    reg  [7:0] cur_wd;
    reg  [3:0] q;
    wire       i2c_go = (q == Q_ISSUE) | (q == Q_BCLR);
    wire [1:0] i2c_op = (q == Q_BCLR) ? 2'd2 : cur_op;
    wire       i2c_busy, i2c_done, i2c_nack;
    wire [7:0] i2c_rdata;

    ctrl_i2c #(.DIV(I2C_DIV), .STRETCH_MAX(STRETCH_MAX)) u_i2c (
        .clk(clk28), .rst(rst),
        .scl_oe(scl_oe), .sda_oe(sda_oe), .scl_i(scl_i), .sda_i(sda_i),
        .go(i2c_go), .op(i2c_op), .dev(cur_dev), .reg_a(cur_reg), .wdata(cur_wd),
        .busy(i2c_busy), .done(i2c_done), .nack(i2c_nack), .rdata(i2c_rdata)
    );

    // ------------------------------------------------------------ frame lock
    wire        out_stb28;
    wire        rst_pix_x;
    reg         clk_ok;
    wire signed [17:0] u_now;

    rst_sync u_rs (.clk(clk_pix), .rst_in(pix_rst_req), .rst_out(rst_pix_x));
    pulse_xing u_px (.clk_s(clk_pix), .rst_s(rst_pix_x), .pulse_s(out_frame_stb_pix),
                     .clk_d(clk28), .rst_d(pix_rst_req), .pulse_d(out_stb28));

    ctrl_lock #(.GS(GS), .TRIM_MAX(TRIM_MAX), .SLEW(SLEW)) u_lock (
        .clk(clk28), .clr(~clk_ok | rst),
        .in_stb(in_frame_stb), .out_stb(out_stb28), .in_ok(in_locked),
        .lock_phase(cfg_lock_phase),
        .u(u_now), .free(st_free_run), .locked(st_frame_locked)
    );
    assign dbg_trim = {{2{u_now[17]}}, u_now};

    // ------------------------------------------------------------ program ROM
    reg  [6:0]  pc, ret_pc;
    reg signed [17:0] u_wr;                 // trim in the Si5351 / being written
    wire [18:0] b_nom;
    wire [18:0] b_use = b_nom + {u_wr[17], u_wr};
    wire [2:0]  rom_kind;
    wire        rom_dev;
    wire [7:0]  rom_r, rom_v;
    wire [6:0]  pc_trim, pc_hpd;

    ctrl_rom #(.XTAL_CL(XTAL_CL)) u_rom (
        .mode(cfg_q[5:3]), .wide(cfg_q[2]), .dvi(cfg_q[1]), .audio(cfg_q[0]),
        .b(b_use), .pc(pc),
        .kind(rom_kind), .dev(rom_dev), .r(rom_r), .v(rom_v), .b_nom(b_nom),
        .pc_trim(pc_trim), .pc_hpd(pc_hpd)
    );

    localparam [2:0] K_WR = 3'd0, K_POLL = 3'd1, K_CLKW = 3'd2, K_HPDW = 3'd3,
                     K_RUN = 3'd4, K_RET = 3'd5;
    localparam [6:0] A_ADV = 7'h39, A_SI = 7'h60;

    // ------------------------------------------------------------ sequencer
    reg [1:0]  pur;
    reg [2:0]  try_n;
    reg [7:0]  ptry;
    reg        clr_first;
    reg        due_f, kick_f;
    reg        ready_r, hpd_q, err_r, serr_r;

    assign st_hpd    = hpd_q;
    assign st_ready  = ready_r;
    assign st_i2c_err = err_r;
    assign st_seq_err = serr_r;

    wire due_now   = (poll_cnt >= POLL_MS) | due_f | kick_f;
    wire trim_pend = clk_ok & (u_now != u_wr);
    wire idle_st   = (q == Q_FETCH) | (q == Q_GAP) | (q == Q_CLKW) | (q == Q_SVC);
    wire restart_now = ((q == Q_INIT) & (tm == 12'd0)) |
                       ((q == Q_ERRW) & (tm == 12'd0)) |
                       (idle_st & cfg_chg);

    always @(posedge clk28) begin
        if (rst) begin
            q           <= Q_INIT;
            tm          <= T_INIT_MS + 1;
            pix_rst_req <= 1'b1;
            clk_ok      <= 1'b0;
            ready_r     <= 1'b0;
            hpd_q       <= 1'b0;
            err_r       <= 1'b0;
            serr_r      <= 1'b0;
            pc          <= 7'd0;
            ret_pc      <= 7'd0;
            u_wr        <= 18'sd0;
            cfg_q       <= 6'd0;
            cur_op      <= 2'd0;
            cur_dev     <= 7'd0;
            cur_reg     <= 8'd0;
            cur_wd      <= 8'd0;
            pur         <= P_WR;
            try_n       <= 3'd0;
            ptry        <= 8'd0;
            clr_first   <= 1'b0;
            due_f       <= 1'b0;
            kick_f      <= 1'b0;
            poll_cnt    <= 8'd0;
        end else begin
            if (ms_tick) begin
                if (tm != 12'd0)           tm       <= tm - 12'd1;
                if (poll_cnt < POLL_MS)    poll_cnt <= poll_cnt + 8'd1;
            end
            if (hint_edge) kick_f <= 1'b1;

            case (q)
            Q_FETCH: begin
                case (rom_kind)
                K_WR: begin
                    cur_op <= 2'd0;  cur_dev <= rom_dev ? A_SI : A_ADV;
                    cur_reg <= rom_r;  cur_wd <= rom_v;
                    pur <= P_WR;  try_n <= 3'd0;  q <= Q_ISSUE;
                end
                K_POLL: begin
                    cur_op <= 2'd1;  cur_dev <= rom_dev ? A_SI : A_ADV;
                    cur_reg <= rom_r;  cur_wd <= rom_v;
                    pur <= P_POLL;  try_n <= 3'd0;  ptry <= 8'd0;  q <= Q_ISSUE;
                end
                K_CLKW: begin
                    tm <= T_CLK_MS + 1;
                    q  <= Q_CLKW;
                end
                K_HPDW: begin
                    due_f <= 1'b1;
                    q     <= Q_SVC;
                end
                K_RUN: begin
                    ready_r <= 1'b1;
                    due_f   <= 1'b1;
                    q       <= Q_SVC;
                end
                default: begin                   // K_RET
                    pc <= ret_pc;
                    q  <= Q_SVC;
                end
                endcase
            end

            Q_ISSUE: q <= Q_WAITI;

            Q_WAITI: if (i2c_done) begin
                if (i2c_nack) begin
                    if (try_n < RETRIES) begin
                        try_n <= try_n + 3'd1;
                        q     <= Q_BCLR;
                    end else begin
                        err_r   <= 1'b1;
                        ready_r <= 1'b0;
                        tm      <= T_RETRY_MS + 1;
                        q       <= Q_ERRW;
                    end
                end else begin
                    case (pur)
                    P_WR: begin
                        pc <= pc + 7'd1;
                        q  <= Q_FETCH;
                    end
                    P_POLL: begin
                        if ((i2c_rdata & cur_wd) == 8'd0) begin
                            pc <= pc + 7'd1;
                            q  <= Q_FETCH;
                        end else if (ptry >= POLL_MAX) begin
                            serr_r  <= 1'b1;
                            ready_r <= 1'b0;
                            tm      <= T_RETRY_MS + 1;
                            q       <= Q_ERRW;
                        end else begin
                            ptry <= ptry + 8'd1;
                            tm   <= GAP_MS + 1;
                            q    <= Q_GAP;
                        end
                    end
                    P_HPD: begin
                        hpd_q <= i2c_rdata[6];
                        if (rom_kind == K_HPDW) begin
                            if (i2c_rdata[6]) begin
                                pc <= pc + 7'd1;
                                q  <= Q_FETCH;
                            end else begin
                                q <= Q_SVC;
                            end
                        end else if (i2c_rdata[6]) begin       // K_RUN: also check the power bit
                            cur_reg <= 8'h41;
                            pur     <= P_PWR;
                            try_n   <= 3'd0;
                            q       <= Q_ISSUE;
                        end else begin
                            ready_r <= 1'b0;
                            pc      <= pc_hpd;
                            q       <= Q_FETCH;
                        end
                    end
                    default: begin                              // P_PWR
                        if (i2c_rdata[6]) begin                 // chip fell back to power-down
                            ready_r <= 1'b0;
                            pc      <= pc_hpd;
                            q       <= Q_FETCH;
                        end else begin
                            q <= Q_SVC;
                        end
                    end
                    endcase
                end
            end

            Q_BCLR: q <= Q_BCLRW;
            Q_BCLRW: if (i2c_done) begin
                clr_first <= 1'b0;
                q <= clr_first ? Q_FETCH : Q_ISSUE;
            end

            Q_GAP: if (tm == 12'd0) q <= Q_ISSUE;

            Q_CLKW: if (tm == 12'd0) begin
                pix_rst_req <= 1'b0;
                clk_ok      <= 1'b1;
                pc          <= pc + 7'd1;
                q           <= Q_FETCH;
            end

            Q_SVC: begin
                if (trim_pend) begin
                    ret_pc <= pc;
                    u_wr   <= u_now;
                    pc     <= pc_trim;
                    q      <= Q_FETCH;
                end else if (due_now) begin
                    cur_op  <= 2'd1;  cur_dev <= A_ADV;  cur_reg <= 8'h42;  cur_wd <= 8'd0;
                    pur     <= P_HPD;  try_n <= 3'd0;
                    poll_cnt <= 8'd0;  due_f <= 1'b0;  kick_f <= 1'b0;
                    q       <= Q_ISSUE;
                end
            end

            default: ;                                          // Q_INIT, Q_ERRW wait for restart_now
            endcase

            // Restart the whole sequence (after reset wait, after an error, on a mode change).
            if (restart_now) begin
                pix_rst_req <= 1'b1;
                clk_ok      <= 1'b0;
                ready_r     <= 1'b0;
                u_wr        <= 18'sd0;
                cfg_q       <= cfg_now;
                pc          <= 7'd0;
                clr_first   <= 1'b1;
                try_n       <= 3'd0;
                due_f       <= 1'b0;
                kick_f      <= 1'b0;
                q           <= Q_BCLR;
            end
        end
    end
endmodule
