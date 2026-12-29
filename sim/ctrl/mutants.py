#!/usr/bin/env python3
"""Mutation test for rtl/ctrl.

Each mutant is one small, realistic bug applied to a scratch COPY of rtl/ctrl (the
real files are never touched).  For each one `make test` is run against the copy with
+failfast and STOP=1; the mutant is CAUGHT if make exits non-zero because a test
printed FAIL, ESCAPED if all five testbenches and lint pass, INVALID if the mutant
does not compile or lint cleanly (so the failure proves nothing), BAD-PATTERN if the
text to be replaced is not found exactly once.

To save time the testbench that is most likely to notice the bug runs first (the
order is only a shortcut: a mutant is called ESCAPED only after all five passed).

    python3 mutants.py              # all mutants, two at a time
    python3 mutants.py -j 1         # one at a time
    python3 mutants.py i01 l03      # selected mutants
    python3 mutants.py --list
    python3 mutants.py --check      # only verify that every pattern still matches once

At most two simulations run at the same time (the machine is shared); every one runs
at the lowest priority (the Makefile uses nice -n 19).  Set TMPDIR to choose where
the scratch copies go.
"""
import concurrent.futures
import os
import shutil
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
RTL = os.path.normpath(os.path.join(HERE, "..", "..", "rtl", "ctrl"))

ORDER = {
    "ctrl_i2c.v":  "tb_i2c tb_modes tb_seq tb_lock tb_sys",
    "ctrl_rom.v":  "tb_modes tb_i2c tb_seq tb_lock tb_sys",
    "ctrl.v":      "tb_modes tb_seq tb_i2c tb_sys tb_lock",
    "ctrl_lock.v": "tb_lock tb_sys tb_i2c tb_modes tb_seq",
}
SYS_FIRST = "tb_sys tb_modes tb_i2c tb_seq tb_lock"

