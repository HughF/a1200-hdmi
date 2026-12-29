`timescale 1ns/1ps
// End-to-end test of framestore + sdram_ctrl against sdram_model, with three
// unrelated clocks (clk28 and clk_pix get random edge jitter, so their edges slide
// against clk_mem and against each other).
//
// Compile-time options (see the Makefile):
//   PMEM       clk_mem period in ns            (default 8.81 = 113.5 MHz)
//   CLKHZ      the same as the CLK_HZ parameter (default 113_500_000)
//   PPIX       clk_pix period in ns            (default 6.734 = 148.5 MHz)
//   WRBUFS     1 or 2 write line buffers       (default 2)
//   SIM_META   metastability injection in sync2
//   CASE_NAME  label printed in the summary
// Run-time options: +fast shorter streams, +abort stop at the first FAIL,
// +maxms=N give up after N ms of simulated time (default 120; a full run needs 12).
//
// Pattern: the value of pixel x of frame-store line L written with generation g is
// pat(g, L, x), a hash of all three, so any addressing slip shows.

`ifndef P28
 `define P28 35.24
`endif
`ifndef PMEM
 `define PMEM 8.81
`endif
`ifndef CLKHZ
 `define CLKHZ 113_500_000
`endif
`ifndef PPIX
 `define PPIX 6.734
`endif
`ifndef WRBUFS
 `define WRBUFS 2
`endif
`ifndef CASE_NAME
 `define CASE_NAME "default"
