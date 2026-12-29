`timescale 1ns/1ps
// Testbench for lisa_capture.
//
// A behavioural beam generator produces line_stb / hcnt / vcnt / frame_stb /
// interlaced / cur_long / locked with the timing of beam_sync (everything changes
// at the clock edge where line_stb rises; hcnt is 0 in the cycle after line_stb).
// rgb_i and blank_i are functions of (frame number, vcnt, hcnt), so every pixel
// value says where it came from.  For every generator line the testbench works out,
// from the contract and the configuration, whether it must be captured, as which
// frame-store line and with which pixels, and compares the DUT's outputs with that.

module tb_lisa_capture;
    reg clk28 = 1'b0;
    reg rst   = 1'b1;
    always #17.62 clk28 = ~clk28;

    // ---------------------------------------------------------------- DUT pins
    reg         line_stb = 1'b0;
    reg  [10:0] hcnt = 11'd0;
    reg  [9:0]  vcnt = 10'd0;
    reg         frame_stb = 1'b0;
    reg         interlaced = 1'b0;
    reg         cur_long = 1'b0;
    reg         locked = 1'b1;
    reg  [10:0] cfg_h_start = 11'd360;
    reg  [10:0] cfg_h_width = 11'd1440;
    reg  [9:0]  cfg_v_start = 10'd26;
    reg  [9:0]  cfg_v_rows = 10'd288;
    reg         cfg_field_swap = 1'b0;
    reg         cfg_force_prog = 1'b0;
    integer     frame_no = 0;

    wire [23:0] rgb_i;
    wire        blank_i;

    wire        wr_line_stb, wr_px_stb, wr_line_end, st_interlaced;
    wire [9:0]  wr_line, st_rows;
    wire [23:0] wr_px;

    lisa_capture dut (
        .clk28(clk28), .rst(rst),
        .rgb_i(rgb_i), .blank_i(blank_i),
        .line_stb(line_stb), .hcnt(hcnt), .vcnt(vcnt), .frame_stb(frame_stb),
        .interlaced(interlaced), .cur_long(cur_long), .locked(locked),
        .cfg_h_start(cfg_h_start), .cfg_h_width(cfg_h_width),
        .cfg_v_start(cfg_v_start), .cfg_v_rows(cfg_v_rows),
        .cfg_field_swap(cfg_field_swap), .cfg_force_prog(cfg_force_prog),
        .wr_line_stb(wr_line_stb), .wr_line(wr_line), .wr_px_stb(wr_px_stb),
        .wr_px(wr_px), .wr_line_end(wr_line_end),
        .st_interlaced(st_interlaced), .st_rows(st_rows));

    // -------------------------------------------------------- pixel functions
    function [23:0] pix_fn;
        input integer fn;
        input [9:0]   v;
        input [10:0]  h;
        reg [31:0] x;
        begin
            x = (fn * 32'h9E3779B1) ^ (v * 32'h85EBCA6B) ^ (h * 32'hC2B2AE35);
            x = x ^ (x >> 15);
            x = x * 32'h2C1B3C6D;
            pix_fn = x[31:8] | 24'h000001;       // never 0, so "forced to black" shows
        end
    endfunction

    function blank_fn;
        input [10:0] h;
        begin
            blank_fn = (h[4:2] == 3'd5) | (h == 11'd45);
        end
    endfunction

    assign rgb_i   = pix_fn(frame_no, vcnt, hcnt);
    assign blank_i = blank_fn(hcnt);

    // ---------------------------------------------------------- beam generator
    // frame list: the generator cycles through these
    integer fl_lines [0:7];
    reg     fl_il    [0:7];
    reg     fl_long  [0:7];
    integer fl_n;
    integer fl_idx;

    integer g_len;                 // clk28 cycles per line
    integer g_cyc;
    integer g_line_idx;
    integer cur_lines;             // length of the frame in progress
    integer frames_started;
    integer stop_at;               // generator stops at the boundary after this many frames
    reg     run;
    reg     g_late;                // interlaced/cur_long change one cycle after frame_stb
    reg     late_il, late_long, late_pend;
    integer lock_mode;             // 0 always, 1 never, 2 every third line unlocked
    reg     glitch;                // disturb pins and settings in the middle of a frame

    // reference state, as the contract says it must be at each line
    reg         ref_il;
    reg         ref_fld;
    reg  [9:0]  ref_vs, ref_vr;
    reg         cfg_force_prog_save, cfg_swap_save;
    reg  [9:0]  cfg_vr_save;

    // expected-line queue
    localparam QN = 1024;
    reg [9:0]  q_line [0:QN-1];
    reg [9:0]  q_v    [0:QN-1];
    integer    q_fn   [0:QN-1];
    reg [10:0] q_hs   [0:QN-1];
    reg [10:0] q_w    [0:QN-1];
    reg        q_il   [0:QN-1];
    reg [9:0]  q_rows [0:QN-1];
    integer    qh, qt;
    integer    n_expected;

    integer nv, nfn, nidx;
    reg     nlock, new_frame;

    always @(posedge clk28) begin
        if (rst) begin
            line_stb  <= 1'b0;
            frame_stb <= 1'b0;
            hcnt      <= 11'd0;
            late_pend <= 1'b0;
        end else begin
            line_stb  <= 1'b0;
            frame_stb <= 1'b0;
            if (line_stb)             hcnt <= 11'd0;
            else if (hcnt != 11'h7FF) hcnt <= hcnt + 11'd1;
            if (late_pend) begin
                interlaced <= late_il;
                cur_long   <= late_long;
                late_pend  <= 1'b0;
            end

            if (run) begin
                if (g_cyc == g_len - 1) begin
                    g_cyc = 0;
                    new_frame = (g_line_idx == cur_lines - 1);
                    if (new_frame && frames_started == stop_at) begin
                        run = 1'b0;                       // stop at the frame boundary
                    end else begin
                        line_stb <= 1'b1;
                        if (new_frame) begin
                            nidx = fl_idx;
                            fl_idx = (fl_idx + 1) % fl_n;
                            g_line_idx = 0;
                            nv  = 0;
                            nfn = frame_no + 1;
                            cur_lines = fl_lines[nidx];
                            frames_started = frames_started + 1;
                            frame_stb <= 1'b1;
                            if (g_late) begin
                                late_il <= fl_il[nidx]; late_long <= fl_long[nidx]; late_pend <= 1'b1;
                            end else begin
                                interlaced <= fl_il[nidx];
                                cur_long   <= fl_long[nidx];
                            end
                            // what the contract says is latched for this frame
                            ref_il  = fl_il[nidx] & ~cfg_force_prog;
                            ref_fld = ~fl_long[nidx] ^ cfg_field_swap;
                            ref_vs  = cfg_v_start;
                            ref_vr  = cfg_v_rows;
                        end else begin
                            g_line_idx = g_line_idx + 1;
                            nv  = g_line_idx;
                            nfn = frame_no;
                        end
                        vcnt     <= nv;
                        frame_no <= nfn;
                        // locked for this line
                        case (lock_mode)
                            1:       nlock = 1'b0;
                            2:       nlock = ((g_line_idx % 3) != 1);
                            default: nlock = 1'b1;
                        endcase
                        locked <= nlock;
                        // expected capture
                        if (nlock && nv >= ref_vs && nv < ref_vs + ref_vr && cfg_h_width != 0) begin
                            q_line[qt % QN] = {nv[8:0] - ref_vs[8:0], ref_il & ref_fld};
                            q_v[qt % QN]    = nv;
                            q_fn[qt % QN]   = nfn;
                            q_hs[qt % QN]   = cfg_h_start;
                            q_w[qt % QN]    = cfg_h_width;
                            q_il[qt % QN]   = ref_il;
                            q_rows[qt % QN] = ref_vr;
                            qt = qt + 1;
                            n_expected = n_expected + 1;
                        end
                        // disturbances in the middle of a frame; each input is
                        // flipped on its own for a while and restored before the
                        // end of the frame, so that a signal used live instead of
                        // latched cannot cancel against another one
                        if (glitch) begin
                            if (g_line_idx == 4) cur_long <= ~cur_long;
                            if (g_line_idx == 6) begin
                                interlaced <= ~interlaced;
                                cfg_v_rows <= cfg_v_rows + 10'd2;
                                cfg_v_start <= cfg_v_start + 10'd1;
                            end
                            if (g_line_idx == 8) begin
                                cfg_field_swap <= ~cfg_field_swap;
                                cfg_force_prog <= ~cfg_force_prog;
                            end
                            if (g_line_idx == 10) begin
                                cur_long   <= ~cur_long;
                                interlaced <= ~interlaced;
                            end
                            if (g_line_idx == 12) begin
                                cfg_field_swap <= ~cfg_field_swap;
                                cfg_force_prog <= ~cfg_force_prog;
                                cfg_v_rows <= cfg_v_rows - 10'd2;
                                cfg_v_start <= cfg_v_start - 10'd1;
                            end
                        end
                    end
                end else begin
                    g_cyc = g_cyc + 1;
                end
            end
        end
    end

    // ---------------------------------------------------------------- monitor
    integer fails = 0;
    reg     abort_ok;              // line length shorter than the window: only count pixels
    integer i;
    integer errs;                  // errors in the scenario
    integer lines_seen, px_seen;
    integer cyc_n;
    integer last_end_cyc;
    reg     open;
    integer px_idx;
    integer cur_q;
    integer min_gap;
    integer seen_line [0:1023];
    integer total_dup;

    task err;
        input [8*60-1:0] msg;
        begin
            errs = errs + 1;
            if (errs <= 8) $display("  mismatch at %0t ns: %0s", $realtime, msg);
        end
    endtask

    reg [23:0] exp_px;
    always @(posedge clk28) begin
        cyc_n = cyc_n + 1;
        if (!rst) begin
            if (wr_line_stb) begin
                if (open) err("wr_line_stb inside an open line");
                if (qh == qt) begin
                    err("line written that must not be captured");
                    cur_q = -1;
                end else begin
                    cur_q = qh % QN;
                    qh = qh + 1;
                    if (wr_line !== q_line[cur_q]) begin
                        err("wrong frame-store line number");
                        if (errs <= 8) $display("    got %0d want %0d (vcnt %0d)", wr_line, q_line[cur_q], q_v[cur_q]);
                    end
                    if (hcnt !== q_hs[cur_q] + 11'd1) err("wr_line_stb not at hcnt = h_start + 1");
                    if (st_interlaced !== q_il[cur_q]) err("st_interlaced wrong");
                    if (st_rows !== q_rows[cur_q]) err("st_rows wrong");
                    if (wr_line < 1024) seen_line[wr_line] = seen_line[wr_line] + 1;
                end
                if (last_end_cyc >= 0 && (cyc_n - last_end_cyc) < min_gap) min_gap = cyc_n - last_end_cyc;
                open = 1'b1;
                px_idx = 0;
                lines_seen = lines_seen + 1;
            end
            if (wr_px_stb) begin
                if (!open) err("pixel outside a line");
                else if (cur_q >= 0) begin
                    exp_px = blank_fn(q_hs[cur_q] + px_idx) ? 24'd0 :
                             pix_fn(q_fn[cur_q], q_v[cur_q], q_hs[cur_q] + px_idx);
                    if (wr_px !== exp_px) begin
                        err("pixel value wrong");
                        if (errs <= 8) $display("    px %0d got %h want %h", px_idx, wr_px, exp_px);
                    end
                end
                px_idx = px_idx + 1;
                px_seen = px_seen + 1;
            end
            if (wr_line_end) begin
                if (!open) err("wr_line_end without a line");
                else begin
                    if (cur_q >= 0 && !abort_ok && px_idx != q_w[cur_q]) begin
                        err("wrong number of pixels");
                        if (errs <= 8) $display("    got %0d want %0d", px_idx, q_w[cur_q]);
                    end
                    last_end_cyc = cyc_n;
                    open = 1'b0;
                end
            end
        end
    end

    // ------------------------------------------------------------- scenarios
    task result;
        input ok;
        input [8*44-1:0] name;
        begin
            if (ok) $display("PASS: %0s", name);
            else begin
                $display("FAIL: %0s", name);
                fails = fails + 1;
                if ($test$plusargs("abort")) begin
                    $display("TESTS FAILED (abort): %0d", fails);
                    $finish;
                end
            end
        end
    endtask

    task frame_list;               // one entry
        input integer idx;
        input integer lines;
        input         il;
        input         lng;
        begin
            fl_lines[idx] = lines;
            fl_il[idx]    = il;
            fl_long[idx]  = lng;
        end
    endtask

    task start_run;
        input integer len;
        input integer nframes;
        begin
            g_len = len;
            errs = 0; lines_seen = 0; px_seen = 0; n_expected = 0;
            qh = 0; qt = 0; open = 1'b0; cur_q = -1;
            last_end_cyc = -1; min_gap = 1000000;
            for (i = 0; i < 1024; i = i + 1) seen_line[i] = 0;
            fl_idx = 0;
            cur_lines = 1;
            g_line_idx = 0;                  // line 0 of a 1-line frame: next edge starts a frame
            g_cyc = len - 1;
            frames_started = 0;
            stop_at = nframes;
            @(posedge clk28);
            run = 1'b1;
            while (run) @(posedge clk28);
            repeat (len + 200) @(posedge clk28);   // let the last line finish
        end
    endtask

    task finish_check;
        input [8*44-1:0] name;
        begin
            if (qh != qt) err("expected line(s) never written");
            if (lines_seen != n_expected) err("line count differs");
            result(errs == 0, name);
        end
    endtask

    task cfg_set;
        input [10:0] hs; input [10:0] hw; input [9:0] vs; input [9:0] vr;
        input swap; input fprog;
        begin
            cfg_h_start = hs; cfg_h_width = hw; cfg_v_start = vs; cfg_v_rows = vr;
            cfg_field_swap = swap; cfg_force_prog = fprog;
        end
    endtask

    initial begin
        run = 1'b0; g_late = 1'b0; lock_mode = 0; glitch = 1'b0; abort_ok = 1'b0;
        fl_n = 1; late_pend = 1'b0; late_il = 1'b0; late_long = 1'b0;
        ref_il = 1'b0; ref_fld = 1'b0; ref_vs = 10'd0; ref_vr = 10'd0;
        qh = 0; qt = 0; n_expected = 0; cyc_n = 0; open = 1'b0; cur_q = -1; errs = 0;
        lines_seen = 0; px_seen = 0; last_end_cyc = -1; min_gap = 1000000;
        for (i = 0; i < 1024; i = i + 1) seen_line[i] = 0;
        repeat (6) @(posedge clk28);
        rst <= 1'b0;
        repeat (4) @(posedge clk28);

        // ---- 1. window position and size, non-interlaced
        frame_list(0, 24, 1'b0, 1'b0); fl_n = 1;
        cfg_set(40, 100, 3, 8, 1'b0, 1'b0);
        start_run(300, 3);
        finish_check("capture_window_non_interlaced");
        result(lines_seen == 24 && px_seen == 24 * 100, "capture_window_counts");
        result(min_gap >= 64, "capture_end_to_start_gap_64");

        // ---- 2. window edges
        cfg_set(0, 1, 0, 1, 1'b0, 1'b0);
        start_run(300, 2);
        finish_check("capture_window_h0_w1_v0_r1");
        cfg_set(1, 2, 23, 1, 1'b0, 1'b0);          // last line of a 24-line frame
        start_run(300, 2);
        finish_check("capture_window_last_line_of_frame");
        cfg_set(64, 1536, 1, 3, 1'b0, 1'b0);       // widest window on a PAL-length line
        frame_list(0, 6, 1'b0, 1'b0);
        start_run(1816, 2);
        finish_check("capture_window_1536_wide");
        result(px_seen == 6 * 1536, "capture_1536_pixel_count");
        frame_list(0, 24, 1'b0, 1'b0);

        // ---- 3. blanking forced to black (every scenario checks it; make it explicit)
        cfg_set(40, 100, 3, 8, 1'b0, 1'b0);
        start_run(300, 1);
        begin : blank_check
            integer nb;
            nb = 0;
            for (i = 0; i < 100; i = i + 1) if (blank_fn(40 + i)) nb = nb + 1;
            result(nb > 5 && errs == 0 && qh == qt && lines_seen == n_expected, "capture_blank_forced_black");
        end

        // ---- 4. interlaced, both field orders
        frame_list(0, 25, 1'b1, 1'b1);      // long frame
        frame_list(1, 24, 1'b1, 1'b0);      // short frame
        fl_n = 2;
        cfg_set(40, 100, 3, 8, 1'b0, 1'b0);
        start_run(300, 4);
        finish_check("capture_interlaced_long_first");
        begin : check_fields
            reg f0_even, f1_odd;
            f0_even = 1'b1; f1_odd = 1'b1;
            for (i = 0; i < 16; i = i + 2) begin
                if (seen_line[i]   != 2) f0_even = 1'b0;      // 2 long frames
                if (seen_line[i+1] != 2) f1_odd  = 1'b0;      // 2 short frames
            end
            result(f0_even && f1_odd, "capture_interlaced_lines_0_15_each_twice");
        end
        cfg_set(40, 100, 3, 8, 1'b1, 1'b0);            // swapped
        start_run(300, 4);
        finish_check("capture_interlaced_field_swap");
        cfg_set(40, 100, 3, 8, 1'b0, 1'b1);            // forced progressive
        start_run(300, 4);
        finish_check("capture_force_prog");
        begin : check_prog
            reg ev;
            ev = 1'b1;
            for (i = 0; i < 16; i = i + 1) begin
                if (i % 2 == 0 && seen_line[i] != 4) ev = 1'b0;
                if (i % 2 == 1 && seen_line[i] != 0) ev = 1'b0;
            end
            result(ev, "capture_force_prog_even_lines_only");
        end

        // ---- 4b. zero width writes nothing
        cfg_set(40, 0, 3, 8, 1'b0, 1'b0);
        start_run(300, 3);
        result(lines_seen == 0 && px_seen == 0 && errs == 0, "capture_zero_width_writes_nothing");

        // ---- 5. nothing written while locked is low
        cfg_set(40, 100, 3, 8, 1'b0, 1'b0);
        lock_mode = 1;
        start_run(300, 3);
        result(lines_seen == 0 && px_seen == 0 && errs == 0, "capture_nothing_when_unlocked");
        lock_mode = 2;
        start_run(300, 3);
        finish_check("capture_locked_on_and_off_per_line");
        result(lines_seen > 0 && lines_seen < 24, "capture_locked_some_lines_skipped");
        lock_mode = 0;

        // ---- 6. interlace state is latched at frame_stb
        glitch = 1'b1;
        cfg_set(40, 100, 3, 8, 1'b0, 1'b0);
        start_run(300, 4);
        finish_check("capture_state_latched_at_frame_stb");
        glitch = 1'b0;
        cfg_set(40, 100, 3, 8, 1'b0, 1'b0);

        // ---- 7. flags that change one cycle after frame_stb
        g_late = 1'b1;
        start_run(300, 4);
        finish_check("capture_flags_one_cycle_late");
        g_late = 1'b0;

        // ---- 8. window longer than the line: closed early, protocol intact
        abort_ok = 1'b1;
        frame_list(0, 24, 1'b0, 1'b0); fl_n = 1;
        cfg_set(40, 200, 3, 8, 1'b0, 1'b0);
        start_run(150, 2);
        result(lines_seen == 16 && errs == 0 && !open, "capture_line_closed_when_window_overruns");
        abort_ok = 1'b0;

        // ---- 9. a full PAL frame pair with the default window
        frame_list(0, 313, 1'b1, 1'b1);
        frame_list(1, 312, 1'b1, 1'b0);
        fl_n = 2;
        cfg_set(360, 1440, 26, 288, 1'b0, 1'b0);
        start_run(1816, 2);
        finish_check("capture_pal_frame_pair_pixels");
        // The default window (26 + 288 = 314) reaches past the end of a 313-line
        // frame and a 312-line frame: the long frame gives 287 rows, the short one
        // 286, so frame-store lines 0..572 are written once each.
        begin : check_cover
            reg all1;
            all1 = 1'b1;
            for (i = 0; i < 573; i = i + 1) if (seen_line[i] != 1) all1 = 1'b0;
            for (i = 573; i < 1024; i = i + 1) if (seen_line[i] != 0) all1 = 1'b0;
            result(all1 && lines_seen == 573 && px_seen == 573 * 1440, "capture_pal_lines_0_572_once_each");
        end

        if (fails == 0) $display("ALL TESTS PASSED (tb_lisa_capture)");
        else            $display("TESTS FAILED: %0d (tb_lisa_capture)", fails);
        $finish;
    end

    initial begin
        #(900_000_000.0);
        $display("FAIL: tb_lisa_capture timeout");
        $finish;
    end
endmodule