# name, file, old text (must occur exactly once), new text, description [, testbench order]
# old / new may be lists of the same length for a mutant that changes several places.
MUTANTS = [
    # ------------------------------------------------------------ ctrl_i2c.v
    ("i01", "ctrl_i2c.v",
     "if (rbit) begin             // no ACK: stop the transaction",
     "if (!rbit) begin            // no ACK: stop the transaction",
     "acknowledge polarity inverted (an ACK is taken as a NACK)"),
    ("i02", "ctrl_i2c.v",
     "                             3'd4: sda_oe <= 1'b1;\n                             default: ;\n                             endcase\n                    Y_BIT:",
     "                             3'd3: sda_oe <= 1'b1;\n                             default: ;\n                             endcase\n                    Y_BIT:",
     "START: SDA falls one phase early (START setup time of 2.5 us instead of 5 us)"),
    ("i03", "ctrl_i2c.v",
     "wire stall   = (sym != Y_NONE) & ~scl_oe & ~scl_s;",
     "wire stall   = 1'b0;",
     "clock stretching ignored"),
    ("i04", "ctrl_i2c.v",
     "if (swd >= STRETCH_MAX) begin           // slave holds SCL low: give up",
     "if (1'b0) begin                         // slave holds SCL low: give up",
     "stretch watchdog removed (a stuck slave hangs the bus master)"),
    ("i05", "ctrl_i2c.v",
     "                                nack_r <= 1'b1;\n                                pc     <= pc_stop;",
     "                                nack_r <= 1'b1;\n                                pc     <= pc_inc;",
     "a NACK does not end the transaction (the next byte is sent anyway)"),
    ("i06", "ctrl_i2c.v",
     "sh <= {sh[6:0], rbit};",
     "sh <= {sh[6:0], 1'b1};",
     "read data bits not shifted in (always 1)"),
    ("i07", "ctrl_i2c.v",
     "K_RX:    begin sym_go <= 1'b1; sym_req <= Y_BIT;   sym_bit <= 1'b1; end",
     "K_RX:    begin sym_go <= 1'b1; sym_req <= Y_BIT;   sym_bit <= (nb == 4'd8) ? 1'b0 : 1'b1; end",
     "master ACKs the byte it read (slave sends a second byte)"),
    ("i08", "ctrl_i2c.v",
     "K_CLR: begin\n                        if (nb == 4'd8) begin",
     "K_CLR: begin\n                        if (nb == 4'd7) begin",
     "bus clear gives eight clock pulses instead of nine"),
    ("i09", "ctrl_i2c.v",
     "wire at_end  = (div == DIV - 1);",
     "wire at_end  = (div == DIV - 6);",
     "I2C clock about 8 % too fast (SCL low time 4.6 us)"),
    ("i13", "ctrl_i2c.v",
     "wire at_end  = (div == DIV - 1);",
     "wire at_end  = (div == DIV - 11);",
     "I2C clock about 15 % too fast (SCL low time 4.4 us, 112 kHz)"),
    ("i10", "ctrl_i2c.v",
     "3'd4: byte_at = {dev_r, 1'b1};",
     "3'd4: byte_at = {dev_r, 1'b0};",
     "read address sent with the write bit"),
    ("i11", "ctrl_i2c.v",
     "                3'd0: kind = K_START;\n                 3'd1, 3'd2, 3'd3: kind = K_TX;\n                 3'd4: kind = K_STOP;",
     "                3'd0: kind = K_START;\n                 3'd1, 3'd2, 3'd3: kind = K_TX;\n                 3'd4: kind = K_END;",
     "write transaction ends without a STOP condition"),
    ("i12", "ctrl_i2c.v",
     "3'd1: sda_oe <= ~sbit;",
     "3'd1: sda_oe <= sbit;",
     "data bits inverted on the bus"),

    # ------------------------------------------------------------ ctrl_rom.v (expected values come from the spec in ctrl_env.v)
    ("r01", "ctrl_rom.v",
     "8'h9D, 8'h61};",
     "8'h9D, 8'h60};",
     "ADV7513 register 0x9D fixed value wrong"),
    ("r02", "ctrl_rom.v",
     "a35 = 1'b0; b_nom = 19'd293601; ms_p1 = 8'h0E;    // 25 MHz * 34.56 = 864 MHz, /32",
     "a35 = 1'b0; b_nom = 19'd293602; ms_p1 = 8'h0E;    // 25 MHz * 34.56 = 864 MHz, /32",
     "PLL numerator of 480p off by one step (0.055 ppm)"),
    ("r03", "ctrl_rom.v",
     "3'd2: begin                      // 720p50, 74.25 MHz\n            vic = 6'd19;",
     "3'd2: begin                      // 720p50, 74.25 MHz\n            vic = 6'd20;",
     "wrong VIC for 720p50"),
    ("r04", "ctrl_rom.v",
     "(a169 ? 2'b10 : 2'b01)",
     "(a169 ? 2'b01 : 2'b10)",
     "picture aspect ratio field swapped"),
    ("r05", "ctrl_rom.v",
     "assign pc_trim = 7'd85;",
     "assign pc_trim = 7'd86;",
     "trim program skips the first PLL register", SYS_FIRST),
    ("r06", "ctrl_rom.v",
     "7'd87: ent = {K_WR,   D_SI,  8'h20, b[8:1]};",
     "7'd87: ent = {K_WR,   D_SI,  8'h20, b[9:2]};",
     "trim program writes the wrong bits of the numerator", SYS_FIRST),
    ("r07", "ctrl_rom.v",
     "8'hB1, 8'hAC};",
     "8'hB1, 8'h8C};",
     "PLLA soft reset bit not set"),
    ("r08", "ctrl_rom.v",
     "7'd2:  ent = {K_WR,   D_SI,  8'h03, 8'hFF};",
     "7'd2:  ent = {K_WR,   D_SI,  8'h03, 8'hFE};",
     "Si5351 CLK0 not disabled while the PLL is set up"),
    ("r09", "ctrl_rom.v",
     "7'd54: ent = {K_HPDW, D_ADV, 8'h42, 8'h40};",
     "7'd54: ent = {K_WR,   D_ADV, 8'h42, 8'h40};",
     "does not wait for hot plug before powering up the ADV7513"),
    ("r10", "ctrl_rom.v",
     "8'h17, 6'b000000, a169, 1'b0};",
     "8'h17, 6'b000000, 1'b0, a169};",
     "aspect-ratio bit in the wrong place of register 0x17"),
    ("r11", "ctrl_rom.v",
     "parameter [1:0] XTAL_CL = 2'b10      // Si5351 internal crystal load: 10 = 8 pF",
     "parameter [1:0] XTAL_CL = 2'b11      // Si5351 internal crystal load: 10 = 8 pF",
     "crystal load capacitance 10 pF instead of 8 pF"),
    ("r14", "ctrl.v",
     "parameter [1:0] XTAL_CL = 2'b10,    // Si5351 crystal load: 01 6 pF, 10 8 pF, 11 10 pF",
     "parameter [1:0] XTAL_CL = 2'b11,    // Si5351 crystal load: 01 6 pF, 10 8 pF, 11 10 pF",
     "crystal load capacitance 10 pF instead of 8 pF (default of the ctrl parameter)"),
    ("r12", "ctrl_rom.v",
     "7'd79: ent = {K_WR,   D_ADV, 8'h0C, 8'hBC};",
     "7'd79: ent = {K_WR,   D_ADV, 8'h0C, 8'h3C};",
     "I2S input enable bit missing"),
    ("r13", "ctrl_rom.v",
     "7'd74: ent = {K_WR,   D_ADV, 8'h01, 8'h00};",
     "7'd74: ent = {K_WR,   D_ADV, 8'h01, 8'h10};",
     "audio N value wrong (N[19:16])"),
    ("r15", "ctrl_rom.v",
     "7'd82: ent = {K_WR,   D_ADV, 8'hBA, 8'h70};",
     "7'd82: ent = {K_WR,   D_ADV, 8'hBA, 8'h10};",
     "input clock delay left at the reset value (-1.2 ns)"),
    ("r16", "ctrl_rom.v",
     "7'd82: ent = {K_WR,   D_ADV, 8'hBA, 8'h70};",
     "7'd82: ent = {K_WR,   D_ADV, 8'hBA, 8'h60};",
     "input clock delay register written with bit 4 (HDCP EEPROM select) cleared"),

    # ------------------------------------------------------------ ctrl.v
    ("c01", "ctrl.v",
     "wire [2:0] m_e  = (mode >= 3'd6) ? 3'd0 : mode;",
     "wire [2:0] m_e  = (mode >= 3'd7) ? 3'd0 : mode;",
     "mode 6 not treated as mode 0 (changing between them reprograms)"),
    ("c02", "ctrl.v",
     "wire       w_e  = cfg_wide & (m_e < 3'd2);",
     "wire       w_e  = cfg_wide;",
     "aspect change in a 720p / 1080p mode restarts the sequence"),
    ("c03", "ctrl.v",
     "if (try_n < RETRIES) begin",
     "if (try_n <= RETRIES) begin",
     "one retry too many"),
    ("c04", "ctrl.v",
     "err_r   <= 1'b1;\n                        ready_r <= 1'b0;\n                        tm      <= T_RETRY_MS + 1;",
     "err_r   <= 1'b1;\n                        ready_r <= 1'b0;\n                        tm      <= (T_RETRY_MS + 1) / 2;",
     "the whole sequence is retried after 0.5 s instead of 1 s"),
    ("c05", "ctrl.v",
     "                        hpd_q <= i2c_rdata[6];\n                        if (rom_kind == K_HPDW) begin\n                            if (i2c_rdata[6]) begin",
     "                        hpd_q <= i2c_rdata[6];\n                        if (rom_kind == K_HPDW) begin\n                            if (i2c_rdata[7]) begin",
     "hot plug read from the wrong bit of register 0x42"),
    ("c06", "ctrl.v",
     "if (i2c_rdata[6]) begin                 // chip fell back to power-down",
     "if (1'b0) begin                         // chip fell back to power-down",
     "a hot-plug glitch that reset the ADV7513 between two polls goes unnoticed"),
    ("c07", "ctrl.v",
     "if (hint_edge) kick_f <= 1'b1;",
     "if (1'b0) kick_f <= 1'b1;",
     "hot-plug / interrupt pins ignored (only the 20 ms poll remains)"),
    ("c08", "ctrl.v",
     "wire [18:0] b_use = b_nom + {u_wr[17], u_wr};",
     "wire [18:0] b_use = b_nom + {1'b0, u_wr};",
     "negative trim not sign-extended", SYS_FIRST),
    ("c09", "ctrl.v",
     "tm <= T_CLK_MS + 1;",
     "tm <= 12'd1;",
     "pixel clock released without waiting for the PLL to settle"),
    ("c11", "ctrl.v",
     "                pix_rst_req <= 1'b1;\n                clk_ok      <= 1'b0;\n                ready_r     <= 1'b0;\n                u_wr        <= 18'sd0;",
     "                pix_rst_req <= pix_rst_req;\n                clk_ok      <= 1'b0;\n                ready_r     <= 1'b0;\n                u_wr        <= 18'sd0;",
     "mode change does not assert pix_rst_req"),
    ("c12", "ctrl.v",
     "q <= clr_first ? Q_FETCH : Q_ISSUE;",
     "q <= Q_FETCH;",
     "after a failed transaction and bus clear the register is not written again"),
    ("c13", "ctrl.v",
     "if ((i2c_rdata & cur_wd) == 8'd0) begin",
     "if ((i2c_rdata & cur_wd) != 8'd0) begin",
     "status poll waits for the wrong level"),
    ("c14", "ctrl.v",
     "                clk_ok      <= 1'b0;\n                ready_r     <= 1'b0;\n                u_wr        <= 18'sd0;",
     "                ready_r     <= 1'b0;\n                u_wr        <= 18'sd0;",
     "frame-lock state not cleared on restart", SYS_FIRST),
    ("c15", "ctrl.v",
     "                        end else begin\n                            ready_r <= 1'b0;\n                            pc      <= pc_hpd;\n                            q       <= Q_FETCH;\n                        end\n                    end\n                    default:",
     "                        end else begin\n                            ready_r <= 1'b0;\n                            pc      <= 7'd0;\n                            q       <= Q_FETCH;\n                        end\n                    end\n                    default:",
     "hot-plug loss restarts the whole sequence including the Si5351A"),
    ("c16", "ctrl.v",
     "poll_cnt <= 8'd0;  due_f <= 1'b0;  kick_f <= 1'b0;",
     "poll_cnt <= 8'd0;  due_f <= 1'b0;",
     "a hot-plug hint stays pending after the poll (permanent polling)"),
    ("c17", "ctrl.v",
     ".lock_phase(cfg_lock_phase),",
     ".lock_phase(21'd0),",
     "lock phase input not connected", SYS_FIRST),
    ("c18", "ctrl.v",
     ".u(u_now), .free(st_free_run), .locked(st_frame_locked)",
     ".u(u_now), .free(st_frame_locked), .locked(st_free_run)",
     "status flags swapped", SYS_FIRST),
    ("c19", "ctrl.v",
     "wire trim_pend = clk_ok & (u_now != u_wr);",
     "wire trim_pend = clk_ok & (u_now > u_wr);",
     "trim written only when it increases", SYS_FIRST),
    ("c20", "ctrl.v",
     "ptry >= POLL_MAX",
     "ptry >= 8'd250",
     "a status bit that never clears is polled 250 times instead of 100"),
    ("c21", "ctrl.v",
     "wire due_now   = (poll_cnt >= POLL_MS) | due_f | kick_f;",
     "wire due_now   = (poll_cnt >= POLL_MS + 8'd20) | due_f | kick_f;",
     "hot-plug poll interval 40 ms instead of 20 ms"),
    ("c22", "ctrl.v",
     "assign dbg_trim = {{2{u_now[17]}}, u_now};",
     "assign dbg_trim = {2'b00, u_now};",
     "dbg_trim loses its sign", SYS_FIRST),
    ("c23", "ctrl.v",
     "pc          <= 7'd0;\n                clr_first   <= 1'b1;",
     "pc          <= pc;\n                clr_first   <= 1'b1;",
     "restart does not return to the start of the program"),

    # ------------------------------------------------------------ cfg_dvi and cfg_audio_adc (DVI, the 12.288 MHz audio clock)
    ("a01", "ctrl_rom.v",
     "dvi ? 8'h14 : 8'h16",
     "8'h16",
     "cfg_dvi has no effect: register 0xAF is always 0x16 (HDMI)"),
    ("a02", "ctrl_rom.v",
     "dvi ? 8'h14 : 8'h16",
     "dvi ? 8'h10 : 8'h16",
     "DVI value of register 0xAF wrong (0x10: reset bits 4 and 2 lost)"),
    ("a03", "ctrl_rom.v",
     "dvi ? 8'h14 : 8'h16",
     "dvi ? 8'h16 : 8'h14",
     "cfg_dvi inverted (DVI when HDMI is wanted)"),
    ("a04", "ctrl_rom.v",
     "8'h23, 8'h35}",
     "8'h23, 8'h34}",
     "PLLB P3[7:0] wrong (3124 instead of 3125)"),
    ("a05", "ctrl_rom.v",
     "8'h25, 8'h0F}",
     "8'h25, 8'h0E}",
     "PLLB P1[15:8] wrong"),
    ("a06", "ctrl_rom.v",
     "8'h26, 8'hB1}",
     "8'h26, 8'hB0}",
     "PLLB P1[7:0] wrong (one step: about 220 ppm of 12.288 MHz)"),
    ("a07", "ctrl_rom.v",
     "8'h29, 8'h5B}",
     "8'h29, 8'h5A}",
     "PLLB P2[7:0] wrong (one step: 0.07 ppm of 12.288 MHz, too small for the 1 ppm check; the register table sees it)"),
    ("a08", "ctrl_rom.v",
     "8'h28, 8'h0A}",
     "8'h28, 8'h0B}",
     "PLLB P2[15:8] wrong"),
    ("a09", "ctrl_rom.v",
     "8'h35, 8'h22}",
     "8'h35, 8'h20}",
     "multisynth 1 P1[15:8] wrong (divide 64 instead of 72)"),
    ("a10", "ctrl_rom.v",
     "audio ? 8'h6F : 8'h80",
     "audio ? 8'h4F : 8'h80",
     "CLK1 takes its multisynth from PLLA instead of PLLB (register 17 = 0x4F)"),
    ("a11", "ctrl_rom.v",
     "audio ? 8'h6F : 8'h80",
     "audio ? 8'h2F : 8'h80",
     "multisynth 1 integer-mode bit missing in register 17 (0x2F)"),
    ("a12", "ctrl_rom.v",
     "audio ? 8'h6F : 8'h80",
     "audio ? 8'hEF : 8'h80",
     "CLK1 left powered down when it is wanted (register 17 = 0xEF)"),
    ("a13", "ctrl_rom.v",
     "audio ? 8'h6F : 8'h80",
     "8'h6F",
     "CLK1 powered up even when cfg_audio_adc = 0"),
    ("a14", "ctrl_rom.v",
     "audio ? 8'hFC : 8'hFE",
     "8'hFE",
     "CLK1 never enabled (register 3 always 0xFE)"),
    ("a15", "ctrl_rom.v",
     "audio ? 8'hFC : 8'hFE",
     "8'hFC",
     "CLK1 enabled even when cfg_audio_adc = 0 (register 3 always 0xFC)"),
    ("a16", "ctrl_rom.v",
     "audio ? 8'hE8 : 8'hA8",
     "8'hA8",
     "the lock poll does not wait for LOL_B (CLK1 enabled before PLLB has locked)"),
    ("a17", "ctrl_rom.v",
     "8'hB1, 8'hAC};",
     "8'hB1, 8'h2C};",
     "PLLB soft reset bit missing in register 177 (0x2C): PLLB never locks"),
    ("a18", "ctrl.v",
     "wire       cfg_chg = (cfg_now != cfg_q);",
     "wire       cfg_chg = (cfg_now[5:2] != cfg_q[5:2]);",
     "a change of cfg_dvi or cfg_audio_adc does not restart the sequence"),
    ("a19", "ctrl.v",
     "wire       cfg_chg = (cfg_now != cfg_q);",
     "wire       cfg_chg = (cfg_now[5:1] != cfg_q[5:1]);",
     "a change of cfg_audio_adc alone does not restart the sequence"),
    ("a20", "ctrl.v",
     "wire       cfg_chg = (cfg_now != cfg_q);",
     "wire       cfg_chg = (cfg_now[5:2] != cfg_q[5:2]) | (cfg_now[0] != cfg_q[0]);",
     "a change of cfg_dvi alone does not restart the sequence"),
    ("a21", "ctrl.v",
     "wire       cfg_chg = (cfg_now != cfg_q);",
     "wire       cfg_chg = (cfg_now[5:2] != cfg_q[5:2]) | ((cfg_now[1:0] != cfg_q[1:0]) & (m_e < 3'd2));",
     "a flag change restarts the sequence in the 27 MHz modes only"),
    ("a22", "ctrl.v",
     ".dvi(cfg_q[1]), .audio(cfg_q[0]),",
     ".dvi(cfg_q[0]), .audio(cfg_q[1]),",
     "cfg_dvi and cfg_audio_adc swapped on the way to the ROM"),
    ("a23", "ctrl_rom.v",
     "assign pc_hpd  = 7'd53;",
     "assign pc_hpd  = 7'd54;",
     "after a hot-plug loss the program re-enters one entry late (no ADV7513 power-down write)"),

    # ------------------------------------------------------------ ctrl_lock.v
    ("l01", "ctrl_lock.v",
     "tin_sum <= $signed({2'b00, l_tl}) + $signed({2'b00, l_tp});",
     "tin_sum <= $signed({2'b00, l_tl}) + $signed({2'b00, l_tl});",
     "only the last input period is used (interlaced fields no longer cancel)"),
    ("l02", "ctrl_lock.v",
     "e2     <= e + e_prev;",
     "e2     <= e + e;",
     "no two-event averaging of the phase error"),
    ("l03", "ctrl_lock.v",
     "tgt0 <= -(e2 >>> 3);",
     "tgt0 <= (e2 >>> 3);",
     "phase feedback has the wrong sign"),
    ("l04", "ctrl_lock.v",
     "tgt  <= sat(tgt0, lim);",
     "tgt  <= tgt0;",
     "phase-derived frequency target not limited"),
    ("l05", "ctrl_lock.v",
     "u_fx <= sat(u_fx + (dc <<< KF), tm_s);",
     "u_fx <= sat(u_fx + (dc <<< KF), tm_s <<< 1);",
     "trim clamp doubled (+-1 %)"),
    ("l06", "ctrl_lock.v",
     "if (lockcnt >= 8'd15) locked <= 1'b1;",
     "if (lockcnt >= 8'd1) locked <= 1'b1;",
     "locked flag after 2 good frames instead of 16"),
    ("l07", "ctrl_lock.v",
     "end else if (a_e2 > (lim <<< 1)) begin",
     "end else if (1'b0) begin",
     "locked flag never drops after a disturbance"),
    ("l08", "ctrl_lock.v",
     "if (q_nx >= 4'd8 && u_ramp == 24'sd0) begin",
     "if (q_nx >= 4'd1 && u_ramp == 24'sd0) begin",
     "tracking entered after one qualifying frame instead of 8"),
    ("l09", "ctrl_lock.v",
     "if (!l_inok || (a_fdn > thr_hi)) begin",
     "if (!l_inok) begin",
     "tracking not left when the input rate moves away from nominal"),
    ("l10", "ctrl_lock.v",
     "(u_fx < -sl_s) ? (u_fx + sl_s) : 24'sd0;",
     "(u_fx < -sl_s) ? (u_fx - sl_s) : 24'sd0;",
     "free-run ramp moves a negative trim the wrong way"),
    ("l11", "ctrl_lock.v",
     "tin_avg <= tin_sum >>> 1;",
     "tin_avg <= tin_sum >>> 2;",
     "phase wrap period wrong (half the frame period)"),
    ("l12", "ctrl_lock.v",
     "lim      <= $signed({2'b00, tn_eff[21:7]});\n                thr_hi   <= $signed({2'b00, tn_eff[21:7]}) + $signed({3'b000, tn_eff[21:8]});",
     "lim      <= $signed({2'b00, tn_eff[21:6]});\n                thr_hi   <= $signed({2'b00, tn_eff[21:6]}) + $signed({3'b000, tn_eff[21:7]});",
     "frequency windows doubled (0.78 % / 1.2 % instead of 0.39 % / 0.59 % of the frame rate)"),
    ("l13", "ctrl_lock.v",
     "l_inok <= in_ok && (in_cnt == 2'd3) && !in_sat;",
     "l_inok <= (in_cnt == 2'd3) && !in_sat;",
     "in_locked input ignored"),
    ("l14", "ctrl_lock.v",
     "capt    <= free && (u_fx == 24'sd0) && u0prev;",
     "capt    <= free && (u_fx == 24'sd0);",
     "nominal period captured one frame early"),
    ("l15", "ctrl_lock.v",
     "wire out_sat = (c_out == CSAT);",
     "wire out_sat = 1'b0;",
     "output strobe watchdog removed"),
    ("l16", "ctrl_lock.v",
     "dc   <= sat(dd, dmax_s);",
     "dc   <= dd;",
     "per-frame slew limit removed"),
]

