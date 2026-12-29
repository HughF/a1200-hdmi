// tb_pic - picture tests for video_out: every pixel of whole frames is compared
// with the value derived from the spec formulas (see vout_env.v).
//
//   +failfast   stop at the first failing test
//   +big        also run full-size 720p50 and 1080p60 frames (slow)
module tb_pic;
`include "tb_common.vh"

    initial begin
        init_cfg;

        // ---- 1:1 --------------------------------------------------------
        small_timing(0, 0);
        pic(0, 0, 96, 40, 0, 0, 16'h1000, 16'h1000, 0);
        delay(0, 1, 1);
        run_ok("1:1, fill delay 1", 3, 1);
        delay(1, 1, 126);
        run_ok("1:1, random fill delay 1..htotal-2", 3, 0);
        small_timing(1, 1);
        delay(2, 1, 126);
        run_ok("1:1, positive syncs, random + max delay", 3, 126);

        // ---- horizontal decimation (576p from 1440x576 style) -----------------
        small_timing(0, 0);
        pic(0, 0, 96, 40, 0, 0, 16'h2000, 16'h1000, 0);
        delay(1, 1, 126);
        run_ok("h_step 2.0, v_step 1.0", 3, 0);

        // ---- line repeat ----------------------------------------------------
        pic(0, 0, 96, 40, 0, 0, 16'h1000, 16'h0800, 0);
        run_ok("v_step 0.5 (line x2)", 3, 0);
        pic(0, 0, 96, 40, 0, 0, 16'h1000, 16'h0400, 0);
        run_ok("v_step 0.25 (line x4)", 2, 0);
        pic(0, 0, 96, 40, 0, 0, 16'h1000, 16'h0100, 0);
        run_ok("v_step 0.0625 (line x16)", 2, 0);

        // ---- non-integer steps -----------------------------------------------
        pic(0, 0, 96, 40, 0, 0, 16'h0CCD, 16'h0CCD, 0);
        run_ok("h_step 0.8, v_step 0.8", 3, 0);
        pic(0, 0, 96, 40, 0, 0, 16'h1555, 16'h0AAB, 0);
        run_ok("h_step 1.333, v_step 0.667", 3, 0);
        pic(0, 0, 96, 40, 0, 0, 16'h3B33, 16'h2800, 0);
        run_ok("h_step 3.7, v_step 2.5", 2, 0);
        pic(0, 0, 96, 40, 0, 0, 16'h0100, 16'h1800, 0);
        run_ok("h_step 1/16, v_step 1.5", 2, 0);
        pic(0, 0, 96, 40, 0, 0, 16'hF000, 16'hF000, 0);
        run_ok("h_step 15.0, v_step 15.0", 2, 0);

        // ---- window smaller than the screen, offsets ------------------------------
        small_timing(1, 0);
        pic(13, 5, 50, 20, 0, 0, 16'h1000, 16'h1000, 0);
        run_ok("window 50x20 at 13,5 (1:1)", 3, 0);
        pic(7, 3, 70, 30, 0, 0, 16'h1800, 16'h0B33, 0);
        run_ok("window 70x30 at 7,3 (1.5 x 0.7)", 3, 0);
        pic(1, 1, 1, 1, 0, 0, 16'h1000, 16'h1000, 0);
        run_ok("window 1x1", 2, 0);
        pic(95, 39, 1, 1, 0, 0, 16'h1000, 16'h1000, 0);
        run_ok("window 1x1 in the last pixel", 2, 0);
        pic(60, 20, 62, 30, 0, 0, 16'h1000, 16'h1000, 0);
        run_ok("window clipped by DE right/bottom", 3, 0);
        pic(0, 0, 0, 0, 0, 0, 16'h1000, 16'h1000, 0);
        run_ok("empty window: all black", 2, 0);

        // ---- source origin ------------------------------------------------
        small_timing(0, 1);
        pic(0, 0, 96, 40, 37, 11, 16'h1000, 16'h1000, 0);
        run_ok("src_x 37, src_line 11", 3, 0);
        pic(0, 0, 96, 40, 2020, 1000, 16'h1000, 16'h1000, 0);
        run_ok("src_x/src_line wrap", 2, 0);
        pic(10, 4, 60, 30, 100, 555, 16'h0CCD, 16'h0800, 0);
        run_ok("window + src origin + 0.8 x 0.5", 3, 0);

        // ---- progressive -----------------------------------------------------
        small_timing(0, 0);
        pic(0, 0, 96, 40, 0, 0, 16'h1000, 16'h2000, 1);
        run_ok("progressive, v_step 2.0", 2, 0);
        pic(0, 0, 96, 40, 0, 0, 16'h1000, 16'h1000, 1);
        run_ok("progressive, v_step 1.0 (even lines doubled)", 3, 0);
        pic(0, 0, 96, 40, 0, 5, 16'h1000, 16'h0800, 1);
        run_ok("progressive, v_step 0.5, odd src_line", 3, 0);
        pic(0, 0, 96, 40, 0, 0, 16'h1000, 16'h0400, 1);
        run_ok("progressive, v_step 0.25", 2, 0);
        pic(5, 2, 80, 36, 33, 9, 16'h1400, 16'h1A00, 1);
        run_ok("progressive, window, 1.25 x 1.625", 3, 0);
        pic(0, 0, 96, 40, 0, 0, 16'h1000, 16'h1000, 0);
        run_ok("progressive off again", 2, 0);

        // ---- wide raster: horizontal counters beyond 11 bits, window beyond 1024 --------
        h_active = 1920; h_fp = 88; h_sync = 44; h_bp = 148;
        v_active = 8; v_fp = 2; v_sync = 2; v_bp = 3;
        hs_pol = 1; vs_pol = 1;
        pic(240, 1, 1440, 6, 600, 40, 16'h0C00, 16'h0800, 1);
        delay(1, 1, 2198);
        run_ok("wide lines: 1920 active, window 1440 at x=240", 3, 0);
        // ---- tall raster: vertical counters beyond 10 bits, window rows beyond 1024 ------
        h_active = 96; h_fp = 8; h_sync = 10; h_bp = 14;
        v_active = 1080; v_fp = 4; v_sync = 5; v_bp = 36;
        hs_pol = 0; vs_pol = 1;
        pic(3, 1030, 90, 49, 0, 40, 16'h1000, 16'h0888, 1);
        delay(1, 1, 126);
        run_ok("tall frame: 1080 rows, window rows 1030..1078", 1, 0);
        pic(0, 0, 96, 1080, 0, 300, 16'h1000, 16'h0888, 0);
        run_ok("tall frame: full 1080 rows at 0.533", 1, 0);

        // ---- 576p full frames -----------------------------------------------
        h_active = 720; h_fp = 12; h_sync = 64; h_bp = 68;
        v_active = 576; v_fp = 5;  v_sync = 5;  v_bp = 39;
        hs_pol = 0; vs_pol = 0;
        pic(0, 0, 720, 576, 0, 0, 16'h2000, 16'h1000, 0);
        delay(1, 1, 862);
        run_ok("576p50 full frame, 1440 -> 720", 1, 0);

        if ($test$plusargs("big")) begin
            h_active = 1280; h_fp = 440; h_sync = 40; h_bp = 220;
            v_active = 720;  v_fp = 5;   v_sync = 5;  v_bp = 20;
            hs_pol = 1; vs_pol = 1;
            pic(0, 0, 1280, 720, 0, 0, 16'h1200, 16'h0CCD, 0);
            delay(1, 1, 1978);
            run_ok("720p50 full frame, 1.125 x 0.8", 1, 0);

            h_active = 1920; h_fp = 88; h_sync = 44; h_bp = 148;
            v_active = 1080; v_fp = 4;  v_sync = 5;  v_bp = 36;
            hs_pol = 1; vs_pol = 1;
            pic(240, 60, 1440, 960, 0, 40, 16'h1000, 16'h0800, 1);
            delay(1, 1, 2198);
            run_ok("1080p60 full frame, window 1440x960, progressive", 1, 0);
        end

        $display("SUMMARY tb_pic: %0d passed, %0d failed", npass, nfail);
        $display("DONE tb_pic");
        $finish;
    end
endmodule
