`timescale 1ns/1fs
// tb_sys - frame lock through the whole control block: ctrl_lock steers the PLL of
// the Si5351A model with real I2C writes (registers 30..33, no PLL reset), the model
// turns the registers into a pixel clock, a stand-in for video_out makes the output
// frame strobe from that clock, pulse_xing brings it into the 28 MHz domain.
//
// Frame sizes are divided by S = 32 (loop gain by GS = 5) and the I2C clock is
// about 7x faster (DIV 4) so that a trim update takes 0.2 frame, against 0.06
// frame in the real system.  `make full` runs S = 1 with the real I2C speed.
//
//   S1  PAL (interlaced) -> 50 Hz mode, three start phases
//   S2  NTSC -> 60 Hz mode (480p), two start phases
//   S3  PAL -> 60 Hz mode: free running, clamp respected, no trim written
//   S4  in_locked low: free running, clock back to nominal; regained: relock
//   S5  mode change while locked: restart, relock in the new mode
//   S6  frame lock with cfg_audio_adc = 1: PLLA is trimmed as before while CLK1 (PLLB)
//       stays at 12.288 MHz, no PLLB / multisynth 1 register is written after start-up
//   Each lock run reports frames to lock, final frame-rate error in ppm, phase
//   jitter and trim.
module tb_sys #(
    parameter integer S   = 32,
    parameter integer GS  = 5,
    parameter integer NF  = 330,
    parameter integer DIV = 4,
    parameter integer MSD = 100,
    parameter integer FULL = 0           // 1: real size, only S1 with one phase
);
    `include "tb_ctrl.vh"

    reg        rst = 1'b1;
    reg  [2:0] mode = 3'd0;
    reg        wide = 1'b0;
    reg        adc  = 1'b0;           // cfg_audio_adc
    reg        hpd  = 1'b1;
    reg        en_in = 1'b0, in_hold = 1'b0, in_locked = 1'b1;
    reg  [9:0] la = 10'd313, lb = 10'd312;
    reg [20:0] lock_phase = 21'd0;
    wire       clk28, clk_pix, pix_rst_req, st_hpd, st_ready, st_frame_locked, st_free_run, st_i2c_err, st_seq_err;
    wire signed [19:0] dbg_trim;

    ctrl_env #(.MS_DIV(MSD), .I2C_DIV(DIV), .STRETCH_MAX(20 * MSD), .VID_EN(1), .S(S), .GS(GS),
               .SCALE(DIV / 71.0 * 0.95), .SYSINIT_NS(300000.0), .LOCK_NS(20000.0)) env (
        .rst(rst), .mode(mode), .cfg_wide(wide), .cfg_dvi(1'b0), .cfg_audio_adc(adc), .lock_phase(lock_phase), .hpd(hpd),
        .en_in(en_in), .in_hold(in_hold), .in_locked(in_locked), .lines_a(la), .lines_b(lb), .line_ticks(12'd1816),
        .clk28(clk28), .clk_pix(clk_pix), .pix_rst_req(pix_rst_req), .st_hpd(st_hpd), .st_ready(st_ready),
        .st_frame_locked(st_frame_locked), .st_free_run(st_free_run), .st_i2c_err(st_i2c_err),
        .st_seq_err(st_seq_err), .dbg_trim(dbg_trim)
    );

    // frame-rate error limit: with frames cut to 1/S, one tick of phase drift over the
    // 100-frame measurement window is 0.57 ppm (S = 32); at real size it is 0.018 ppm
    localparam real FLIM = (S > 1) ? 3.0 : 1.0;

    integer first_lock, max_trim, bad_trim, n_start;
    always @(posedge st_frame_locked) if (first_lock < 0) first_lock = env.n_out;
    always @(dbg_trim) begin
        if (dbg_trim > max_trim) max_trim = dbg_trim;
        if (-dbg_trim > max_trim) max_trim = -dbg_trim;
    end
    reg free_low;
    always @(negedge st_free_run) free_low = 1'b1;

    task run_frames;
        input integer nfr;
        integer target;
        begin
            target = env.n_out + nfr;
            while (env.n_out < target) @(posedge env.out_frame_stb_pix);
        end
    endtask

    // fresh start: 28 MHz clock, line counts, mode; the first in strobe comes ph0 frames after reset
    task start_run;
        input real    f28;
        input [2:0]   m;
        input [9:0]   a_lines;
        input [9:0]   b_lines;
        input real    ph0;
        integer tg;
        begin
            while (!(env.scl === 1'b1 && env.sda === 1'b1)) @(posedge clk28);
            en_in = 1'b0; in_hold = 1'b0; in_locked = 1'b1;
            if (env.dut.u_i2c.busy) env.mon.resync;
            rst = 1'b1;
            repeat (8) @(posedge clk28);
            env.set_clk28(f28);
            repeat (8) @(posedge clk28);
            mode = m; la = a_lines; lb = b_lines;
            tg = (a_lines * 1816 / S) * 3 / 10;
            lock_phase = tg;
            env.clear_logs;
            env.mark_t0;
            env.n_out = 0;
            first_lock = -1; max_trim = 0; free_low = 1'b0;
            rst = 1'b0;
            #(ph0 * (a_lines * 1816 / S) * env.T28);
            en_in = 1'b1;
        end
    endtask

    task report;
        input [255:0] name;
        input integer target;
        begin
            env.stats(NF - 100, NF);
            $display("%0s: lock after %0d frames, final trim %0d (%0.2f ppm), frame-rate error %0.2f ppm, phase mean %0.1f (target %0d, pulse_xing adds ~4), jitter %0.2f (2-frame avg %0.2f) ticks, max |trim| %0d, %0d trim writes",
                     name, first_lock, dbg_trim, dbg_trim * 0.0553, env.st_ferr, env.st_pmean, target, env.st_pstd, env.st_pstd2, max_trim, env.si.n_trim_writes);
        end
    endtask

    task common_checks;
        begin
            check(env.mon.errors == 0, "I2C bus: no protocol or timing violation");
            check(env.si.viol == 0, "Si5351 model: no violation (trim writes only touch registers 30..33)");
            check(env.adv.viol == 0, "ADV7513 model: no violation");
            check(env.inv_fail == 0, "pixel clock valid whenever pix_rst_req is low");
            check(!st_i2c_err && !st_seq_err, "no error flags");
        end
    endtask

    task lock_case;
        input [255:0] name;
        input real    f28;
        input [2:0]   m;
        input [9:0]   a_lines;
        input [9:0]   b_lines;
        input real    ph0;
        integer tg;
        begin
            start_run(f28, m, a_lines, b_lines, ph0);
            tg = lock_phase;
            while (env.n_out < NF) @(posedge env.out_frame_stb_pix);
            report(name, tg);
            check(st_ready, "ready");
            check(first_lock >= 0 && first_lock <= 300, "locked within 300 frames");
            check(!st_free_run && st_frame_locked, "tracking and locked at the end");
            check(env.st_ferr < FLIM && env.st_ferr > -FLIM, "output frame rate within the limit of the input (1 ppm at real size, 3 ppm scaled)");
            check(env.st_pstd2 < 3.0, "phase jitter (2-frame average) under 3 ticks");
            check((env.st_pmean - tg) > -14.0 && (env.st_pmean - tg) < 6.0, "mean phase at the target (less the pulse_xing latency)");
            check(max_trim <= 90112, "trim inside the clamp");
            check(env.si.n_pll_resets == 1, "no PLL reset after the first one");
            check(env.si.n_trim_writes <= 4 * (env.n_out + 2) && env.si.n_trim_writes > 40, "trim writes: four registers per update, one update per frame at most");
            common_checks;
        end
    endtask

    integer k;
    real    f_a, fe, fa;

    // spread of CLK1 over a run (the model computes it from the registers it holds)
    real f1_min, f1_max;
    initial begin f1_min = 0.0; f1_max = 0.0; end
    always @(env.si.freq1_hz) if (env.si.freq1_hz > 0.0) begin
        if (f1_min == 0.0 || env.si.freq1_hz < f1_min) f1_min = env.si.freq1_hz;
        if (env.si.freq1_hz > f1_max) f1_max = env.si.freq1_hz;
    end

    initial begin
        #((FULL != 0) ? 60000000000.0 : 8000000000.0);   // scaled run ends at 1.6 s, real size at 6.7 s
        $display("FAIL tb_sys: watchdog");
        $finish;
    end

    initial begin
        repeat (20) @(posedge clk28);
        // ---- S1: PAL interlaced (313/312 lines) -> 576p50
        if (!FULL) begin
            lock_case("S1 PAL interlaced -> 576p50, ph0 0.05", 28375160.0, 3'd0, 10'd313, 10'd312, 0.05);
            lock_case("S1 PAL interlaced -> 576p50, ph0 0.45", 28375160.0, 3'd0, 10'd313, 10'd312, 0.45);
            lock_case("S1 PAL non-interlaced 313 -> 576p50, ph0 0.85", 28375160.0, 3'd0, 10'd313, 10'd313, 0.85);
            // ---- S2: NTSC -> 480p60
            lock_case("S2 NTSC 263 -> 480p60, ph0 0.25", 28636360.0, 3'd1, 10'd263, 10'd263, 0.25);
            lock_case("S2 NTSC interlaced -> 720p60, ph0 0.65", 28636360.0, 3'd3, 10'd263, 10'd262, 0.65);
        end else begin
            lock_case("FULL PAL interlaced -> 576p50, ph0 0.45", 28375160.0, 3'd0, 10'd313, 10'd312, 0.45);
        end

        if (!FULL) begin
            // ---- S6: the audio clock on CLK1 (PLLB) while PLLA is trimmed
            adc = 1'b1;
            f1_min = 0.0; f1_max = 0.0;
            lock_case("S6 PAL interlaced -> 576p50 with the audio clock, ph0 0.05", 28375160.0, 3'd0, 10'd313, 10'd312, 0.05);
            fa = (env.si.freq1_hz - 12.288e6) / 12.288e6 * 1.0e6;
            fe = (env.si.freq_hz - 27.0e6) / 27.0e6 * 1.0e6;
            $display("S6: CLK1 %0.6f MHz (%0.5f ppm), spread over the run %0.5f ppm, CLK0 %0.2f ppm from nominal, trim %0d, %0d PLLB reset(s)",
                     env.si.freq1_hz / 1.0e6, fa, (f1_max - f1_min) / 12.288e6 * 1.0e6, fe, dbg_trim, env.si.n_pllb_resets);
            check(env.si.freq1_hz > 0.0 && fa < 1.0 && fa > -1.0, "S6: CLK1 within 1 ppm of 12.288 MHz at the end of the lock");
            check(f1_min > 0.0 && (f1_max - f1_min) / 12.288e6 * 1.0e6 < 0.001, "S6: CLK1 did not move at all while PLLA was trimmed");
            check(max_trim > 10000 && (fe > 10.0 || fe < -10.0), "S6: the trim did move CLK0 (far from nominal at the end)");
            check(env.si.n_pllb_resets == 1, "S6: one PLLB reset, at start-up");
            adc = 1'b0;

            // ---- S3: PAL against a 60 Hz mode: free running
            start_run(28375160.0, 3'd1, 10'd313, 10'd312, 0.4);
            run_frames(150);
            $display("S3 PAL -> 480p60: free=%0d locked=%0d trim=%0d max|trim|=%0d trim writes=%0d clock %0.3f ppm from nominal",
                     st_free_run, st_frame_locked, dbg_trim, max_trim, env.si.n_trim_writes, (env.si.freq_hz - 27.0e6) / 27.0e6 * 1.0e6);
            check(st_free_run && !st_frame_locked && !free_low, "S3: free running, never tracking");
            check(max_trim == 0 && env.si.n_trim_writes == 4, "S3: trim stays 0, only the four numerator writes of the power-up sequence");
            fe = (env.si.freq_hz - 27.0e6) / 27.0e6 * 1.0e6;
            check(fe < 0.05 && fe > -0.05, "S3: pixel clock at the nominal frequency (within 0.05 ppm)");
            check(st_ready, "S3: ready");
            common_checks;

            // ---- S4: in_locked lost and regained, after a lock
            start_run(28375160.0, 3'd0, 10'd313, 10'd313, 0.3);
            run_frames(NF - 40);
            check(!st_free_run && st_frame_locked, "S4: locked before the input goes");
            $display("S4: locked, trim %0d, clock %0.3f ppm from nominal", dbg_trim, (env.si.freq_hz - 27.0e6) / 27.0e6 * 1.0e6);
            check(dbg_trim < -20000, "S4: a large trim was needed (PAL 313 lines)");
            in_locked = 1'b0;
            run_frames(3);
            check(st_free_run && !st_frame_locked, "S4: in_locked low: free running within 3 frames");
            run_frames(40);
            fe = (env.si.freq_hz - 27.0e6) / 27.0e6 * 1.0e6;
            $display("S4: free running, trim %0d, clock %0.4f ppm from nominal", dbg_trim, fe);
            check(dbg_trim == 0, "S4: trim back to 0");
            check(fe < 0.05 && fe > -0.05, "S4: Si5351 back at the nominal pixel clock");
            in_locked = 1'b1;
            first_lock = -1;
            n_start = env.n_out;
            run_frames(300);
            check(!st_free_run && st_frame_locked, "S4: relocked after in_locked returned");
            $display("S4: relocked %0d frames after in_locked returned", first_lock - n_start);
            common_checks;

            // ---- S5: mode change while locked
            n_start = env.n_out;
            mode = 3'd2;
            @(posedge pix_rst_req);
            repeat (3) @(posedge clk28);
            check(dbg_trim == 0 && st_free_run, "S5: trim cleared with the restart");
            wait (st_ready);
            first_lock = -1;
            n_start = env.n_out;
            run_frames(300);
            env.stats(env.n_out - 100, env.n_out);
            $display("S5: new mode 720p50: relocked %0d frames after the restart, error %0.2f ppm, phase jitter %0.2f", first_lock - n_start, env.st_ferr, env.st_pstd2);
            check(!st_free_run && st_frame_locked, "S5: locked in the new mode");
            check(env.st_ferr < FLIM && env.st_ferr > -FLIM, "S5: frame rate within the limit in the new mode");
            common_checks;
        end
        finish_tb("tb_sys");
    end
endmodule
