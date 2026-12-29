// tb_prog - cfg_progressive follows its input while the raster runs, one value per frame.
//
// Contract under test (video_fetch.v): the value present in the clock of the tick that
// starts the LAST window row of frame n is used for the whole of frame n+1 (its first-row
// request, the line numbers of every row, the look-ahead). A change at any other time
// takes effect at the following frame. At start-up the value at the end of the 32-clock
// warm-up applies to the first frame.
//
// The expected picture is computed per frame from that contract (env.exp_seq, bit n =
// flag for the rows shown before the n-th vsync); every pixel of every frame is compared.
// The stimulus changes `progressive` at chosen moments, in the middle of a frame, one
// clock either side of the sampling tick, in blanking, and with a random one every 37
// clocks. Windows start at an odd source line so that the flag always changes the lines.
//
//   +failfast   stop at the first failing test
module tb_prog;
`include "tb_common.vh"

    // ---- stimulus --------------------------------------------------------------
    // event kind 0: relative to the tick that starts the last window row of frame f:
    //               offset -1 = the clock before the tick, 0 = the clock of the tick,
    //               n > 0 = n clocks later
    // event kind 1: first clock of DE of row `offset` of frame f
    integer ev_n, ev_i, ev_cnt, lend;
    integer ev_k [0:15];
    integer ev_f [0:15];
    integer ev_o [0:15];
    reg     ev_v [0:15];
    reg     ev_trig;
    // chatter: invert progressive every chat_per clocks and record what the tick sees
    reg     chat_en;
    integer chat_per, chat_cnt;

    always @(negedge clk) begin
        lend = win_y + win_h - 2;                 // row before the last window row
        if (rst) begin
            ev_i = 0; ev_trig = 1'b0; ev_cnt = 0; chat_cnt = 0;
        end else begin
            if (chat_en) begin
                chat_cnt = chat_cnt + 1;
                if (chat_cnt >= chat_per) begin
                    chat_cnt = 0;
                    progressive = ~progressive;
                end
                if (env.dut.tick && env.y == lend)
                    env.exp_seq[(env.frames + 1) & 63] = progressive;
            end
            if (ev_i < ev_n) begin
                if (ev_k[ev_i] == 0) begin
                    if (!ev_trig) begin
                        if (env.frames == ev_f[ev_i] && env.y == lend &&
                            (ev_o[ev_i] < 0 ? env.dut.line_adv : env.dut.tick)) begin
                            ev_trig = 1'b1;
                            ev_cnt  = 0;
                        end
                    end else begin
                        ev_cnt = ev_cnt + 1;
                    end
                    if (ev_trig && ev_cnt >= ev_o[ev_i]) begin
                        progressive = ev_v[ev_i];
                        ev_i = ev_i + 1;
                        ev_trig = 1'b0;
                    end
                end else begin
                    if (env.frames == ev_f[ev_i] && env.y == ev_o[ev_i] && vid_de) begin
                        progressive = ev_v[ev_i];
                        ev_i = ev_i + 1;
                    end
                end
            end
        end
    end

    task ev_add;
        input integer k;
        input integer f;
        input integer o;
        input         v;
        begin
            ev_k[ev_n] = k; ev_f[ev_n] = f; ev_o[ev_n] = o; ev_v[ev_n] = v;
            ev_n = ev_n + 1;
        end
    endtask

    // flag at reset and the expected flag of frames 0, 1, 2 ... (bit n)
    task begin_test;
        input        p0;
        input [63:0] seq;
        begin
            progressive = p0;
            env.exp_ovr = 1'b1;
            env.exp_seq = seq;
            ev_n = 0;
            chat_en = 1'b0;
        end
    endtask

    initial begin
        init_cfg;
        ev_n = 0; chat_en = 1'b0; chat_per = 37;
        small_timing(0, 0);
        delay(0, 1, 1);

        // ---- 0 -> 1 and 1 -> 0 in the middle of a frame, for several steps -------------
        // window rows 3..32 (last row 32), source line 5
        pic(4, 3, 88, 30, 3, 5, 16'h1000, 16'h1000, 0);
        begin_test(0, 64'b1100);
        ev_add(1, 1, 15, 1);
        run_ok("0->1 in the middle of frame 1, v 1.0: frame 1 untouched, frame 2 new", 4, 0);

        pic(4, 3, 88, 30, 3, 5, 16'h1000, 16'h1000, 1);
        begin_test(1, 64'b0011);
        ev_add(1, 1, 15, 0);
        run_ok("1->0 in the middle of frame 1, v 1.0", 4, 0);

        pic(4, 3, 88, 30, 3, 5, 16'h1000, 16'h0800, 0);
        begin_test(0, 64'b01010);
        ev_add(1, 0, 10, 1); ev_add(1, 1, 10, 0); ev_add(1, 2, 10, 1); ev_add(1, 3, 10, 0);
        run_ok("toggle every frame, v 0.5 (line x2)", 5, 0);

        pic(4, 3, 88, 30, 3, 5, 16'h1000, 16'h2000, 1);
        begin_test(1, 64'b10101);
        ev_add(1, 0, 20, 0); ev_add(1, 1, 20, 1); ev_add(1, 2, 20, 0); ev_add(1, 3, 20, 1);
        run_ok("toggle every frame, v 2.0, starting progressive", 5, 0);

        pic(4, 3, 88, 30, 3, 5, 16'h1000, 16'h0B33, 0);
        begin_test(0, 64'b01010);
        ev_add(1, 0, 3, 1); ev_add(1, 1, 3, 0); ev_add(1, 2, 3, 1); ev_add(1, 3, 3, 0);
        run_ok("toggle every frame, v 0.7, change on the first window row", 5, 0);

        pic(4, 3, 88, 30, 3, 5, 16'h1000, 16'h0400, 0);
        begin_test(0, 64'b0110);
        ev_add(1, 0, 25, 1); ev_add(1, 2, 25, 0);
        run_ok("0->1->0, v 0.25 (line x4), frames 1 and 2 progressive", 5, 0);

        pic(0, 0, 96, 40, 0, 5, 16'h1000, 16'h1000, 0);
        begin_test(0, 64'b0110);
        ev_add(1, 0, 20, 1); ev_add(1, 2, 20, 0);
        run_ok("window = whole height (first row at line 0), v 1.0, 0->1->0", 5, 0);

        pic(0, 0, 96, 40, 0, 5, 16'h1000, 16'h0800, 1);
        begin_test(1, 64'b01101);
        ev_add(1, 0, 20, 0); ev_add(1, 1, 20, 1); ev_add(1, 3, 20, 0);
        run_ok("window = whole height, v 0.5, progressive 1->0->1->1->0", 5, 0);

        // ---- exactly where the flag is sampled -------------------------------------------
        pic(4, 3, 88, 30, 3, 5, 16'h1000, 16'h1000, 0);
        begin_test(0, 64'b1100);
        ev_add(0, 1, -1, 1);
        run_ok("sampling: change one clock before the last-row tick is used for frame 2", 4, 0);

        begin_test(0, 64'b1100);
        ev_add(0, 1, 0, 1);
        run_ok("sampling: change in the clock of the last-row tick is used for frame 2", 4, 0);

        begin_test(0, 64'b11000);
        ev_add(0, 1, 1, 1);
        run_ok("sampling: change one clock after the tick waits for frame 3", 5, 0);

        begin_test(0, 64'b11000);
        ev_add(0, 1, 300, 1);
        run_ok("sampling: change in vertical blanking waits for frame 3", 5, 0);

        begin_test(1, 64'b0011);
        ev_add(1, 1, 0, 0);
        run_ok("sampling: change before the window rows is used for the next frame", 4, 0);

        pic(4, 3, 88, 30, 3, 5, 16'h1000, 16'h1000, 1);
        // flag 1; set to 0 one clock after frame 0's tick (too late: frame 1 stays 1);
        // set to 1 in the clock of frame 1's tick (frame 2 = 1); set to 0 one clock before
        // frame 2's tick (frame 3 = 0); frame 4 = 0
        begin_test(1, 64'b00111);
        ev_add(0, 0, 1, 0); ev_add(0, 1, 0, 1); ev_add(0, 2, -1, 0);
        run_ok("sampling: late flip, early flip, early flip in successive frames", 5, 0);

        // ---- sampling point must not depend on how fast the frame store answers ------------
        // v 0.5: the look-ahead after the last source line (15) takes 600 clocks, so the
        // first-row request goes out about 4 lines after the tick that samples the flag
        pic(4, 3, 88, 30, 3, 0, 16'h1000, 16'h0800, 0);
        delay4(1, 600, 15, 0);
        begin_test(0, 64'b11000);
        ev_add(0, 1, 200, 1);
        run_ok("slow look-ahead: flag sampled at the tick, not at the request", 5, 600);
        delay(0, 1, 1);

        // ---- random fill delays, flag flipping all the time ---------------------------------
        delay(1, 1, 126);
        pic(4, 3, 88, 30, 3, 5, 16'h1000, 16'h1000, 0);
        begin_test(0, 64'd0);
        chat_en = 1'b1;
        run_ok("flag inverted every 37 clocks, v 1.0, random fill delays", 6, 0);
        pic(4, 3, 88, 30, 3, 5, 16'h1000, 16'h0AAB, 0);
        begin_test(1, 64'd1);
        chat_en = 1'b1;
        run_ok("flag inverted every 37 clocks, v 0.667, random fill delays", 6, 0);
        chat_en = 1'b0;

        $display("SUMMARY tb_prog: %0d passed, %0d failed", npass, nfail);
        $display("DONE tb_prog");
        $finish;
    end
endmodule
