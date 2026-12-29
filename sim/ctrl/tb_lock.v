`timescale 1ns/1fs
// tb_lock - the frame-lock loop (ctrl_lock) in closed loop with an ideal plant.
//
// The "output" frame strobe is generated from the trim the loop itself asks for,
// delayed by LAT ticks (the time the I2C writes take).  The plant is
//     f_pix = f_nom * (a + (bn + u) / 2^19) / (a + bn / 2^19)
// with the PLL numbers of the mode.  Frame sizes are divided by S and the loop
// gain is scaled by GS (S = 2^GS), which gives the same dynamics per frame in
// 1/S of the simulation time.  (make full runs S = 1.)
//
// Part A  pull-in from three start phases: frames to lock, output frame rate
//         against the input in ppm, phase mean and jitter, trim at the end
// Part B  rates too far apart (PAL Amiga, 60 Hz mode and the reverse): the loop
//         stays free running with the trim at 0
// Part C  input invalid (in_ok low), input strobes stop, then return
// Part D  lock_phase changed while locked
// Part E  clr while locked
//
// Plusargs: +only_case=K  one case of Part A;  +trace  print every output frame.
module tb_lock #(
    parameter integer S   = 32,
    parameter integer GS  = 5,
    parameter integer NF  = 330,         // frames per run in part A
    parameter integer ALL = 0            // 1: all nine cases and three phases
);
    `include "tb_ctrl.vh"

    // frame-rate error limit: with frames cut to 1/S, one tick of phase drift over the
    // 100-frame measurement window is 0.57 ppm (S = 32)
    localparam real FLIM = (S > 1) ? 3.0 : 1.0;


    reg     trace;
    integer only_case;
    reg clk = 1'b0;
    real half28, T28, t0;
    initial begin half28 = 0.5e9 / 28375160.0; T28 = 2.0 * half28; t0 = 0.0; end
    always #(half28) clk = ~clk;

    reg  clr = 1'b1;
    reg  in_stb = 1'b0, out_stb = 1'b0, in_ok = 1'b1;
    reg  [20:0] lock_phase;
    wire signed [17:0] u;
    wire free, locked;

    ctrl_lock #(.GS(GS)) dut (
        .clk(clk), .clr(clr), .in_stb(in_stb), .out_stb(out_stb), .in_ok(in_ok),
        .lock_phase(lock_phase), .u(u), .free(free), .locked(locked)
    );

    // ------------------------------------------------------------ cases
    reg [255:0] c_name;
    real    c_f28, c_fpix;
    integer c_a, c_bn, c_fpx, c_lt, c_la, c_lb;
    task load_case;
        input integer k;
        begin
            c_f28 = 28375160.0; c_lt = 1816; c_lb = 0;
            case (k)
            0: begin c_name = "PAL 313 -> 576p50";        c_a = 34; c_bn = 293601; c_fpx = 540000;  c_fpix = 27.0e6;   c_la = 313; c_lb = 313; end
            1: begin c_name = "PAL 312 -> 576p50";        c_a = 34; c_bn = 293601; c_fpx = 540000;  c_fpix = 27.0e6;   c_la = 312; c_lb = 312; end
            2: begin c_name = "PAL interlaced -> 576p50"; c_a = 34; c_bn = 293601; c_fpx = 540000;  c_fpix = 27.0e6;   c_la = 313; c_lb = 312; end
            3: begin c_name = "PAL 313 -> 720p50";        c_a = 35; c_bn = 335544; c_fpx = 1485000; c_fpix = 74.25e6;  c_la = 313; c_lb = 313; end
            4: begin c_name = "PAL interl. -> 1080p50";   c_a = 35; c_bn = 335544; c_fpx = 2970000; c_fpix = 148.5e6;  c_la = 313; c_lb = 312; end
            5: begin c_name = "NTSC 263 -> 480p60";       c_f28 = 28636360.0; c_a = 34; c_bn = 293601; c_fpx = 450450;  c_fpix = 27.0e6;   c_la = 263; c_lb = 263; end
            6: begin c_name = "NTSC 262 -> 480p60";       c_f28 = 28636360.0; c_a = 34; c_bn = 293601; c_fpx = 450450;  c_fpix = 27.0e6;   c_la = 262; c_lb = 262; end
            7: begin c_name = "NTSC interl. -> 720p60";   c_f28 = 28636360.0; c_a = 35; c_bn = 335544; c_fpx = 1237500; c_fpix = 74.25e6;  c_la = 263; c_lb = 262; end
            8: begin c_name = "NTSC 263 -> 1080p60";      c_f28 = 28636360.0; c_a = 35; c_bn = 335544; c_fpx = 2475000; c_fpix = 148.5e6;  c_la = 263; c_lb = 263; end
            9:  begin c_name = "PAL -> 480p60 (17 % off)";  c_a = 34; c_bn = 293601; c_fpx = 450450;  c_fpix = 27.0e6;   c_la = 313; c_lb = 312; end
            10: begin c_name = "NTSC -> 576p50 (17 % off)"; c_f28 = 28636360.0; c_a = 34; c_bn = 293601; c_fpx = 540000; c_fpix = 27.0e6; c_la = 263; c_lb = 262; end
            11: begin c_name = "PAL -0.64 % -> 576p50";   c_a = 34; c_bn = 293601; c_fpx = 540000;  c_fpix = 27.0e6;   c_la = 311; c_lb = 310; end
            12: begin c_name = "PAL +0.64 % -> 576p50";   c_a = 34; c_bn = 293601; c_fpx = 540000;  c_fpix = 27.0e6;   c_la = 315; c_lb = 314; end
            default: begin c_name = "none"; c_a = 34; c_bn = 293601; c_fpx = 540000; c_fpix = 27.0e6; c_la = 313; c_lb = 313; end
            endcase
            if (c_lb == 0) c_lb = c_la;
        end
    endtask

    // ------------------------------------------------------------ run control
    integer run_id;
    reg     en_in, en_out;
    initial begin run_id = 0; en_in = 1'b0; en_out = 1'b0; end

    function integer tick_of;
        input real t;
        begin tick_of = $rtoi((t - t0) / T28 + 0.5); end
    endfunction

    // ------------------------------------------------------------ input strobes
    integer in_len, in_idx, in_frac, my_in;
    integer n_in;
    integer t_in [0:4095];
    integer t_in_last;
    reg     in_hold;                     // stop the strobes (part C)
    initial begin n_in = 0; t_in_last = 0; in_hold = 1'b0; end

    task next_in;
        integer lines;
        begin
            lines   = (in_idx % 2 == 0) ? c_la : c_lb;
            in_frac = in_frac + lines * c_lt;
            in_len  = in_frac / S;
            in_frac = in_frac % S;
            in_idx  = in_idx + 1;
        end
    endtask

    always begin : ingen
        wait (en_in === 1'b1);
        my_in = run_id;
        in_idx = 0; in_frac = 0;
        @(posedge clk);
        next_in;
        while (en_in === 1'b1 && my_in == run_id) begin
            @(posedge clk);
            if (!in_hold) begin
                in_stb <= 1'b1;
                t_in_last = tick_of($realtime);
                if (n_in < 4096) t_in[n_in] = t_in_last;
                n_in = n_in + 1;
            end
            @(posedge clk);
            in_stb <= 1'b0;
            #((in_len - 2.25) * T28);
            next_in;
        end
    end

    // ------------------------------------------------------------ plant
    integer LAT;
    real    ratio, ratio_new, chg_time;
    reg     chg_pend;
    real    px, rate, t_need, tnow, dt, t_edge;
    integer my_pl, n_out;
    integer t_out [0:4095];
    integer ph_hist [0:4095];
    initial begin LAT = 0; ratio = 1.0; ratio_new = 1.0; chg_time = 0.0; chg_pend = 1'b0; n_out = 0; end

    function real ratio_of;
        input integer uu;
        begin
            ratio_of = (c_a + (c_bn + uu) / 524288.0) / (c_a + c_bn / 524288.0);
        end
    endfunction

    always @(u) if (!clr) begin
        chg_time  = $realtime + LAT * T28;
        ratio_new = ratio_of(u);
        chg_pend  = 1'b1;
    end

    always begin : plant
        wait (en_out === 1'b1);
        my_pl = run_id;
        px = 0.0; ratio = 1.0; chg_pend = 1'b0;
        @(posedge clk);
        while (en_out === 1'b1 && my_pl == run_id) begin
            rate   = c_fpix * ratio * S * 1.0e-9;           // pixels per ns
            t_need = (c_fpx - px) / rate;
            tnow   = $realtime;
            if (chg_pend && (chg_time - tnow) < t_need) begin
                dt = chg_time - tnow;
                if (dt < 0.0) dt = 0.0;
                #(dt);
                px = px + rate * dt;
                ratio = ratio_new;
                chg_pend = 1'b0;
            end else begin
                #(t_need - 0.25 * T28);
                @(posedge clk);
                t_edge = $realtime;
                // carry what the edge alignment added so that the mean rate is exact
                px = rate * (t_edge - (tnow + t_need));
                out_stb <= 1'b1;
                t_out[n_out] = tick_of(t_edge);
                ph_hist[n_out] = tick_of(t_edge) - t_in_last;
                if (trace) $display("T n=%0d ph=%0d u=%0d free=%0d locked=%0d", n_out, ph_hist[n_out], u, free, locked);
                n_out = n_out + 1;
                @(posedge clk);
                out_stb <= 1'b0;
                px = px + rate * T28;
            end
        end
    end

    // u may only change shortly after an output strobe
    integer last_out_t, bad_upd, max_abs_u;
    integer u_lo, u_hi, prev_u, max_step;
    initial begin last_out_t = -1000; bad_upd = 0; max_abs_u = 0; prev_u = 0; max_step = 0; end
    always @(posedge out_stb) begin
        last_out_t = tick_of($realtime);
        if (n_out >= NF - 100) begin if (u < u_lo) u_lo = u; if (u > u_hi) u_hi = u; end
    end
    always @(u) begin
        if (!clr && (tick_of($realtime) - last_out_t) > 30) bad_upd = bad_upd + 1;
        if (u > max_abs_u) max_abs_u = u;
        if (-u > max_abs_u) max_abs_u = -u;
        if (!clr && (u - prev_u) > max_step) max_step = u - prev_u;
        if (!clr && (prev_u - u) > max_step) max_step = prev_u - u;
        prev_u = u;
        if (n_out >= NF - 100) begin if (u < u_lo) u_lo = u; if (u > u_hi) u_hi = u; end
    end

    // lock bookkeeping
    integer first_lock;
    reg     free_low;
    always @(posedge locked) if (!free && first_lock < 0) first_lock = n_out;
    always @(free) if (!free) free_low = 1'b1;

    // ------------------------------------------------------------ helpers
    task start_run;
        input integer case_k;
        input real    ph0;
        input integer ntarget;
        begin
            load_case(case_k);
            en_in = 1'b0; en_out = 1'b0; in_hold = 1'b0; in_ok = 1'b1;
            clr = 1'b1;
            run_id = run_id + 1;
            repeat (4) @(posedge clk);
            half28 = 0.5e9 / c_f28; T28 = 2.0 * half28;
            repeat (4) @(posedge clk);
            t0 = $realtime;
            n_in = 0; n_out = 0; t_in_last = 0; first_lock = -1; free_low = 1'b0;
            max_abs_u = 0; bad_upd = 0; last_out_t = -1000;
            u_lo = 1000000; u_hi = -1000000; max_step = 0;
            lock_phase = ntarget;
            @(posedge clk);
            clr = 1'b0;
            en_in = 1'b1;
            while (n_in < 4) @(posedge clk);
            #(ph0 * (c_la * c_lt / S) * T28);
            en_out = 1'b1;
        end
    endtask

    task run_frames;
        input integer nfr;
        integer target;
        begin
            target = n_out + nfr;
            while (n_out < target) @(posedge out_stb);
        end
    endtask

    real    st_ferr, st_pstd, st_pstd2, st_pmean;
    task stats;
        input integer n0;
        input integer n1;
        real m, v, s1, s2, p, mo, mi;
        integer j, ia, ib, cnt;
        begin
            // an even number of frame intervals, so that interlaced 312 / 313-line fields average out
            if (((n1 - 1 - n0) % 2) != 0) n1 = n1 - 1;
            cnt = n1 - n0;
            mo = (1.0 * (t_out[n1-1] - t_out[n0])) / (n1 - 1 - n0);
            ia = 0;
            for (j = 0; j < n_in; j = j + 1) if (t_in[j] <= t_out[n0]) ia = j;
            ib = ia + (n1 - 1 - n0);
            mi = (1.0 * (t_in[ib] - t_in[ia])) / (ib - ia);
            st_ferr = (mo - mi) / mi * 1.0e6;
            s1 = 0.0; s2 = 0.0;
            for (j = n0; j < n1; j = j + 1) begin p = ph_hist[j]; s1 = s1 + p; s2 = s2 + p * p; end
            st_pmean = s1 / cnt;
            v = s2 / cnt - st_pmean * st_pmean;
            st_pstd = (v > 0.0) ? $sqrt(v) : 0.0;
            s1 = 0.0; s2 = 0.0;
            for (j = n0; j < n1 - 1; j = j + 2) begin p = 0.5 * (ph_hist[j] + ph_hist[j+1]); s1 = s1 + p; s2 = s2 + p * p; end
            m = s1 / (cnt / 2);
            v = s2 / (cnt / 2) - m * m;
            st_pstd2 = (v > 0.0) ? $sqrt(v) : 0.0;
        end
    endtask

    integer case_k, ph_k, tgt, nph, ncase, u_before, i, n_start, k;
    real    ph0s [0:2];
    integer worst_lock;
    real    worst_ferr, worst_pstd2;
    integer ramp_ok, last_u, step_max, ramp_frames;

    task case_a;
        input integer ck;
        input real    ph0;
        integer tg;
        begin
            load_case(ck);
            tg = (c_la * c_lt / S) * 3 / 10;            // 0.3 of an input frame
            start_run(ck, ph0, tg);
            run_frames(NF);
            stats(NF - 100, NF);
            $display("%0s ph0=%0.2f: lock after %0d frames, free=%0d, final u=%0d, freq error %0.2f ppm, phase mean %0.1f (target %0d), jitter %0.2f (2-frame avg %0.2f) ticks, max |u| %0d",
                     c_name, ph0, first_lock, free, u, st_ferr, st_pmean, tg, st_pstd, st_pstd2, max_abs_u);
            check(first_lock >= 0 && first_lock <= 300, "locked within 300 frames");
            check(!free, "tracking at the end of the run");
            check(locked, "locked flag at the end of the run");
            check(st_ferr < FLIM && st_ferr > -FLIM, "output rate within the limit of the input rate (1 ppm at real size, 3 ppm scaled)");
            check(st_pstd2 < 3.0, "phase jitter (2-frame average) under 3 ticks");
            check((st_pmean - tg) > -12.0 && (st_pmean - tg) < 12.0, "mean phase at the target");
            check(bad_upd == 0, "trim changes only just after an output strobe");
            check(max_abs_u <= 90112, "trim inside the clamp");
            $display("   trim over the last 100 frames: %0d .. %0d (ripple %0d steps), largest step in one frame %0d", u_lo, u_hi, u_hi - u_lo, max_step);
            check(max_step <= 4100, "trim moves by at most 4096 steps per frame");
            // the x32 scaled loop gain magnifies one-tick measurement steps: 512 to 1280 steps of
            // ripple in every case; 2304 when interlaced fields are not averaged out (mutant l02)
            check((u_hi - u_lo) < 1800, "trim ripple over the last 100 frames under 1800 steps");
            if (first_lock > worst_lock) worst_lock = first_lock;
            if (st_ferr > worst_ferr) worst_ferr = st_ferr;
            if (-st_ferr > worst_ferr) worst_ferr = -st_ferr;
            if (st_pstd2 > worst_pstd2) worst_pstd2 = st_pstd2;
        end
    endtask

    initial begin
        #(8000000000.0);
        $display("FAIL tb_lock: watchdog");
        $finish;
    end

    initial begin
        trace = $test$plusargs("trace");
        if (!$value$plusargs("only_case=%d", only_case)) only_case = -1;
        lock_phase = 21'd0;
        ph0s[0] = 0.05; ph0s[1] = 0.45; ph0s[2] = 0.85;
        worst_lock = 0; worst_ferr = 0.0; worst_pstd2 = 0.0;
        LAT = 34000 / S;                       // 1.2 ms of I2C writes
        repeat (10) @(posedge clk);

        // ------------------------------------------------ part A
        if (ALL) begin
            for (k = 0; k < 9; k = k + 1)
                for (ph_k = 0; ph_k < 3; ph_k = ph_k + 1)
                    if (only_case < 0 || only_case == k) case_a(k, ph0s[ph_k]);
        end else begin
            if (only_case < 0 || only_case == 0) begin case_a(0, 0.05); case_a(0, 0.45); case_a(0, 0.85); end
            if (only_case < 0 || only_case == 2) begin case_a(2, 0.05); case_a(2, 0.85); end
            if (only_case < 0 || only_case == 5) case_a(5, 0.45);
            if (only_case < 0 || only_case == 7) case_a(7, 0.85);
            if (only_case < 0 || only_case == 4) case_a(4, 0.45);
        end
        $display("part A: worst lock %0d frames, worst |freq error| %0.2f ppm, worst 2-frame phase jitter %0.2f ticks", worst_lock, worst_ferr, worst_pstd2);

        if (only_case < 0) begin
            // ------------------------------------------------ part B
            for (case_k = 9; case_k <= 12; case_k = case_k + 1) begin
                load_case(case_k);
                tgt = (c_la * c_lt / S) * 3 / 10;
                start_run(case_k, 0.4, tgt);
                run_frames(160);
                $display("%0s: free=%0d u=%0d ever tracked=%0d max|u|=%0d", c_name, free, u, free_low, max_abs_u);
                check(free && !free_low, "out-of-range rates: stays free running");
                check(u == 0 && max_abs_u == 0, "out-of-range rates: trim stays 0");
                check(!locked, "out-of-range rates: never locked");
            end

            // ------------------------------------------------ part C
            load_case(0);
            tgt = (c_la * c_lt / S) * 3 / 10;
            start_run(0, 0.3, tgt);
            run_frames(NF - 30);
            check(!free && locked, "C: locked before the input goes away");
            u_before = u;
            in_ok = 1'b0;
            run_frames(2);
            check(free && !locked, "C: in_ok low: free within two frames");
            ramp_ok = 1; last_u = u; step_max = 0; ramp_frames = 0;
            for (i = 0; i < 40 && u != 0; i = i + 1) begin
                run_frames(1);
                if ((last_u - u) > step_max) step_max = last_u - u;
                if ((u - last_u) > step_max) step_max = u - last_u;
                if (u != 0 && ((last_u > 0 && u > last_u) || (last_u < 0 && u < last_u))) ramp_ok = 0;
                last_u = u; ramp_frames = ramp_frames + 1;
            end
            $display("C: in_ok low: trim %0d -> %0d, %0d frames, largest step %0d", u_before, u, ramp_frames, step_max);
            check(u == 0, "C: trim returns to 0 while free running");
            check(ramp_ok && step_max <= 4100, "C: trim ramps monotonically, at most 4096 steps per frame");
            run_frames(5);
            check(free && u == 0, "C: stays free while in_ok is low");
            in_ok = 1'b1;
            first_lock = -1;
            n_start = n_out;
            i = 0;
            while (free && i < 60) begin run_frames(1); i = i + 1; end
            $display("C: tracking entered %0d frames after in_ok returned", i);
            check(i >= 8, "C: tracking is entered only after 8 good frames");
            run_frames(250);
            check(!free && locked, "C: relocks after in_ok returns");
            $display("C: relocked %0d frames after in_ok returned", first_lock - n_start);
            check(first_lock - n_start < 200, "C: relock within 200 frames");
            // input strobes stop
            // strobes stop for longer than the 2^21 ticks the loop waits (3.7 frames at the real
            // size, so S * 3.7 + 4 scaled frames here)
            in_hold = 1'b1;
            #(((2097152 / (c_la * c_lt / S)) + 4) * (c_la * c_lt / S) * T28);
            check(free && !locked, "C: input strobes missing for 2^21 ticks: free running");
            in_hold = 1'b0;
            first_lock = -1;
            n_start = n_out;
            run_frames(300);
            check(!free && locked, "C: relocks after the strobes return");
            $display("C: relocked %0d frames after the strobes returned", first_lock - n_start);
            // output strobes stop for longer than 2^21 ticks
            en_out = 1'b0;
            #(((2097152 / (c_la * c_lt / S)) + 4) * (c_la * c_lt / S) * T28);
            check(free && !locked, "C: output strobes missing for 2^21 ticks: free running");
            en_out = 1'b1;
            first_lock = -1;
            n_start = n_out;
            run_frames(300);
            check(!free && locked, "C: relocks after the output strobes return");

            // ------------------------------------------------ part D
            n_start = n_out;
            lock_phase = lock_phase + (c_la * c_lt / S) / 5;
            run_frames(3);
            check(!free && !locked, "D: a phase step of 0.2 frame drops the locked flag (tracking continues)");
            run_frames(197);
            stats(n_out - 60, n_out);
            $display("D: lock_phase +0.2 frame: mean phase %0.1f, target %0d", st_pmean, lock_phase);
            check(!free && locked, "D: still locked after lock_phase changed");
            check((st_pmean - lock_phase) > -12.0 && (st_pmean - lock_phase) < 12.0, "D: phase moved to the new target");

            // ------------------------------------------------ part E
            clr = 1'b1;
            @(posedge clk); @(posedge clk);
            check(u == 0 && free && !locked, "E: clr: trim 0, free running");
            clr = 1'b0;
            run_frames(250);
            check(!free && locked, "E: locks again after clr");

            // ------------------------------------------------ part F
            // the input rate jumps to NTSC while the loop is tracking: it has to let go
            c_la = 263; c_lb = 263;
            run_frames(6);
            check(free && !locked, "F: input rate far from nominal: free running within 6 frames");
            run_frames(60);
            check(free && u == 0, "F: trim back at 0");
        end
        finish_tb("tb_lock");
    end
endmodule
