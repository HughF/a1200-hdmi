`timescale 1ns/1fs
// ctrl_env - test environment for `ctrl`: the DUT, an ADV7513 and an Si5351A on
// one I2C bus (with the bus monitor), the pixel clock the Si5351A model
// produces, a stand-in for video_out that makes one frame strobe per frame of
// pixel clocks (held in reset by pix_rst_req), and an Amiga-side frame strobe
// generator.  Also holds the expected register tables, written from the data
// sheets independently of the RTL, and the continuous checks.
//
// Frame sizes are divided by S (and the loop gain by GS) in lock tests; S = 1
// is the real size.
//
// cfg_dvi and cfg_audio_adc are inputs like cfg_wide.  build_exp uses their present
// values (the testbench drives them, so the expected tables follow what it asked for).
//
// Continuous checks (each prints FAIL):
//   * while pix_rst_req is low the Si5351A output runs at the nominal
//     frequency of the mode that was selected when pix_rst_req was released
//     (to +-0.6 %, the trim range)
//   * the bus monitor's protocol and timing checks
//   * the model checks (see si5351_model, adv7513_model)

module ctrl_env #(
    parameter MS_DIV      = 2000,
    parameter I2C_DIV     = 71,
    parameter STRETCH_MAX = 40000,
    parameter T_INIT_MS   = 200,
    parameter T_RETRY_MS  = 1000,
    parameter T_CLK_MS    = 10,
    parameter POLL_MS     = 20,
    parameter GAP_MS      = 1,
    parameter POLL_MAX    = 100,
    parameter RETRIES     = 3,
    parameter GS          = 0,
    parameter S           = 1,
    parameter VID_EN      = 1,
    parameter real CLK28_HZ   = 28375160.0,
    parameter real SCALE      = 1.0,
    parameter real SYSINIT_NS = 15000000.0,
    parameter real LOCK_NS    = 200000.0
) (
    input  wire        rst,
    input  wire [2:0]  mode,
    input  wire        cfg_wide,
    input  wire        cfg_dvi,
    input  wire        cfg_audio_adc,
    input  wire [20:0] lock_phase,
    input  wire        hpd,
    input  wire        en_in,            // Amiga frame strobes on
    input  wire        in_hold,          // 1: strobes paused
    input  wire        in_locked,
    input  wire [9:0]  lines_a,
    input  wire [9:0]  lines_b,
    input  wire [11:0] line_ticks,

    output reg         clk28,
    output wire        clk_pix,
    output wire        pix_rst_req,
    output wire        st_hpd,
    output wire        st_ready,
    output wire        st_frame_locked,
    output wire        st_free_run,
    output wire        st_i2c_err,
    output wire        st_seq_err,
    output wire signed [19:0] dbg_trim
);
    // ------------------------------------------------------------ clock
    real half28, T28, t0;
    initial begin clk28 = 1'b0; half28 = 0.5e9 / CLK28_HZ; T28 = 2.0 * half28; t0 = 0.0; end
    always #(half28) clk28 = ~clk28;

    // change the 28 MHz clock (between runs only)
    task set_clk28;
        input real hz;
        begin half28 = 0.5e9 / hz; T28 = 2.0 * half28; end
    endtask

    function integer tick_of;
        input real t;
        begin tick_of = $rtoi((t - t0) / T28 + 0.5); end
    endfunction

    // ------------------------------------------------------------ bus and devices
    tri1 scl, sda;
    wire scl_oe, sda_oe;
    assign scl = scl_oe ? 1'b0 : 1'bz;
    assign sda = sda_oe ? 1'b0 : 1'bz;

    wire irq;
    reg  hpd_pin;
    always @(hpd) hpd_pin = hpd;
    initial hpd_pin = hpd;

    adv7513_model adv (.scl(scl), .sda(sda), .hpd(hpd), .irq(irq));
    si5351_model #(.SYSINIT_NS(SYSINIT_NS), .LOCK_NS(LOCK_NS)) si (.scl(scl), .sda(sda), .clk0(clk_pix));
    i2c_mon #(.SCALE(SCALE), .NAME("bus")) mon (.scl(scl), .sda(sda));

    // ------------------------------------------------------------ Amiga-side strobes
    reg  in_frame_stb;
    integer in_len, in_idx, in_frac;
    integer n_in;
    integer t_in [0:4095];
    integer t_in_last;
    initial begin in_frame_stb = 1'b0; n_in = 0; t_in_last = 0; in_idx = 0; in_frac = 0; in_len = 1000; end

    task next_in;
        integer lines;
        begin
            lines   = (in_idx % 2 == 0) ? lines_a : lines_b;
            in_frac = in_frac + lines * line_ticks;
            in_len  = in_frac / S;
            in_frac = in_frac % S;
            in_idx  = in_idx + 1;
        end
    endtask

    integer in_run;
    initial in_run = 0;
    always @(posedge en_in) in_run = in_run + 1;
    always begin : ingen
        integer my;
        wait (en_in === 1'b1);
        my = in_run;
        in_idx = 0; in_frac = 0; n_in = 0;
        @(posedge clk28);
        next_in;
        while (en_in === 1'b1 && my == in_run) begin
            @(posedge clk28);
            if (!in_hold) begin
                in_frame_stb <= 1'b1;
                t_in_last = tick_of($realtime);
                if (n_in < 4096) t_in[n_in] = t_in_last;
                n_in = n_in + 1;
            end
            @(posedge clk28);
            in_frame_stb <= 1'b0;
            #((in_len - 2.25) * T28);
            next_in;
        end
    end

    // ------------------------------------------------------------ video_out stand-in
    reg  [1:0]  vq;
    reg  [31:0] vacc;
    reg         out_frame_stb_pix;
    integer     n_out;
    integer     t_out [0:4095];
    integer     ph_hist [0:4095];
    reg         trace;
    initial begin vacc = 0; out_frame_stb_pix = 1'b0; n_out = 0; vq = 2'b11; trace = $test$plusargs("trace"); end

    function integer frame_px;
        input [2:0] m;
        begin
            case (m)
            3'd1:    frame_px = 450450;     // 858 x 525
            3'd2:    frame_px = 1485000;    // 1980 x 750
            3'd3:    frame_px = 1237500;    // 1650 x 750
            3'd4:    frame_px = 2970000;    // 2640 x 1125
            3'd5:    frame_px = 2475000;    // 2200 x 1125
            default: frame_px = 540000;     // 864 x 625
            endcase
        end
    endfunction

    wire [2:0] mode_m = (mode >= 3'd6) ? 3'd0 : mode;
    reg  [31:0] vtop;
    always @(posedge clk_pix) begin
        vq <= {vq[0], pix_rst_req};
        out_frame_stb_pix <= 1'b0;
        if (VID_EN) begin
            if (vq[1]) vacc <= 32'd0;
            else begin
                vtop = vacc + S;
                if (vtop >= frame_px(mode_m)) begin
                    vacc <= vtop - frame_px(mode_m);
                    out_frame_stb_pix <= 1'b1;
                end else vacc <= vtop;
            end
        end
    end
    always @(posedge out_frame_stb_pix) begin : rec
        integer te;
        te = tick_of($realtime);
        if (n_out < 4096) begin t_out[n_out] = te; ph_hist[n_out] = te - t_in_last; end
        if (trace) $display("T n=%0d ph=%0d trim=%0d free=%0d locked=%0d", n_out, te - t_in_last, dbg_trim, st_free_run, st_frame_locked);
        n_out = n_out + 1;
    end

    // ------------------------------------------------------------ DUT
    ctrl #(
        .MS_DIV(MS_DIV), .I2C_DIV(I2C_DIV), .STRETCH_MAX(STRETCH_MAX),
        .T_INIT_MS(T_INIT_MS), .T_RETRY_MS(T_RETRY_MS), .T_CLK_MS(T_CLK_MS),
        .POLL_MS(POLL_MS), .GAP_MS(GAP_MS), .POLL_MAX(POLL_MAX), .RETRIES(RETRIES),
        .GS(GS)
    ) dut (
        .clk28(clk28), .rst(rst),
        .scl_oe(scl_oe), .sda_oe(sda_oe), .scl_i(scl), .sda_i(sda),
        .mode(mode), .cfg_wide(cfg_wide), .cfg_dvi(cfg_dvi), .cfg_audio_adc(cfg_audio_adc),
        .cfg_lock_phase(lock_phase),
        .hpd_i(hpd_pin), .int_i(irq),
        .in_frame_stb(in_frame_stb), .in_locked(in_locked),
        .clk_pix(clk_pix), .out_frame_stb_pix(out_frame_stb_pix),
        .pix_rst_req(pix_rst_req), .st_hpd(st_hpd), .st_ready(st_ready),
        .st_frame_locked(st_frame_locked), .st_free_run(st_free_run),
        .st_i2c_err(st_i2c_err), .st_seq_err(st_seq_err), .dbg_trim(dbg_trim)
    );

    // ------------------------------------------------------------ nominal clock of a mode
    function real f_nom;
        input [2:0] m;
        begin
            case (m)
            3'd2, 3'd3: f_nom = 74.25e6;
            3'd4, 3'd5: f_nom = 148.5e6;
            default:    f_nom = 27.0e6;
            endcase
        end
    endfunction

    // ------------------------------------------------------------ continuous checks
    reg [2:0] mode_rel;
    integer   inv_fail;
    initial begin mode_rel = 3'd0; inv_fail = 0; end
    always @(mode_m or pix_rst_req) if (pix_rst_req === 1'b1) mode_rel = mode_m;
    always @(si.freq_hz or pix_rst_req) begin
        if (pix_rst_req === 1'b0) begin
            if (!(si.freq_hz > 0.99 * f_nom(mode_rel) * 0.994 && si.freq_hz < 1.006 * f_nom(mode_rel))) begin
                inv_fail = inv_fail + 1;
                $display("FAIL pix_rst_req low but the pixel clock is %0.0f Hz (mode %0d wants %0.0f) at %0t",
                         si.freq_hz, mode_rel, f_nom(mode_rel), $time);
            end
        end
    end

    // ------------------------------------------------------------ expected tables
    reg [7:0]  ea_reg [0:63];
    reg [7:0]  ea_val [0:63];
    reg [7:0]  es_reg [0:63];
    reg [7:0]  es_val [0:63];
    integer    na, ns;
    integer    vic_e;

    // PLL numbers of a mode, from the frequencies (AN619 section 3.2 / 4.1.2)
    integer pll_a, pll_b, ms_div, p1, p2, p3;
    task pll_numbers;
        input [2:0] m;
        real vco, fb;
        integer fl;
        begin
            case (m)
            3'd2, 3'd3: begin vco = 891.0e6; ms_div = 12; end
            3'd4, 3'd5: begin vco = 891.0e6; ms_div = 6; end
            default:    begin vco = 864.0e6; ms_div = 32; end
            endcase
            fb    = vco / 25.0e6;
            pll_a = $rtoi(fb);
            pll_b = $rtoi((fb - pll_a) * 524288.0);
            p3    = 524288;
            fl    = (128 * pll_b) / p3;
            p1    = 128 * pll_a + fl - 512;
            p2    = 128 * pll_b - p3 * fl;
        end
    endtask

    // PLLB and multisynth 1 for the audio clock, from the frequencies (AN619 section 3.2 / 4.1.2):
    // CLK1 = 12.288 MHz = VCO / 72, VCO = 25 MHz x (a + b/c).  c is the smallest denominator for
    // which b/c is exact, found by search, not taken from the RTL.
    integer pb_a, pb_b, pb_c, pb_p1, pb_p2, pb_p3, ms1_div, ms1_p1;
    task pllb_numbers;
        real vco, fb, fr, x;
        integer fl, c;
        begin
            ms1_div = 72;
            vco  = 12.288e6 * ms1_div;
            fb   = vco / 25.0e6;
            pb_a = $rtoi(fb);
            fr   = fb - pb_a;
            pb_c = 0;
            for (c = 1; c <= 4000 && pb_c == 0; c = c + 1) begin
                x = fr * c;
                if (x - $floor(x + 0.5) < 1.0e-6 && $floor(x + 0.5) - x < 1.0e-6) pb_c = c;
            end
            pb_b  = $rtoi(fr * pb_c + 0.5);
            pb_p3 = pb_c;
            fl    = (128 * pb_b) / pb_c;
            pb_p1 = 128 * pb_a + fl - 512;
            pb_p2 = 128 * pb_b - pb_c * fl;
            ms1_p1 = 128 * ms1_div - 512;
        end
    endtask

    task add_a; input [7:0] r; input [7:0] v; begin ea_reg[na] = r; ea_val[na] = v; na = na + 1; end endtask
    task add_s; input [7:0] r; input [7:0] v; begin es_reg[ns] = r; es_val[ns] = v; ns = ns + 1; end endtask

    task build_exp;
        input [2:0] m;
        input       wide;
        integer ms_p1;
        reg     a169;
        begin
            na = 0; ns = 0;
            pll_numbers(m);
            a169 = (m >= 3'd2) ? 1'b1 : wide;
            case (m)
            3'd1:    vic_e = wide ? 3 : 2;
            3'd2:    vic_e = 19;
            3'd3:    vic_e = 4;
            3'd4:    vic_e = 31;
            3'd5:    vic_e = 16;
            default: vic_e = wide ? 18 : 17;
            endcase
            // Si5351A
            add_s(8'd3, 8'hFF);
            add_s(8'd16, 8'h80); add_s(8'd17, 8'h80); add_s(8'd18, 8'h80); add_s(8'd19, 8'h80);
            add_s(8'd20, 8'h80); add_s(8'd21, 8'h80); add_s(8'd22, 8'h80); add_s(8'd23, 8'h80);
            add_s(8'd15, 8'h00);
            add_s(8'd26, (p3 >> 8) & 255);
            add_s(8'd27, p3 & 255);
            add_s(8'd28, (p1 >> 16) & 3);
            add_s(8'd29, (p1 >> 8) & 255);
            add_s(8'd30, p1 & 255);
            add_s(8'd31, (((p3 >> 16) & 15) << 4) | ((p2 >> 16) & 15));
            add_s(8'd32, (p2 >> 8) & 255);
            add_s(8'd33, p2 & 255);
            pllb_numbers;
            add_s(8'd34, (pb_p3 >> 8) & 255);
            add_s(8'd35, pb_p3 & 255);
            add_s(8'd36, (pb_p1 >> 16) & 3);
            add_s(8'd37, (pb_p1 >> 8) & 255);
            add_s(8'd38, pb_p1 & 255);
            add_s(8'd39, (((pb_p3 >> 16) & 15) << 4) | ((pb_p2 >> 16) & 15));
            add_s(8'd40, (pb_p2 >> 8) & 255);
            add_s(8'd41, pb_p2 & 255);
            ms_p1 = 128 * ms_div - 512;
            add_s(8'd42, 8'h00);
            add_s(8'd43, 8'h01);
            add_s(8'd44, (ms_p1 >> 16) & 3);
            add_s(8'd45, (ms_p1 >> 8) & 255);
            add_s(8'd46, ms_p1 & 255);
            add_s(8'd47, 8'h00);
            add_s(8'd48, 8'h00);
            add_s(8'd49, 8'h00);
            add_s(8'd50, 8'h00);                           // multisynth 1: P3 = 1, P2 = 0, R1 = 1
            add_s(8'd51, 8'h01);
            add_s(8'd52, (ms1_p1 >> 16) & 3);
            add_s(8'd53, (ms1_p1 >> 8) & 255);
            add_s(8'd54, ms1_p1 & 255);
            add_s(8'd55, 8'h00);
            add_s(8'd56, 8'h00);
            add_s(8'd57, 8'h00);
            add_s(8'd16, 8'h4F);
            // CLK1: on / integer / PLLB / not inverted / MS1 / 8 mA, or powered down
            add_s(8'd17, cfg_audio_adc ? 8'h6F : 8'h80);
            add_s(8'd149, 8'h00);
            add_s(8'd183, 8'h92);
            add_s(8'd187, 8'hD0);
            add_s(8'd177, 8'hAC);
            add_s(8'd3, cfg_audio_adc ? 8'hFC : 8'hFE);
            // ADV7513
            add_a(8'h41, 8'h50);
            add_a(8'h41, 8'h50);
            add_a(8'h41, 8'h10);
            add_a(8'h98, 8'h03); add_a(8'h9A, 8'hE0); add_a(8'h9C, 8'h30); add_a(8'h9D, 8'h61);
            add_a(8'hA2, 8'hA4); add_a(8'hA3, 8'hA4); add_a(8'hE0, 8'hD0); add_a(8'hF9, 8'h00);
            add_a(8'h15, 8'h20);
            add_a(8'h16, 8'h30);
            add_a(8'h17, a169 ? 8'h02 : 8'h00);
            add_a(8'h18, 8'h46);
            add_a(8'h3B, 8'hC0);
            add_a(8'h3C, vic_e);
            add_a(8'h55, 8'h02);
            add_a(8'h56, a169 ? 8'h20 : 8'h10);
            add_a(8'h57, 8'h08);
            add_a(8'hAF, cfg_dvi ? 8'h14 : 8'h16);
            add_a(8'h01, 8'h00); add_a(8'h02, 8'h18); add_a(8'h03, 8'h00);
            add_a(8'h0A, 8'h01); add_a(8'h0B, 8'h0E); add_a(8'h0C, 8'hBC);
            add_a(8'h14, 8'h02);
            add_a(8'h73, 8'h01);
            add_a(8'hBA, 8'h70);
        end
    endtask

    // compare the models' ordered write logs with the expected tables (from log index
    // a0 / s0), ignoring trim writes (Si registers 30..33 after the first run of 8 PLL registers)
    integer cmp_err;
    task compare_logs;
        input integer a0;
        input integer s0;
        input [255:0] tag;
        integer i;
        begin
            cmp_err = 0;
            if (adv.u_s.n_log - a0 !== na) begin
                cmp_err = cmp_err + 1;
                $display("FAIL %0s: ADV7513 got %0d register writes, expected %0d", tag, adv.u_s.n_log - a0, na);
            end
            for (i = 0; i < na && (a0 + i) < adv.u_s.n_log; i = i + 1)
                if (adv.u_s.log_reg[a0 + i] !== ea_reg[i] || adv.u_s.log_val[a0 + i] !== ea_val[i]) begin
                    cmp_err = cmp_err + 1;
                    $display("FAIL %0s: ADV7513 write %0d is 0x%02h=0x%02h, expected 0x%02h=0x%02h", tag, i,
                             adv.u_s.log_reg[a0 + i], adv.u_s.log_val[a0 + i], ea_reg[i], ea_val[i]);
                end
            if (si.u_s.n_log - s0 < ns) begin
                cmp_err = cmp_err + 1;
                $display("FAIL %0s: Si5351 got %0d register writes, expected at least %0d", tag, si.u_s.n_log - s0, ns);
            end
            for (i = 0; i < ns && (s0 + i) < si.u_s.n_log; i = i + 1)
                if (si.u_s.log_reg[s0 + i] !== es_reg[i] || si.u_s.log_val[s0 + i] !== es_val[i]) begin
                    cmp_err = cmp_err + 1;
                    $display("FAIL %0s: Si5351 write %0d is %0d=0x%02h, expected %0d=0x%02h", tag, i,
                             si.u_s.log_reg[s0 + i], si.u_s.log_val[s0 + i], es_reg[i], es_val[i]);
                end
        end
    endtask

    // ------------------------------------------------------------ helpers for tests
    // wait for a condition with a timeout (in ns); returns 1 on timeout
    reg to_flag;
    task wait_ready;
        input real timeout_ns;
        real tend;
        begin
            tend = $realtime + timeout_ns;
            to_flag = 1'b0;
            while (st_ready !== 1'b1 && !to_flag) begin
                #(20000.0);
                if ($realtime > tend) to_flag = 1'b1;
            end
        end
    endtask

    // pix_rst_req rising edges, with the number of Si5351 writes at that moment (a flag
    // change must raise pix_rst_req before any Si5351 register is touched)
    reg     pix_rise_seen;
    integer si_log_at_rise;
    initial begin pix_rise_seen = 1'b0; si_log_at_rise = 0; end
    always @(posedge pix_rst_req) begin pix_rise_seen = 1'b1; si_log_at_rise = si.u_s.n_log; end

    // wait for pix_rst_req to rise (clear pix_rise_seen before the change that should cause it);
    // returns to_flag = 1 on timeout
    task wait_pix_rise;
        input real timeout_ns;
        real tend;
        begin
            tend = $realtime + timeout_ns;
            to_flag = 1'b0;
            while (!pix_rise_seen && !to_flag) begin
                #(2000.0);
                if ($realtime > tend) to_flag = 1'b1;
            end
        end
    endtask

    task wait_pix_release;
        input real timeout_ns;
        real tend;
        begin
            tend = $realtime + timeout_ns;
            to_flag = 1'b0;
            while (pix_rst_req !== 1'b0 && !to_flag) begin
                #(20000.0);
                if ($realtime > tend) to_flag = 1'b1;
            end
        end
    endtask

    // statistics over output frames [n0, n1)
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

    // restart the time-base used for tick numbers (call when rst is released)
    task mark_t0;
        begin t0 = $realtime; end
    endtask

    // clear the models' logs and counters
    task clear_logs;
        begin
            adv.u_s.n_log = 0; si.u_s.n_log = 0;
            adv.viol = 0; si.viol = 0;
            si.n_trim_writes = 0;
            si.n_pll_resets = 0;
            si.n_pllb_resets = 0;
            mon.errors = 0;
            inv_fail = 0;
        end
    endtask
endmodule