`endif

module tb_framestore;
    // ---------------------------------------------------------------- clocks
    reg clk28 = 1'b0, clk_mem = 1'b0, clk_pix = 1'b0;
    reg rst = 1'b1;
    integer seed28 = 7, seedp = 11;
    always begin
        #(`P28 / 2.0 + (($random(seed28) % 150) * 0.001)) clk28 = ~clk28;
    end
    always begin
        #(`PMEM / 2.0) clk_mem = ~clk_mem;
    end
    always begin
        #(`PPIX / 2.0 + (($random(seedp) % 100) * 0.001)) clk_pix = ~clk_pix;
    end

    // ---------------------------------------------------------------- DUT pins
    reg         wr_line_stb = 1'b0;
    reg  [9:0]  wr_line = 10'd0;
    reg         wr_px_stb = 1'b0;
    reg  [23:0] wr_px = 24'd0;
    reg         wr_line_end = 1'b0;
    wire        wr_overrun;
    reg         rd_req = 1'b0;
    reg  [9:0]  rd_line = 10'd0;
    reg         rd_bank = 1'b0;
    wire        rd_ack;
    reg         rd_sel = 1'b0;
    reg  [10:0] rd_addr = 11'd0;
    wire [23:0] rd_data;
    reg  [10:0] cfg_line_words = 11'd720;

    wire        sd_cke, sd_cs_n, sd_ras_n, sd_cas_n, sd_we_n, sd_dq_oe, sd_ready;
    wire [1:0]  sd_ba;
    wire [10:0] sd_a;
    wire [3:0]  sd_dqm;
    wire [31:0] sd_dq_o;
    wire [31:0] sd_dq;
    assign sd_dq = sd_dq_oe ? sd_dq_o : 32'bz;

    framestore #(.CLK_HZ(`CLKHZ), .WR_BUFS(`WRBUFS)) dut (
        .rd_rst(1'b0),
        .clk28(clk28), .clk_mem(clk_mem), .clk_pix(clk_pix), .rst(rst),
        .wr_line_stb(wr_line_stb), .wr_line(wr_line), .wr_px_stb(wr_px_stb),
        .wr_px(wr_px), .wr_line_end(wr_line_end), .wr_overrun(wr_overrun),
        .rd_req(rd_req), .rd_line(rd_line), .rd_bank(rd_bank), .rd_ack(rd_ack),
        .rd_sel(rd_sel), .rd_addr(rd_addr), .rd_data(rd_data),
        .cfg_line_words(cfg_line_words),
        .sd_cke(sd_cke), .sd_cs_n(sd_cs_n), .sd_ras_n(sd_ras_n), .sd_cas_n(sd_cas_n),
        .sd_we_n(sd_we_n), .sd_ba(sd_ba), .sd_a(sd_a), .sd_dqm(sd_dqm),
        .sd_dq_o(sd_dq_o), .sd_dq_oe(sd_dq_oe), .sd_dq_i(sd_dq), .sd_ready(sd_ready));

    sdram_model #(.VERBOSE(1)) mdl (
        .clk(clk_mem), .cke(sd_cke), .cs_n(sd_cs_n), .ras_n(sd_ras_n),
        .cas_n(sd_cas_n), .we_n(sd_we_n), .ba(sd_ba), .a(sd_a), .dqm(sd_dqm),
        .dq(sd_dq));

    // white-box check: the pulse that becomes rd_ack must not appear while the read
    // RAM is still being written (the crossing latency alone would hide such a bug)
    real    t_ready = 0.0;
    always @(posedge sd_ready) t_ready = $realtime;
    integer early_done = 0;
    // white-box check: a pixel is never written into a write buffer that still holds
    // a line waiting for the SDRAM (an overrun line must be dropped, not stored)
    integer ram_wr_full = 0;
    always @(posedge clk28)
        if (dut.wbuf_we_w && (dut.cur_full_w || !dut.e_open_w))
            ram_wr_full = ram_wr_full + 1;
    always @(posedge clk_mem)
        if (dut.rd_done_m && (dut.rb_we_m || dut.u_ctrl.cap_dly != 4'd0))
            early_done = early_done + 1;

    // ---------------------------------------------------------------- bookkeeping
    integer fails = 0;
    reg     abort_on_fail;
    reg     fast;

    task result;
        input ok;
        input [8*56-1:0] name;
        begin
            if (ok) $display("PASS: %0s", name);
            else begin
                $display("FAIL: %0s", name);
                fails = fails + 1;
                if (abort_on_fail) begin
                    $display("TESTS FAILED (abort): %0d", fails);
                    $finish;
                end
            end
        end
    endtask

    function [23:0] pat;
        input [7:0]  gen;
        input [9:0]  line;
        input [10:0] x;
        reg [31:0] h;
        begin
            h = (gen * 32'h9E3779B1) ^ ({line, x} * 32'h85EBCA6B);
            h = h ^ (h >> 15);
            h = h * 32'h2C1B3C6D;
            h = h ^ (h >> 12);
            pat = h[23:0];
        end
    endfunction

    // what the frame store should hold: current record and (if a shorter line was
    // written over a longer one) the part of the previous record above the new width
    reg [7:0]  lgen [0:1023];
    integer    lw   [0:1023];
    reg [7:0]  pgen [0:1023];
    integer    pw   [0:1023];

    function integer known;      // 1 = expected value defined for (line, x)
        input [9:0]  line;
        input [10:0] x;
        begin
            known = (x < lw[line]) || (x < pw[line]);
        end
    endfunction
    function [23:0] expv;
        input [9:0]  line;
        input [10:0] x;
        begin
            expv = (x < lw[line]) ? pat(lgen[line], line, x) : pat(pgen[line], line, x);
        end
    endfunction

    // number of lines the SDRAM side has finished writing
    integer n_wr_done = 0;
    always @(posedge clk_mem) if (dut.u_ctrl.wr_done) n_wr_done = n_wr_done + 1;
    integer n_accepted = 0;        // lines the testbench has seen accepted by the write side
    integer n_wr_acts = 0;         // ACTIVATE commands of write pages
    always @(posedge clk_mem)
        if (dut.u_ctrl.st == dut.u_ctrl.S_ACT && dut.u_ctrl.pg_wr && dut.u_ctrl.gate_act)
            n_wr_acts = n_wr_acts + 1;

    // ---------------------------------------------------------------- write BFM
    reg last_dropped;
    reg serial_writes;   // 1: wait for the previous line to be in the SDRAM before starting one
    integer c28 = 0;
    always @(posedge clk28) c28 = c28 + 1;
    task put_line;       // style bit0: pixel 0 in the cycle of wr_line_stb; bit1: gaps;
                         // bit2: return right after wr_line_end instead of 70 cycles later;
                         // bit3: wr_line_end in the cycle after the last pixel (as lisa_capture does)
        input [9:0]  line;
        input integer n;
        input [7:0]  gen;
        input integer style;
        integer j;
        begin
            if (serial_writes) wait_written;
            @(posedge clk28);
            wr_line_stb <= 1'b1;
            wr_line     <= line;
            j = 0;
            if (style & 1) begin
                wr_px_stb <= 1'b1;
                wr_px     <= pat(gen, line, 0);
                j = 1;
            end
            @(posedge clk28);
            last_dropped = dut.cur_full_w;     // what the DUT sees at this edge
            wr_line_stb <= 1'b0;
            wr_px_stb   <= 1'b0;
            while (j < n) begin
                wr_px_stb <= 1'b1;
                wr_px     <= pat(gen, line, j);
                j = j + 1;
                @(posedge clk28);
                if ((style & 2) && (j % 7 == 0)) begin
                    wr_px_stb <= 1'b0;
                    @(posedge clk28);
                end
            end
            wr_px_stb <= 1'b0;
            if (!(style & 8)) @(posedge clk28);
            wr_line_end <= 1'b1;
            @(posedge clk28);
            wr_line_end <= 1'b0;
            if (!last_dropped) begin
                if (n < lw[line]) begin
                    pgen[line] = lgen[line];
                    pw[line]   = lw[line];
                end else begin
                    pw[line]   = 0;
                end
                lgen[line] = gen;
                lw[line]   = n;
                n_accepted = n_accepted + 1;
            end
            if (!(style & 4))
                repeat (70) @(posedge clk28);    // >= 64 clk28 between line end and next start
        end
    endtask

    task wait_written;       // all accepted lines are in the SDRAM
        begin
            while (n_wr_done < n_accepted) @(posedge clk_mem);
            repeat (40) @(posedge clk_mem);
        end
    endtask

    // ---------------------------------------------------------------- read BFM
    real    t_req;
    real    lat_last;
    real    lat_max = 0.0;
    integer lat_n = 0;
    real    lat_max_1536 = 0.0;
    integer ack_timeout;

    task fill;               // request and wait for the ack; imm = request in the first cycle
        input [9:0] line;
        input       bank;
        input       imm;
        begin
            if (!imm) @(posedge clk_pix);
            rd_req  <= 1'b1;
            rd_line <= line;
            rd_bank <= bank;
            @(posedge clk_pix);
            t_req = $realtime;                 // the edge at which the DUT samples rd_req
            rd_req <= 1'b0;
            ack_timeout = 0;
            while (!rd_ack && ack_timeout < 200000) begin
                @(posedge clk_pix);
                ack_timeout = ack_timeout + 1;
            end
            lat_last = $realtime - t_req;
            if (ack_timeout >= 200000) begin
                $display("  rd_ack never came (line %0d)", line);
                lat_last = 1.0e9;
            end
            lat_n = lat_n + 1;
            if (lat_last > lat_max) lat_max = lat_last;
            if (cfg_line_words == 11'd1536 && lat_last > lat_max_1536) lat_max_1536 = lat_last;
        end
    endtask

    integer ro_bad;
    task readout_range;      // read addresses a0 .. a1-1 of a bank and compare with the expected line
        input       bank;
        input [9:0] line;
        input integer a0;
        input integer a1;
        integer j;
        reg [23:0] e;
        begin
            ro_bad = 0;
            for (j = a0; j < a1 + 2; j = j + 1) begin
                @(posedge clk_pix);
                if (j >= a0 + 2) begin
                    if (known(line, j - 2)) begin
                        e = expv(line, j - 2);
                        if (rd_data !== e) begin
                            ro_bad = ro_bad + 1;
                            if (ro_bad <= 4)
                                $display("  line %0d x %0d: got %h want %h", line, j - 2, rd_data, e);
                        end
                    end
                end
                if (j < a1) begin
                    rd_sel  <= bank;
                    rd_addr <= j;
                end
            end
        end
    endtask
    task readout;            // read n pixels of a bank
        input       bank;
        input [9:0] line;
        input integer n;
        begin
            readout_range(bank, line, 0, n);
        end
    endtask

    // fill + readout in one go
    integer total_bad;
    task fetch_check;        // fill, look at the last words first (right after rd_ack), then everything
        input [9:0] line;
        input       bank;
        input integer n;
        integer b1;
        begin
            fill(line, bank, 1'b0);
            readout_range(bank, line, (n > 8) ? n - 8 : 0, n);
            b1 = ro_bad;
            readout(bank, line, n);
            total_bad = b1 + ro_bad;
        end
    endtask

    // background read-out worker (so a bank can be read while the other one fills)
    reg         ro_go = 1'b0;
    reg         ro_busy = 1'b0;
    reg         ro_bank_r;
    reg  [9:0]  ro_line_r;
    integer     ro_n_r;
    integer     ro_bad_sum = 0;
    always begin
        wait (ro_go);
        ro_busy = 1'b1;
        ro_go = 1'b0;
        readout(ro_bank_r, ro_line_r, ro_n_r);
        ro_bad_sum = ro_bad_sum + ro_bad;
        ro_busy = 1'b0;
    end
    task start_readout;
        input       bank;
        input [9:0] line;
        input integer n;
        begin
            ro_bank_r = bank; ro_line_r = line; ro_n_r = n;
            ro_busy = 1'b1;                   // set before the worker wakes up
            ro_go = 1'b1;
            @(posedge clk_pix);
        end
    endtask
    task wait_readout;
        begin
            while (ro_busy) @(posedge clk_pix);
        end
    endtask

    // ---------------------------------------------------------------- tests
    integer i, k, w, nw;
    integer widths [0:11];
    integer bad;
    integer lines_n;
    integer width_s;
    integer next_new, bank_s, seq_i, old_l;
    reg [9:0] lsel;
    reg ok;
    integer base_l, period;
    integer t0c;
    reg     stream_wr_done;
    integer dropped_cnt;

    // -- streaming writer: lines base..base+n-1 at a fixed line period (clk28 cycles)
    task stream_writer;
        input integer base;
        input integer n;
        input integer width;
        input integer per;
        input [7:0]   gen;
        integer ln;
        integer t0;
        begin
            for (ln = 0; ln < n; ln = ln + 1) begin
                t0 = c28;
                put_line(base + ln, width, gen, (ln % 3 == 1) ? 3 : ((ln % 3 == 2) ? 1 : 8));
                while (c28 < t0 + per) @(posedge clk28);
            end
        end
    endtask

    // -- run a stream test: writer in parallel with a reader that fetches finished
    //    lines (and sometimes older ones) alternately into the two banks, reading
    //    one bank out while the other fills
    task stream_test;
        input integer base;
        input integer n;
        input integer width;
        input integer per;
        input [7:0]   gen;
        reg     is_new;
        begin
            cfg_line_words = width;
            ro_bad_sum = 0;
            fork
                stream_writer(base, n, width, per, gen);
                begin
                    next_new = 0; bank_s = 0; seq_i = 0;
                    while (next_new < n) begin
                        if (seq_i % 4 == 3 && next_new > 2) begin
                            lsel = base + ((seq_i * 7) % next_new);       // an older, finished line
                            is_new = 1'b0;
                        end else begin
                            while (!line_done(base + next_new)) @(posedge clk_pix);
                            lsel = base + next_new;
                            is_new = 1'b1;
                        end
                        fill(lsel, bank_s[0], 1'b0);                      // while the other bank is read out
                        wait_readout;
                        start_readout(bank_s[0], lsel, width);
                        if (is_new) next_new = next_new + 1;
                        bank_s = bank_s + 1;
                        seq_i = seq_i + 1;
                    end
                    wait_readout;
                end
            join
            bad = ro_bad_sum;
        end
    endtask

    // a line counts as complete in the SDRAM once n_wr_done passed its sequence number
    integer done_seq [0:1023];
    function line_done;
        input integer line;
        begin
            line_done = (done_seq[line] >= 0) && (n_wr_done >= done_seq[line]);
        end
    endfunction

    initial begin
        serial_writes = 1'b1;
        abort_on_fail = $test$plusargs("abort");
        fast          = $test$plusargs("fast");
        for (i = 0; i < 1024; i = i + 1) begin
            lgen[i] = 8'd0; lw[i] = 0; pgen[i] = 8'd0; pw[i] = 0; done_seq[i] = -1;
        end
        widths[0] = 1;    widths[1] = 2;    widths[2] = 3;    widths[3] = 255;
        widths[4] = 256;  widths[5] = 257;  widths[6] = 511;  widths[7] = 512;
        widths[8] = 513;  widths[9] = 1000; widths[10] = 1535; widths[11] = 1536;

        $display("framestore test, case %0s: clk28 %0.3f ns, clk_mem %0.3f ns, clk_pix %0.3f ns, WR_BUFS %0d",
                 `CASE_NAME, `P28, `PMEM, `PPIX, `WRBUFS);

        repeat (12) @(posedge clk28);
        rst <= 1'b0;
        // a line that arrives while the SDRAM is still being initialised is kept
        repeat (8) @(posedge clk28);
        cfg_line_words = 300;
        put_line(7, 300, 8'd5, 8);
        // ---------------------------------------------------- 1. start-up
        begin : t_init
            integer tw;
            tw = 0;
            while (!sd_ready && tw < 60000) begin @(posedge clk_mem); tw = tw + 1; end
            result(sd_ready, "fs_init_sd_ready");
            result(mdl.err_total == 0, "fs_init_sequence_accepted_by_model");
        end
        repeat (200) @(posedge clk_mem);
        wait_written;
        fetch_check(7, 1'b1, 300);
        result(total_bad == 0, "fs_line_written_before_sd_ready_is_kept");

        // ---------------------------------------------------- 2. basic, both banks
        cfg_line_words = 720;
        put_line(0, 720, 8'd1, 0);
        put_line(1, 720, 8'd1, 3);
        wait_written;
        fetch_check(0, 1'b0, 720);
        result(total_bad == 0, "fs_basic_720_line0_bank0");
        fetch_check(1, 1'b1, 720);
        result(total_bad == 0, "fs_basic_720_line1_bank1");
        // both banks keep their lines when the other is filled again
        fill(0, 1'b0, 1'b0);
        fill(1, 1'b1, 1'b0);
        readout(1'b0, 10'd0, 720); bad = ro_bad;
        readout(1'b1, 10'd1, 720); bad = bad + ro_bad;
        result(bad == 0, "fs_two_banks_hold_different_lines");
        // refill bank 0 with line 1, bank 1 must stay line 1; and swap
        fill(1, 1'b0, 1'b0);
        readout(1'b0, 10'd1, 720); bad = ro_bad;
        fill(0, 1'b1, 1'b0);
        readout(1'b1, 10'd0, 720); bad = bad + ro_bad;
        readout(1'b0, 10'd1, 720); bad = bad + ro_bad;
        result(bad == 0, "fs_banks_independent_after_refill");

        // ---------------------------------------------------- 3. widths around page edges
        bad = 0;
        for (w = 0; w < 12; w = w + 1) begin
            cfg_line_words = widths[w];
            put_line(100 + w, widths[w], 8'd2 + w, w % 4);
            wait_written;
            fetch_check(100 + w, w % 2, widths[w]);
            if (total_bad != 0) begin
                bad = bad + 1;
                $display("  width %0d failed", widths[w]);
            end
        end
        result(bad == 0, "fs_widths_1_2_3_255_256_257_511_512_513_1000_1535_1536");

        // ---------------------------------------------------- 4. a short line must not touch words beyond it
        cfg_line_words = 1536;
        put_line(200, 1536, 8'd40, 0);
        wait_written;
        cfg_line_words = 300;
        put_line(200, 300, 8'd41, 0);
        wait_written;
        cfg_line_words = 1536;                   // read all of it
        fetch_check(200, 1'b0, 1536);
        result(total_bad == 0, "fs_short_write_leaves_words_beyond_width");
        cfg_line_words = 1536;
        put_line(201, 1536, 8'd42, 0);
        wait_written;
        cfg_line_words = 256;
        put_line(201, 256, 8'd43, 0);            // exactly one page over a longer line
        wait_written;
        cfg_line_words = 1536;
        fetch_check(201, 1'b1, 1536);
        result(total_bad == 0, "fs_one_page_write_leaves_following_pages");

        // ---------------------------------------------------- 5. word address mapping
        begin : t_map
            integer x;
            integer badm;
            reg [31:0] mv;
            cfg_line_words = 1536;
            put_line(5, 1536, 8'd9, 0);
            wait_written;
            badm = 0;
            for (x = 0; x < 1536; x = x + 1) begin
                mv = mdl.peek(x[9:8], {10'd5, x[10]} , x[7:0]);
                if (mv !== {8'h00, pat(8'd9, 10'd5, x)}) badm = badm + 1;
            end
            result(badm == 0, "fs_word_address_bank_row_column_mapping");
        end

        // ---------------------------------------------------- 6. highest line numbers
        cfg_line_words = 1536;
        put_line(591, 1536, 8'd11, 0);
        put_line(590, 1536, 8'd12, 0);
        put_line(1023, 720, 8'd13, 0);
        wait_written;
        cfg_line_words = 1536;
        fetch_check(591, 1'b0, 1536);
        result(total_bad == 0, "fs_line_591_1536_pixels");
        fetch_check(590, 1'b1, 1536);
        result(total_bad == 0, "fs_line_590_1536_pixels");
        cfg_line_words = 720;
        fetch_check(1023, 1'b0, 720);
        result(total_bad == 0, "fs_line_1023_720_pixels");

        // ---------------------------------------------------- 7. back-to-back requests
        begin : t_b2b
            integer r;
            real lmax;
            cfg_line_words = 1536;
            for (r = 0; r < 8; r = r + 1) begin
                put_line(300 + r, 1536, 8'd50 + r, 0);
            end
            wait_written;
            lmax = 0.0;
            bad = 0;
            // request in the first cycle after rd_ack, alternating banks
            fill(300, 1'b0, 1'b0);
            for (r = 1; r < 8; r = r + 1) begin
                start_readout(r % 2 == 1 ? 1'b0 : 1'b1, 300 + r - 1, 1536);
                fill(300 + r, r % 2, 1'b1);
                if (lat_last > lmax) lmax = lat_last;
                wait_readout;
                bad = bad + ro_bad_sum;
                ro_bad_sum = 0;
            end
            readout(7 % 2, 10'd307, 1536); bad = bad + ro_bad;
            result(bad == 0, "fs_back_to_back_requests_all_lines_correct");
        end

        // ---------------------------------------------------- 8. streams: writes and reads overlap
        // 1536-pixel lines: every pixel of every line is compared
        serial_writes = 1'b0;
        lines_n = fast ? 24 : 36;
        begin : t_stream1
            integer seqbase;
            seqbase = n_accepted;
            for (i = 0; i < lines_n; i = i + 1) done_seq[400 + i] = seqbase + i + 1;
        end
        stream_test(400, lines_n, 1536, (`WRBUFS == 2) ? 1700 : 2600, 8'd60);
        result(bad == 0, "fs_stream_1536_overlap_all_pixels_correct");
        result(wr_overrun == 1'b0, "fs_stream_1536_no_write_overrun");
        $display("  stream 1536: %0d lines, worst fill %0.1f ns so far", lines_n, lat_max);

        // 720-pixel lines, line period 1816 clk28 cycles like the real beam
        lines_n = fast ? 24 : 40;
        begin : t_stream2
            integer seqbase;
            seqbase = n_accepted;
            for (i = 0; i < lines_n; i = i + 1) done_seq[500 + i] = seqbase + i + 1;
        end
        stream_test(500, lines_n, 720, 1816, 8'd70);
        result(bad == 0, "fs_stream_720_overlap_all_pixels_correct");
        result(wr_overrun == 1'b0, "fs_stream_720_no_write_overrun");

        serial_writes = 1'b1;
        // ---------------------------------------------------- 9. read latency
        begin : t_lat
            integer r, tgt;
            integer nref0, nref_min;
            real wc;
            cfg_line_words = 1536;
            // (a) read requests at many offsets while a 1536-pixel line is being written
            wc = 0.0;
            for (r = 0; r < 24; r = r + 1) begin
                put_line(550, 1536, 8'd80 + r, 4);
                #(r * 600.0);
                fill(550, r % 2, 1'b0);
                if (lat_last > wc) wc = lat_last;
                wait_written;
            end
            $display("  latency, 24 requests spread over a line write: worst %0.1f ns", wc);
            // (b) directed: request as soon as a write page has been opened (worst
            //     case for the wait for a write burst in progress)
            wc = 0.0;
            for (r = 0; r < 6; r = r + 1) begin
                tgt = n_wr_acts + r + 1;
                put_line(551, 1536, 8'd120 + r, 4);
                while (n_wr_acts < tgt) @(posedge clk_mem);
                fill(551, 1'b0, 1'b0);
                if (lat_last > wc) wc = lat_last;
                wait_written;
            end
            $display("  latency, request right after write page 1..6 opened: worst %0.1f ns", wc);
            // (c) as (b), with three refreshes owed at that moment (the controller
            //     forces two of them before it starts the read)
            wc = 0.0;
            nref_min = 1000;
            for (r = 0; r < 4; r = r + 1) begin
                tgt = n_wr_acts + r + 1;
                put_line(551, 1536, 8'd130 + r, 4);
                while (n_wr_acts < tgt) @(posedge clk_mem);
                dut.u_ctrl.ref_debt = 3'd3;
                nref0 = mdl.n_ref;
                fill(551, 1'b0, 1'b0);
                if (mdl.n_ref - nref0 < nref_min) nref_min = mdl.n_ref - nref0;
                if (lat_last > wc) wc = lat_last;
                wait_written;
            end
            $display("  latency, as above with 2 forced refreshes: worst %0.1f ns", wc);
            result(nref_min >= 2, "fs_two_of_three_owed_refreshes_forced_before_read");
            $display("  LATENCY worst rd_req to rd_ack, 1536 pixels, all tests: %0.1f ns (budget 17000 ns)",
                     lat_max_1536);
            result(lat_max_1536 < 17000.0 && lat_max_1536 > 13000.0, "fs_read_latency_1536_within_17us");
        end

        // ---------------------------------------------------- 9b. owed refreshes
        // one refresh owed when a 1536-word read starts, the next one falls due in
        // the middle of the read: two are owed, one of them is forced inside the
        // read, the other follows it; nothing may be lost (debt counter)
        begin : t_refdebt
            integer n0, n1;
            cfg_line_words = 1536;
            repeat (3000) @(posedge clk_mem);
            dut.u_ctrl.ref_tmr = 13'd0;
            repeat (4) @(posedge clk_mem);
            n0 = mdl.n_ref;
            fork
                fill(552, 1'b0, 1'b0);
                begin
                    wait (dut.u_ctrl.rj_act);          // the read is running
                    repeat (50) @(posedge clk_mem);
                    dut.u_ctrl.ref_debt = 3'd1;        // one owed ...
                    dut.u_ctrl.ref_tmr  = dut.u_ctrl.C_REFI - 1 - 700;   // ... the next after 700 clocks
                end
            join
            n1 = mdl.n_ref;
            repeat (300) @(posedge clk_mem);
            result(mdl.n_ref - n0 == 2 && n1 - n0 >= 1, "fs_refresh_two_owed_during_a_read_both_served");
        end

        // ---------------------------------------------------- 10. cfg_line_words = 0
        cfg_line_words = 0;
        begin : t_zero
            real t1;
            fill(0, 1'b0, 1'b0);
            result(lat_last < 3000.0, "fs_zero_words_completes_without_transfer");
        end

        // ---------------------------------------------------- 11. overrun
        cfg_line_words = 1536;
        wait_written;
        serial_writes = 1'b0;
        begin : t_ovr_min
            integer acc0, drop0;
            reg     ovr_before;
            ovr_before = wr_overrun;
            acc0 = n_accepted;
            // two lines, the second 70 clk28 cycles after the first line ended
            put_line(600, 1536, 8'd90, 0);
            put_line(601, 1536, 8'd91, 0);
            wait_written;
            fetch_check(600, 1'b0, 1536);
            bad = total_bad;
            if (`WRBUFS == 2) begin
                result(wr_overrun == ovr_before && (n_accepted - acc0) == 2, "fs_min_gap_two_lines_no_overrun_with_2_buffers");
                fetch_check(601, 1'b1, 1536);
                result(bad == 0 && total_bad == 0, "fs_min_gap_two_lines_both_stored");
            end else begin
                result(wr_overrun == 1'b1 && (n_accepted - acc0) == 1, "fs_min_gap_second_line_overruns_with_1_buffer");
                result(bad == 0, "fs_min_gap_first_line_intact_with_1_buffer");
            end
        end
        begin : t_ovr_hog
            // memory hogged by back-to-back 1536-word reads: writes only get a page
            // between reads, a line takes ~100 us to drain, lines come every 57 us
            integer acc0, j;
            reg     hog;
            integer dropped_l [0:5];
            integer nm;
            hog = 1'b1;
            acc0 = n_accepted;
            for (j = 0; j < 6; j = j + 1) dropped_l[j] = 0;
            fork
                begin
                    while (hog) fill(0, 1'b1, 1'b0);
                end
                begin
                    for (j = 0; j < 6; j = j + 1) begin
                        put_line(610 + j, 1536, 8'd100 + j, 0);
                        dropped_l[j] = last_dropped;
                    end
                    hog = 1'b0;
                end
            join
            wait_written;
            $display("  hog test: lines dropped: %0d %0d %0d %0d %0d %0d, overrun flag %0d",
                     dropped_l[0], dropped_l[1], dropped_l[2], dropped_l[3], dropped_l[4], dropped_l[5], wr_overrun);
            result(wr_overrun == 1'b1, "fs_overrun_flag_set_when_memory_is_hogged");
            // every accepted line is intact, every dropped line was left alone
            bad = 0;
            for (j = 0; j < 6; j = j + 1) begin
                if (!dropped_l[j]) begin
                    fetch_check(610 + j, j % 2, 1536);
                    bad = bad + total_bad;
                end else begin
                    // nothing of this line was stored: it must not read back as the
                    // line that was offered
                    fill(610 + j, j % 2, 1'b0);
                    nm = 0;
                    for (k = 0; k < 10; k = k + 1) begin
                        @(posedge clk_pix);
                        if (k >= 2 && rd_data === pat(8'd100 + j, 10'd610 + j, k - 2)) nm = nm + 1;
                        if (k < 8) begin rd_sel <= j % 2; rd_addr <= k; end
                    end
                    if (nm == 8) bad = bad + 1;
                end
            end
            result(bad == 0, "fs_overrun_drops_whole_line_and_keeps_others");
            // the flag is sticky; a later line is stored normally
            put_line(620, 1536, 8'd110, 0);
            wait_written;
            fetch_check(620, 1'b0, 1536);
            result(wr_overrun == 1'b1 && total_bad == 0, "fs_overrun_sticky_and_next_line_stored");
        end

        serial_writes = 1'b1;
        // ---------------------------------------------------- 12. model verdict
        repeat (200) @(posedge clk_mem);
        $display("  SDRAM model: %0d ACTIVATE, %0d refresh, %0d words read, %0d words written, %0d errors",
                 mdl.n_act, mdl.n_ref, mdl.n_rd_words, mdl.n_wr_words, mdl.err_total);
        result(mdl.err_total == 0, "fs_sdram_model_saw_no_timing_violation");
        result(early_done == 0, "fs_rd_done_not_before_last_read_ram_write");
        result(ram_wr_full == 0, "fs_no_write_into_a_full_or_closed_write_buffer");
        result(mdl.n_ref >= 2 + ($realtime - t_ready) / 15625.0 - 3.0, "fs_refresh_rate_matches_4096_per_64ms");

        if (fails == 0) $display("ALL TESTS PASSED (tb_framestore %0s)", `CASE_NAME);
        else            $display("TESTS FAILED: %0d (tb_framestore %0s)", fails, `CASE_NAME);
        $finish;
    end

    integer max_ms;
    initial begin
        if (!$value$plusargs("maxms=%d", max_ms)) max_ms = 120;   // far more than needed
        #(max_ms * 1000000.0);
        $display("FAIL: tb_framestore timeout");
        $finish;
    end
endmodule
