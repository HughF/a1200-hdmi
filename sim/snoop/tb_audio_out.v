// Self-checking testbench for audio_out (+ i2s_tx).
//
// What is checked, and against what:
//  1. Box average.  A model in the testbench keeps its own 32-bit phase
//     accumulator (same arithmetic as the contract: add the PAL / NTSC increment
//     every clk28 cycle, a carry ends a 48 kHz period), sums left/right at every
//     cck_tick of the period and computes sum/N rounded to the nearest integer,
//     halves away from zero.  A tick in the cycle of the carry belongs to the new
//     period.  Inputs change at every tick edge (so sampling one cycle early or
//     late would give different numbers).  Random full-range data, tie cases
//     (average exactly x.5, positive and negative), extremes and stopped CCK.
//  2. pcm_stb timing: exactly 55 cycles after the carry cycle (3 if the period
//     had no ticks).
//  3. 48 kHz rate: cycles between the first and the (K+1)-th pcm_stb for K=1000,
//     for the PAL and the NTSC clock; resolution of one cycle in 590 000 is
//     1.7 ppm.  The increment constants are also checked against a fresh
//     computation, which gives the exact rate error.
//  4. I2S: sclk/lrclk/sdata are decoded from the pins alone: 32 sclk rising edges
//     per lrclk phase, lrclk low = left, MSB one sclk after the lrclk edge, 16
//     data bits then zero padding, data and lrclk changing only on the sclk falling
//     edge; the decoded words must equal the pcm_l/pcm_r values reported at
//     pcm_stb, delayed by exactly one frame.
module tb_audio_out;
    reg clk = 1'b0;
    always #5 clk = ~clk;

    reg         rst = 1'b1;
    reg         tick = 1'b0;
    reg  signed [15:0] left = 16'sd0, right = 16'sd0;
    reg         pal = 1'b1;
    wire signed [15:0] pcm_l, pcm_r;
    wire        pcm_stb, i2s_sclk, i2s_lrclk, i2s_sdata;

    audio_out dut (.clk28(clk), .rst(rst), .cck_tick(tick), .left(left), .right(right),
                   .pal(pal), .pcm_l(pcm_l), .pcm_r(pcm_r), .pcm_stb(pcm_stb),
                   .i2s_sclk(i2s_sclk), .i2s_lrclk(i2s_lrclk), .i2s_sdata(i2s_sdata));

    integer n_pass = 0, n_fail = 0;
    integer seed = 32'h0badc0de;

    // ---- model ------------------------------------------------------------
    localparam QN = 1024;
    integer cyc;                         // index of the cycle just ended
    reg [63:0] acc_m;
    reg [31:0] inc_pal_m, inc_ntsc_m;
    integer sum_l, sum_r, nt;
    integer q_l [0:QN-1];
    integer q_r [0:QN-1];
    integer q_c [0:QN-1];
    integer q_n [0:QN-1];
    integer qh, qt;
    integer last_l, last_r;
    integer bad_val, bad_time, n_stb, n_periods;
    reg     nz_seen;
    reg     fast = 1'b0;
    integer mode_data;                   // 0 random, 1 ties, 2 extremes, 3 no ticks, 4 hold-zero
    integer tph;                         // tick phase counter
    reg [63:0] s64;

    function integer avg_exp;
        input integer sum;
        input integer n;
        begin
            if (sum >= 0) avg_exp = (2*sum + n) / (2*n);
            else          avg_exp = -((2*(-sum) + n) / (2*n));
        end
    endfunction

    // data source
    integer tickno;
    task next_data;
        integer r;
        begin
            case (mode_data)
                0: begin
                    r = $random(seed); left <= r[15:0];
                    r = $random(seed); right <= r[15:0];
                end
                1: begin                  // alternate x, x+1: ties whenever N is even
                    left  <= (tickno & 1) ? 16'sd2 : 16'sd1;
                    right <= (tickno & 1) ? -16'sd2 : -16'sd1;
                end
                2: begin                  // extremes
                    left  <= (tickno & 2) ? 16'sd32767 : -16'sd32768;
                    right <= (tickno & 2) ? -16'sd32768 : 16'sd32767;
                end
                default: begin left <= left; right <= right; end
            endcase
        end
    endtask

    reg [63:0] sumv;
    reg        carry;
    integer    inc_use;
    always @(posedge clk) begin
        cyc <= cyc + 1;
        if (fast) begin
            if (pcm_stb === 1'b1) n_stb = n_stb + 1;
        end else if (rst) begin
            acc_m = 0; sum_l = 0; sum_r = 0; nt = 0; qh = 0; qt = 0;
            last_l = 0; last_r = 0; tph = 0; tickno = 0;
            tick <= 1'b0;
        end else begin
            // ---- model of the cycle that just ended ----
            inc_use = pal ? inc_pal_m : inc_ntsc_m;
            sumv = acc_m + inc_use;
            carry = sumv[32];
            if (carry) begin
                if (nt == 0) begin
                    q_l[qh % QN] = last_l; q_r[qh % QN] = last_r;
                end else begin
                    q_l[qh % QN] = avg_exp(sum_l, nt); q_r[qh % QN] = avg_exp(sum_r, nt);
                    last_l = q_l[qh % QN]; last_r = q_r[qh % QN];
                end
                q_c[qh % QN] = cyc; q_n[qh % QN] = nt;
                qh = qh + 1;
                sum_l = tick ? left : 0; sum_r = tick ? right : 0; nt = tick ? 1 : 0;
            end else if (tick) begin
                sum_l = sum_l + left; sum_r = sum_r + right; nt = nt + 1;
            end
            acc_m = sumv[31:0];

            // ---- check pcm_stb against the oldest pending period ----
            if (pcm_stb === 1'b1) begin
                n_stb = n_stb + 1;
                if (qt >= qh) begin
                    bad_time = bad_time + 1;
                end else begin
                    if (cyc != q_c[qt % QN] + ((q_n[qt % QN] == 0) ? 3 : 55)) bad_time = bad_time + 1;
                    if (pcm_l !== q_l[qt % QN] || pcm_r !== q_r[qt % QN]) begin
                        if (bad_val == 0)
                            $display("  first value mismatch at cycle %0d: L %0d (want %0d) R %0d (want %0d) N=%0d",
                                     cyc, pcm_l, q_l[qt % QN], pcm_r, q_r[qt % QN], q_n[qt % QN]);
                        bad_val = bad_val + 1;
                    end
                    qt = qt + 1;
                end
            end

            // ---- tick generation (every 8 cycles, or none) and data ----
            tph = (tph + 1) & 7;
            if (mode_data == 3) begin
                tick <= 1'b0;
            end else begin
                tick <= (tph == 0);
                if (tick) begin tickno = tickno + 1; end
                if (tick) next_data;
            end
        end
    end

    // ---- I2S decoder (pins only) --------------------------------------------
    reg  p_sclk = 1'b0, p_lr = 1'b0, p_sd = 1'b0;
    reg  lr_at_rise;
    integer rises, bitn, nwords_dec, dec_bad;
    reg [31:0] shreg;
    integer dl [0:QN-1];
    integer dr [0:QN-1];
    reg     dlr [0:2*QN-1];
    integer dw  [0:2*QN-1];
    integer ndw;
    reg     seen_ws;
    reg     lr_prev_rise;
    reg     i2s_en;
    integer setup_bad;
    reg [15:0] cur;
    integer pad_ones;

    always @(posedge clk) if (!rst && i2s_en && !fast) begin
        // setup rule: sdata / lrclk change only in a cycle where sclk falls
        if ((i2s_sdata !== p_sd || i2s_lrclk !== p_lr) && !(p_sclk === 1'b1 && i2s_sclk === 1'b0))
            setup_bad = setup_bad + 1;
        // rising edge of sclk: sample
        if (p_sclk === 1'b0 && i2s_sclk === 1'b1) begin
            if (!seen_ws) begin
                if (i2s_lrclk !== lr_prev_rise) begin
                    seen_ws = 1'b1; rises = 0; cur = 16'd0; pad_ones = 0;
                end
            end
            if (seen_ws) begin
                if (i2s_lrclk !== lr_prev_rise && rises != 0) begin
                    // lrclk changed since the previous rising edge: new word
                    if (rises != 32) dec_bad = dec_bad + 1;
                    dlr[ndw] = lr_prev_rise; dw[ndw] = $signed(cur); ndw = ndw + 1;
                    if (pad_ones != 0) dec_bad = dec_bad + 1;
                    rises = 0; cur = 16'd0; pad_ones = 0;
                end
                // rises = 0: pad bit of previous word (must be 0); 1..16: data MSB first; 17..31 pad
                if (rises == 0) begin
                    if (i2s_sdata !== 1'b0) pad_ones = pad_ones + 1;
                end else if (rises <= 16) begin
                    cur = {cur[14:0], i2s_sdata};
                end else begin
                    if (i2s_sdata !== 1'b0) pad_ones = pad_ones + 1;
                end
                rises = rises + 1;
            end
            lr_prev_rise = i2s_lrclk;
        end
        p_sclk = i2s_sclk; p_lr = i2s_lrclk; p_sd = i2s_sdata;
    end

    // ---- helpers --------------------------------------------------------------
    task do_reset;
        input p;
        begin
            @(posedge clk);
            pal <= p; rst <= 1'b1; i2s_en = 1'b0;
            repeat (4) @(posedge clk);
            rst <= 1'b0;
            @(posedge clk);
            n_stb = 0; bad_val = 0; bad_time = 0; setup_bad = 0; dec_bad = 0;
            ndw = 0; seen_ws = 1'b0; rises = 0; lr_prev_rise = 1'b0; p_sclk = 1'b0; p_lr = 1'b0; p_sd = 1'b0;
            i2s_en = 1'b1;
        end
    endtask

    task run_periods;
        input integer np;           // periods of 48 kHz (590-ish cycles each)
        integer c;
        begin
            c = 0;
            while (n_stb < np) @(posedge clk);
        end
    endtask

    task flag;
        input [8*170-1:0] name;
        input ok;
        begin
            if (ok) begin $display("PASS %0s", name); n_pass = n_pass + 1; end
            else    begin $display("FAIL %0s", name); n_fail = n_fail + 1; end
        end
    endtask

    // ---- main ----------------------------------------------------------------------
    integer pm, k, base, errs, t0, t1, kk;
    real    ppm, f_clk, ideal;
    integer inc_exp;
    integer cmatch, cpairs, nmis;
    reg [8*170-1:0] nm;

    initial begin
        cyc = 0; mode_data = 0; i2s_en = 1'b0;
        inc_pal_m  = 32'd7265454;
        inc_ntsc_m = 32'd7199184;
        n_stb = 0; bad_val = 0; bad_time = 0;

        // ---- constants ----
        inc_exp = $rtoi(48000.0 * 4294967296.0 / 28375160.0 + 0.5);
        flag("INC_PAL is round(2^32 * 48000 / 28 375 160)", dut.INC_PAL == inc_exp && inc_pal_m == inc_exp);
        inc_exp = $rtoi(48000.0 * 4294967296.0 / 28636360.0 + 0.5);
        flag("INC_NTSC is round(2^32 * 48000 / 28 636 360)", dut.INC_NTSC == inc_exp && inc_ntsc_m == inc_exp);
        ppm = ((4294967296.0 * 48000.0 / dut.INC_PAL) / 28375160.0 - 1.0) * 1.0e6;   // clock cycles per period, relative
        $display("  exact rate error from the constants: PAL %f ppm", -ppm);
        ppm = ((4294967296.0 * 48000.0 / dut.INC_NTSC) / 28636360.0 - 1.0) * 1.0e6;
        $display("  exact rate error from the constants: NTSC %f ppm", -ppm);

        for (pm = 1; pm >= 0; pm = pm - 1) begin
            // =============================================================
            // box average + pcm_stb timing + I2S, PAL (pm=1) and NTSC (pm=0)
            // =============================================================
            do_reset(pm);
            // phase A: random full-range data, 60 periods
            mode_data = 0;
            run_periods(60);
            // phase B: x.5 ties, 30 periods
            mode_data = 1;
            run_periods(90);
            // phase C: extremes, 20 periods
            mode_data = 2;
            run_periods(110);
            // phase D: CCK stops: 8 periods without ticks
            mode_data = 3;
            run_periods(118);
            // phase E: CCK back, random again
            mode_data = 0;
            run_periods(140);
            // let the last I2S frames come out
            repeat (1500) @(posedge clk);
            $sformat(nm, "audio_out %0s: box average of %0d periods equals sum/N rounded, exact (random, ties, extremes, stopped CCK)",
                     pm ? "PAL" : "NTSC", n_stb);
            flag(nm, bad_val == 0 && bad_time == 0 && n_stb >= 140 && qt >= 140);
            if (bad_time != 0) $display("  pcm_stb timing violations: %0d", bad_time);

            // N per period must be about CCK/48 kHz
            begin : ncheck
                integer j, nmin, nmax;
                nmin = 1000; nmax = 0;
                for (j = 2; j < 60; j = j + 1) begin
                    if (q_n[j % QN] < nmin) nmin = q_n[j % QN];
                    if (q_n[j % QN] > nmax) nmax = q_n[j % QN];
                end
                $sformat(nm, "audio_out %0s: ticks per period are %0d..%0d (CCK/48 kHz = %0s)", pm ? "PAL" : "NTSC",
                         nmin, nmax, pm ? "73.89" : "74.57");
                flag(nm, pm ? (nmin == 73 && nmax == 74) : (nmin == 74 && nmax == 75));
            end

            // I2S: decoded words vs pcm sequence
            begin : i2s_check
                integer j, bad, pairs, fl, fr;
                bad = 0; pairs = 0;
                // words alternate; the first decoded word is the right word of frame 1
                // (the first lrclk edge is low -> high); it must be 0 (reset value)
                if (ndw < 20) bad = bad + 1;
                if (dlr[0] !== 1'b1 || dw[0] != 0) bad = bad + 1;
                // pairs: word 1 = left of frame 2, word 2 = right of frame 2, ...
                // The first complete (left, right) pair is frame 1, which still carries the reset
                // value; pair number m (m = 1, 2, ...) carries pcm result m-1.
                for (j = 1; j + 1 < ndw; j = j + 2) begin
                    if (dlr[j] !== 1'b0 || dlr[j+1] !== 1'b1) bad = bad + 1;
                    fl = (j + 1) / 2;     // pair number m
                    if (fl == 1) begin
                        if (dw[j] != 0 || dw[j+1] != 0) bad = bad + 1;
                        pairs = pairs + 1;
                    end else if (fl - 1 <= qt) begin
                        if (dw[j] != q_l[(fl - 2) % QN] || dw[j+1] != q_r[(fl - 2) % QN]) begin
                            if (bad == 0)
                                $display("  I2S pair %0d: decoded L %0d R %0d, pcm result %0d is %0d %0d", fl, dw[j], dw[j+1],
                                         fl - 1, q_l[(fl-2) % QN], q_r[(fl-2) % QN]);
                            bad = bad + 1;
                        end
                        pairs = pairs + 1;
                    end
                end
                $sformat(nm, "audio_out %0s: I2S decoded from pins matches pcm_l/pcm_r, one frame later (%0d frames)", pm ? "PAL" : "NTSC", pairs);
                flag(nm, bad == 0 && pairs >= 100);
                $sformat(nm, "audio_out %0s: I2S framing: 32 sclk per lrclk phase, MSB one sclk after lrclk edge, zero padding", pm ? "PAL" : "NTSC");
                flag(nm, dec_bad == 0);
                $sformat(nm, "audio_out %0s: I2S data and lrclk change only on the sclk falling edge", pm ? "PAL" : "NTSC");
                flag(nm, setup_bad == 0);
            end
        end

        // =================================================================
        // rate
        // =================================================================
        for (pm = 1; pm >= 0; pm = pm - 1) begin
            do_reset(pm);
            mode_data = 3;               // no ticks needed
            i2s_en = 1'b0; fast = 1'b1; n_stb = 0;
            while (n_stb < 1) @(posedge clk);
            t0 = cyc;
            while (n_stb < 1001) @(posedge clk);
            t1 = cyc;
            f_clk = pm ? 28375160.0 : 28636360.0;
            ideal = 1000.0 * f_clk / 48000.0;
            ppm = ((t1 - t0) - ideal) / ideal * 1.0e6;
            $display("  %0s: 1000 periods took %0d cycles, ideal %f, error %f ppm (resolution +-1 cycle = +-%f ppm)",
                     pm ? "PAL" : "NTSC", t1 - t0, ideal, ppm, 1.0e6 / ideal);
            $sformat(nm, "audio_out %0s: 48 kHz rate within 2 ppm over 1000 periods (measured %f ppm)", pm ? "PAL" : "NTSC", ppm);
            flag(nm, (ppm < 2.0) && (ppm > -2.0));
            fast = 1'b0;
        end

        // =================================================================
        // pal switches the increment
        // =================================================================
        do_reset(1); i2s_en = 1'b0; mode_data = 3; fast = 1'b1; n_stb = 0;
        while (n_stb < 1) @(posedge clk);
        t0 = cyc;
        while (n_stb < 51) @(posedge clk);
        t1 = cyc;
        kk = t1 - t0;
        fast = 1'b0;
        do_reset(0); i2s_en = 1'b0; mode_data = 3; fast = 1'b1; n_stb = 0;
        while (n_stb < 1) @(posedge clk);
        t0 = cyc;
        while (n_stb < 51) @(posedge clk);
        t1 = cyc;
        fast = 1'b0;
        flag("audio_out: pal input selects the PAL / NTSC increment (50 periods: 29557.5 vs 29829.5 cycles, +-1)",
             (kk >= 29556 && kk <= 29559) && ((t1 - t0) >= 29828 && (t1 - t0) <= 29831));

        $display("audio_out: %0d checks passed, %0d failed", n_pass, n_fail);
        if (n_fail == 0) $display("PASS tb_audio_out all");
        else             $display("FAIL tb_audio_out");
        $finish;
    end
endmodule