def fields(m):
    name, fname, old, new, desc = m[:5]
    order = m[5] if len(m) > 5 else ORDER[fname]
    return name, fname, old, new, desc, order


def run_one(m, tmproot):
    name, fname, old, new, desc, order = fields(m)
    work = tempfile.mkdtemp(prefix="mut_" + name + "_", dir=tmproot)
    rtl = os.path.join(work, "rtl", "ctrl")
    os.makedirs(rtl)
    for f in os.listdir(RTL):
        if f.endswith(".v"):
            shutil.copy(os.path.join(RTL, f), rtl)
    path = os.path.join(rtl, fname)
    text = open(path).read()
    olds = old if isinstance(old, list) else [old]
    news = new if isinstance(new, list) else [new]
    for o, n in zip(olds, news):
        if text.count(o) != 1:
            return name, desc, "BAD-PATTERN", "pattern occurs %d times: %s" % (text.count(o), o[:60]), 0.0
        text = text.replace(o, n)
    open(path, "w").write(text)
    t0 = time.time()
    p = subprocess.run(
        ["make", "-C", HERE, "test", "RTLDIR=" + rtl, "BUILD=" + os.path.join(work, "build"),
         "VVPARGS=+failfast", "STOP=1", "TBS=" + order],
        stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    dt = time.time() - t0
    out = p.stdout
    open(os.path.join(work, "make.log"), "w").write(out)
    if p.returncode == 0:
        return name, desc, "ESCAPED", "", dt
    if "FAIL lint" in out or "does not compile" in out:
        first = [l for l in out.splitlines() if "error" in l or "warning" in l]
        return name, desc, "INVALID", first[0] if first else "does not compile", dt
    fails = [l for l in out.splitlines() if l.startswith("FAIL")]
    who = [l for l in out.splitlines() if l.startswith("FAILED")]
    info = (fails[0] if fails else "(simulator error)")[:110]
    if who:
        info = who[0].split(":")[0].replace("FAILED", "").strip() + ": " + info
    return name, desc, "CAUGHT", info, dt


def main(argv):
    if "--list" in argv:
        for m in MUTANTS:
            n, f, _, _, d, o = fields(m)
            print("%s  %-12s %s" % (n, f, d))
        print("%d mutants" % len(MUTANTS))
        return 0
    if "--check" in argv:                  # every pattern must occur exactly once
        bad = 0
        for m in MUTANTS:
            name, fname, old, new, desc, order = fields(m)
            text = open(os.path.join(RTL, fname)).read()
            for o in (old if isinstance(old, list) else [old]):
                if text.count(o) != 1:
                    print("%s: pattern occurs %d times: %s" % (name, text.count(o), o[:70]))
                    bad = 1
        print("patterns OK" if not bad else "patterns BROKEN")
        return bad
    jobs = 2
    names = []
    i = 0
    while i < len(argv):
        a = argv[i]
        if a == "-j":
            jobs = int(argv[i + 1]); i += 1
        elif not a.startswith("-"):
            names.append(a)
        i += 1
    jobs = max(1, min(2, jobs))            # the machine is shared: never more than two at once
    tmproot = os.environ.get("TMPDIR") or tempfile.gettempdir()
    todo = [m for m in MUTANTS if not names or m[0] in names]
    results = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=jobs) as ex:
        futs = [ex.submit(run_one, m, tmproot) for m in todo]
        for f in futs:
            name, desc, status, info, dt = f.result()
            results.append((name, desc, status))
            print("%s %-11s %5.0fs  %s" % (name, status, dt, desc), flush=True)
            if info:
                print("      %s" % info, flush=True)
    print()
    for status in ("CAUGHT", "ESCAPED", "INVALID", "BAD-PATTERN"):
        n = sum(1 for r in results if r[2] == status)
        if n:
            print("%-12s %d" % (status, n))
    print("total        %d" % len(results))
    return 1 if any(r[2] in ("ESCAPED", "INVALID", "BAD-PATTERN") for r in results) else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
