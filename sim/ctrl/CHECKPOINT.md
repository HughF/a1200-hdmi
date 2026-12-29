# ctrl block - status (the 2026-12-22 checkpoint is SUPERSEDED, 2026-12-24)

The old checkpoint described a paused job. That job is finished; this file now only says
where things stand and how to repeat the checks.

## What is here

| path | content |
|---|---|
| `rtl/ctrl/ctrl.v` | top: ms timer, hot-plug hints, sequencer, retry/error handling. The header is the specification: ports (including `cfg_dvi` and `cfg_audio_adc`), sequence, register table with document and page for every value, open points, frame-lock behaviour, size |
| `rtl/ctrl/ctrl_i2c.v` | I2C master (open drain, stretching, NACK, bus clear) |
| `rtl/ctrl/ctrl_lock.v` | frame-lock loop |
| `rtl/ctrl/ctrl_rom.v` | register program as a table |
| `sim/ctrl/` | models, five testbenches, `Makefile`, `mutants.py` (90 single-point mutants), `py/` loop model, `logs/` |
| `docs/refs/ctrl/` | the data sheets the register values were read from (PDF and text) |

## How to repeat the checks (always `nice -n 19`, one or two at a time)

    cd sim/ctrl
    make lint                 seconds
    make test                 lint + tb_i2c, tb_modes, tb_seq, tb_lock, tb_sys (about 16 min)
    make full                 real-size frame lock, one case (about 40 min)
    python3 mutants.py -j 1 <ids>     mutation test; --list, --check, and see the header of mutants.py

The logs of the last runs are in `sim/ctrl/logs/` (`make_test.log`, `make_full.log`,
`mutants_*.log`, the Gowin synthesis report).  `make_test.log` and `make_full.log` and the
synthesis report are from before `cfg_dvi` / `cfg_audio_adc` were added;
`make_test_audio_dvi.log` is the `make test` run after that change and
`mutants_F_audio_dvi.log` the mutants run for it.  The mutation run was done in several
pieces while tests were being strengthened, so each log belongs to the test revision
named in its file name; the first 67 mutants have a verdict from before that change: 64
caught, 3 not caught.  After it only a01-a23 (the new ones) and r05, r06, r09, r12, r13,
r15, r16 (their text had to follow the renumbered ROM) were run: all 30 caught.  The other
60 were not run again.  The three: `r11` (equivalent: ctrl.v overrides the ctrl_rom default), `l04` (the limit on
the phase-derived frequency target only shapes the pull-in; lock takes 83 to 184 frames
with or without it), `l14` (the nominal period is captured one frame earlier; the
difference is under one tick, and the value only sets the 0.4 % windows).

## cfg_dvi and cfg_audio_adc (added 2026-12-24)

Two inputs of `ctrl`, treated like `cfg_wide` (clk28 domain, stable); a change of either
restarts the sequence in every mode.  `cfg_dvi`: ADV7513 0xAF = 0x14 instead of 0x16.
`cfg_audio_adc`: Si5351A CLK1 = 12.288 MHz from PLLB (884.736 MHz = 25 MHz x (35 + 1217/3125),
multisynth 1 divide 72); reg 17 = 0x6F, reg 3 = 0xFC, lock poll mask 0xE8.  PLLB and
multisynth 1 are written in both cases; with `cfg_audio_adc` = 0 CLK1 stays powered down
and disabled.  Values and pages: header of `rtl/ctrl/ctrl.v`.  Tests: `tb_modes` M6 (power-up,
every mode, both flags), M7 (flag changes while running, every mode, both at once, a change in
the middle of programming), `tb_sys` S6 (frame lock with the audio clock on).  The Si5351A model
has PLLB, multisynth 1, `freq1_hz` and LOL_B (PLLB locks later than PLLA on purpose).
`tb_modes` M5 had a race (the ADV7513 model was made absent at a random moment of a transaction
and could leave SDA held low for ever); it now waits for an idle bus first.

## Not done

- Never run on hardware.  EDID is not read (the mode comes from `mode`, `cfg_wide` and `cfg_dvi`).
- Not repeated after the audio clock / DVI change: the Gowin synthesis (size) and `make full`.
- verilator and yosys are not installed here; lint is `iverilog -g2005 -Wall`.
- Register values that no document settles (listed in the `ctrl.v` header under
  "Choices and open points"): CLK0 drive strength against the real trace, AVI scan
  information S, crystal load XTAL_CL, INT pin polarity, DVI-only sinks, whether the
  ADV7513 input clock delay of 0xBA = 0x70 (no delay) is right for the real board,
  whether PLLB (884.736 MHz) beside PLLA (864 / 891 MHz) disturbs either clock.
