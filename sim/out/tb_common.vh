// Shared declarations and tasks for tb_pic and tb_fetch (included).
    reg clk = 1'b0;
    always #5 clk = ~clk;

    reg rst = 1'b1;
    reg [11:0] h_active, h_fp, h_sync, h_bp, v_active, v_fp, v_sync, v_bp;
    reg        hs_pol, vs_pol;
    reg [11:0] win_x, win_y, win_w, win_h;
    reg [10:0] src_x;
    reg [9:0]  src_line;
    reg [15:0] h_step, v_step;
    reg        progressive;
    reg [31:0] dmode, dfix, dmax, dfirst, dfirst_line;
    reg        chk_pix;

    wire [23:0] vid_rgb;
    wire        vid_de, vid_hs, vid_vs, out_frame_stb, err_late;

    vout_env env (
        .clk(clk), .rst(rst),
        .h_active(h_active), .h_fp(h_fp), .h_sync(h_sync), .h_bp(h_bp),
        .v_active(v_active), .v_fp(v_fp), .v_sync(v_sync), .v_bp(v_bp),
        .hs_pol(hs_pol), .vs_pol(vs_pol),
        .win_x(win_x), .win_y(win_y), .win_w(win_w), .win_h(win_h),
        .src_x(src_x), .src_line(src_line), .h_step(h_step), .v_step(v_step),
        .progressive(progressive),
        .dmode(dmode), .dfix(dfix), .dmax(dmax), .dfirst(dfirst), .dfirst_line(dfirst_line),
        .chk_pix(chk_pix),
        .vid_rgb(vid_rgb), .vid_de(vid_de), .vid_hs(vid_hs), .vid_vs(vid_vs),
        .out_frame_stb(out_frame_stb), .err_late(err_late)
    );

    integer npass = 0, nfail = 0;
    reg failfast;

    // 96x40 picture in a 128x50 raster
    task small_timing;
        input p_hs;
        input p_vs;
        begin
            h_active = 96; h_fp = 8; h_sync = 10; h_bp = 14;
            v_active = 40; v_fp = 2; v_sync = 3;  v_bp = 5;
            hs_pol = p_hs; vs_pol = p_vs;
        end
    endtask

    // window, source origin, steps, progressive
    task pic;
        input [11:0] wx;
        input [11:0] wy;
        input [11:0] ww;
        input [11:0] wh;
        input [10:0] sx;
        input [9:0]  sl;
        input [15:0] hst;
        input [15:0] vst;
        input        prog;
        begin
            win_x = wx; win_y = wy; win_w = ww; win_h = wh;
            src_x = sx; src_line = sl; h_step = hst; v_step = vst; progressive = prog;
        end
    endtask

    // fill delay model
    task delay;
        input [31:0] m;
        input [31:0] f;
        input [31:0] mx;
        begin
            dmode = m; dfix = f; dmax = mx; dfirst = 1; dfirst_line = 32'hFFFF;
            env.model.dfirst_skip = 0;
        end
    endtask

    // request for line L0 uses delay `first`, everything else `rest`
    task delay3;
        input [31:0] rest;
        input [31:0] first;
        input [31:0] l0;
        begin
            dmode = 3; dfix = rest; dmax = 1; dfirst = first; dfirst_line = l0;
            env.model.dfirst_skip = 0;
        end
    endtask

    // as delay3, but the first `skip` requests for line l0 (the start-up frame) take `rest`
    task delay4;
        input [31:0] rest;
        input [31:0] first;
        input [31:0] l0;
        input [31:0] skip;
        begin
            dmode = 3; dfix = rest; dmax = 1; dfirst = first; dfirst_line = l0;
            env.model.dfirst_skip = skip;
        end
    endtask

    // Reset, start, and run until `nframes` complete frames have been checked.
    integer guard_cnt;
    task run_core;
        input integer nframes;
        integer limit, htot, vtot;
        begin
            htot  = h_active + h_fp + h_sync + h_bp;
            vtot  = v_active + v_fp + v_sync + v_bp;
            limit = (nframes + 3) * htot * vtot + 4000;
            @(negedge clk);
            rst = 1'b1;
            repeat (12) @(negedge clk);
            rst = 1'b0;
            guard_cnt = 0;
            while (env.frames < nframes && guard_cnt < limit) begin
                @(posedge clk);
                guard_cnt = guard_cnt + 1;
            end
        end
    endtask

    task verdict;
        input [8*72-1:0] name;
        input integer ok;
        input integer nframes;
        begin
            if (ok) begin
                npass = npass + 1;
                $display("PASS %0s (%0d frames, %0d fetches, max fill delay %0d)", name,
                         env.frames, env.n_req, env.max_d);
            end else begin
                nfail = nfail + 1;
                $display("FAIL %0s: frames=%0d/%0d pix_err=%0d row_err=%0d w_err=%0d blank_err=%0d stb_err=%0d stb_cnt=%0d err_late=%b viol_req=%0d viol_read=%0d px=%0d/%0d max_d=%0d",
                         name, env.frames, nframes, env.pix_err, env.row_err, env.w_err,
                         env.blank_err, env.stb_err, env.stb_cnt, err_late, env.viol_req,
                         env.viol_read, env.px_cnt, env.frames * h_active * v_active, env.max_d);
                if (failfast) begin
                    $display("DONE (failfast)");
                    $finish;
                end
            end
        end
    endtask

    // Legal case: every pixel of every frame correct, err_late low, no rule violations.
    // maxd_exp != 0 also requires that the model really used that fill delay.
    task run_ok;
        input [8*72-1:0] name;
        input integer    nframes;
        input integer    maxd_exp;
        integer ok;
        begin
            chk_pix = 1'b1;
            run_core(nframes);
            ok = (env.frames >= nframes) && env.pix_err == 0 && env.row_err == 0 &&
                 env.w_err == 0 && env.blank_err == 0 && env.stb_err == 0 &&
                 env.stb_cnt == env.frames && err_late == 1'b0 &&
                 env.viol_req == 0 && env.viol_read == 0 &&
                 env.px_cnt == env.frames * h_active * v_active &&
                 (env.n_req > 0 || win_w == 0 || win_h == 0) &&
                 (maxd_exp == 0 || env.max_d == maxd_exp);
            verdict(name, ok, nframes);
        end
    endtask

    // Deliberately too slow: err_late must be set, but the raster must stay intact and
    // the frame-store rules (no early request, no read of a bank being filled) must hold.
    task run_late;
        input [8*72-1:0] name;
        input integer    nframes;
        integer ok;
        begin
            chk_pix = 1'b0;
            run_core(nframes);
            ok = (env.frames >= nframes) && env.row_err == 0 && env.w_err == 0 &&
                 env.blank_err == 0 && env.stb_err == 0 && env.stb_cnt == env.frames &&
                 err_late == 1'b1 && env.viol_req == 0 && env.viol_read == 0 &&
                 env.n_req > 0;
            verdict(name, ok, nframes);
        end
    endtask

    task init_cfg;
        begin
            failfast = $test$plusargs("failfast");
            h_active = 96; h_fp = 8; h_sync = 10; h_bp = 14;
            v_active = 40; v_fp = 2; v_sync = 3; v_bp = 5;
            hs_pol = 0; vs_pol = 0;
            pic(0, 0, 96, 40, 0, 0, 16'h1000, 16'h1000, 0);
            delay(0, 1, 1);
            chk_pix = 1;
            repeat (4) @(negedge clk);
        end
    endtask
