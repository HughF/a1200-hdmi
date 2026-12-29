// tb_fetch - frame-store fetch protocol, bank handover and err_late.
//
// Timing used: 128 clocks per line (htotal), so the legal fill delay (clk_pix
// from the clock holding rd_req to the clock holding rd_ack) is 1 .. htotal-2 = 126
// for a line that is requested one output line ahead, and a whole number of lines
// more for lines that are repeated (v_step < 1, see video_fetch.v). The first window
// row of a frame is requested early in vertical blanking: (vtotal - win_h) * htotal - 2
// (right after reset (win_y + 1) * htotal - 2); those limits are tested on both sides.
//
//   +failfast   stop at the first failing test
module tb_fetch;
`include "tb_common.vh"

    initial begin
        init_cfg;
        small_timing(0, 0);

        // ---- one whole output line, consecutive lines all different (v_step >= 1) ----
        pic(0, 0, 96, 40, 0, 0, 16'h1000, 16'h1000, 0);
        delay(0, 126, 1);
        run_ok("v_step 1.0, delay htotal-2 = 126 passes", 4, 126);
        delay(0, 127, 1);
        run_late("v_step 1.0, delay htotal-1 = 127 sets err_late", 3);
        delay(0, 1, 1);
        run_ok("v_step 1.0, err_late cleared by reset", 2, 1);

        pic(0, 0, 96, 40, 0, 0, 16'h3B33, 16'h2800, 0);
        delay(0, 126, 1);
        run_ok("h 3.7 v 2.5, delay 126 passes", 3, 126);
        delay(0, 127, 1);
        run_late("h 3.7 v 2.5, delay 127 sets err_late", 3);

        pic(20, 0, 76, 40, 0, 0, 16'h1000, 16'h1000, 0);
        delay(0, 126, 1);
        run_ok("window at x=20, delay 126 passes", 3, 126);
        delay(0, 127, 1);
        run_late("window at x=20, delay 127 sets err_late", 3);

        pic(0, 0, 96, 40, 0, 0, 16'h1000, 16'h1000, 1);
        delay(0, 126, 1);
        run_ok("progressive v 1.0, delay 126 passes", 3, 126);
        delay(0, 127, 1);
        run_late("progressive v 1.0, delay 127 sets err_late", 3);

        // ---- v_step 0.7: a line is shown for one or two rows ----------------------
        pic(0, 0, 96, 40, 0, 0, 16'h1000, 16'h0B33, 0);
        delay(0, 126, 1);
        run_ok("v 0.7, delay 126 passes", 3, 126);
        delay(0, 127, 1);
        run_late("v 0.7, delay 127 sets err_late", 3);

        // ---- repeated lines: the next line is fetched when the current one is first shown ----
        // delay `first` is for the first window row (requested one line ahead), `rest` for
        // the look-ahead fetches, which have as many lines as the current line is repeated.
        pic(0, 0, 96, 40, 0, 0, 16'h1000, 16'h0800, 0);
        delay3(254, 126, 0);
        run_ok("v 0.5, look-ahead delay 2*htotal-2 = 254 passes", 3, 254);
        delay3(255, 126, 0);
        run_late("v 0.5, look-ahead delay 255 sets err_late", 3);
        delay3(1, 127, 0);
        run_late("v 0.5, window at y=0: start-up first row delay 127 sets err_late", 3);

        pic(0, 0, 96, 40, 0, 0, 16'h1000, 16'h0400, 0);
        delay3(510, 126, 0);
        run_ok("v 0.25, look-ahead delay 4*htotal-2 = 510 passes", 3, 510);
        delay3(511, 126, 0);
        run_late("v 0.25, look-ahead delay 511 sets err_late", 3);

        pic(0, 0, 96, 40, 0, 0, 16'h1000, 16'h0800, 1);
        delay3(510, 126, 0);
        run_ok("progressive v 0.5 (line x4), delay 510 passes", 3, 510);
        delay3(511, 126, 0);
        run_late("progressive v 0.5 (line x4), delay 511 sets err_late", 3);

        // src_line 5 progressive: the first line (4) is shown for only two rows, so the
        // fetch of line 6 has two lines; later lines are shown for four rows
        pic(0, 0, 96, 40, 0, 5, 16'h1000, 16'h0800, 1);
        delay3(1, 254, 6);
        run_ok("progressive v 0.5, odd src_line 5, 2-row fetch 254 passes", 3, 254);
        delay3(1, 255, 6);
        run_late("progressive v 0.5, odd src_line 5, 2-row fetch 255 sets err_late", 3);

        pic(10, 4, 60, 30, 100, 555, 16'h0CCD, 16'h0800, 0);
        delay3(254, 126, 555);
        run_ok("window + origin, v 0.5, delay 254 passes", 3, 254);

        // ---- first window row: requested early in vertical blanking ------------------
        // Raster 128 x 50, picture 96 x 40. Steady state: the request goes out in the
        // line after the last window row, so the fill has (50 - win_h) lines; at start-up
        // it goes out at the first tick, (win_y + 1) lines before the first row. `skip` 1
        // lets the start-up frame use a fast fill so that the steady-state limit is the
        // one that is tested.
        pic(0, 10, 96, 30, 0, 0, 16'h1000, 16'h1000, 0);          // 30 rows from line 10
        delay4(1, 1406, 0, 0);
        run_ok("first row y=10 h=30: start-up limit 11*128-2 = 1406 passes", 3, 1406);
        delay4(1, 1407, 0, 0);
        run_late("first row y=10 h=30: start-up 1407 sets err_late", 3);
        delay4(1, 2558, 0, 1);
        run_ok("first row y=10 h=30: steady limit 20*128-2 = 2558 passes", 5, 2558);
        delay4(1, 2559, 0, 1);
        run_late("first row y=10 h=30: steady 2559 sets err_late", 5);

        pic(0, 10, 96, 30, 0, 5, 16'h1000, 16'h0800, 1);          // v 0.5, progressive, odd line
        delay4(1, 1406, 4, 0);
        run_ok("first row v 0.5 progressive: start-up limit 1406 passes", 3, 1406);
        delay4(1, 1407, 4, 0);
        run_late("first row v 0.5 progressive: start-up 1407 sets err_late", 3);
        delay4(1, 2558, 4, 1);
        run_ok("first row v 0.5 progressive: steady limit 2558 passes", 5, 2558);
        delay4(1, 2559, 4, 1);
        run_late("first row v 0.5 progressive: steady 2559 sets err_late", 5);

        pic(0, 10, 96, 30, 0, 3, 16'h1000, 16'h2800, 0);          // v 2.5
        delay4(1, 2558, 3, 1);
        run_ok("first row v 2.5: steady limit 2558 passes", 5, 2558);
        delay4(1, 2559, 3, 1);
        run_late("first row v 2.5: steady 2559 sets err_late", 5);

        pic(0, 0, 96, 40, 0, 0, 16'h1000, 16'h1000, 0);           // whole active height
        delay4(1, 126, 0, 0);
        run_ok("first row y=0 h=40: start-up limit htotal-2 = 126 passes", 3, 126);
        delay4(1, 1278, 0, 1);
        run_ok("first row y=0 h=40 (whole height): steady limit 10*128-2 = 1278 passes", 5, 1278);
        delay4(1, 1279, 0, 1);
        run_late("first row y=0 h=40 (whole height): steady 1279 sets err_late", 5);

        pic(0, 0, 96, 40, 0, 0, 16'h1000, 16'h0800, 0);
        delay4(1, 1278, 0, 1);
        run_ok("first row y=0 h=40, v 0.5: steady limit 1278 passes", 5, 1278);
        delay4(1, 1279, 0, 1);
        run_late("first row y=0 h=40, v 0.5: steady 1279 sets err_late", 5);

        pic(0, 0, 96, 5, 0, 0, 16'h1000, 16'h1000, 0);            // short window at line 0
        delay4(1, 5758, 0, 1);
        run_ok("first row y=0 h=5: steady limit 45*128-2 = 5758 passes", 4, 5758);
        delay4(1, 5759, 0, 1);
        run_late("first row y=0 h=5: steady 5759 sets err_late", 4);

        // window whose last row is the last line of the frame (only 4 lines of blanking)
        v_active = 46; v_fp = 1; v_sync = 1; v_bp = 2;
        pic(0, 10, 96, 40, 0, 0, 16'h1000, 16'h1000, 0);
        delay4(1, 1278, 0, 1);
        run_ok("window to the last line of the frame: steady limit 1278 passes", 5, 1278);
        delay4(1, 1279, 0, 1);
        run_late("window to the last line of the frame: steady 1279 sets err_late", 5);
        pic(0, 10, 96, 40, 0, 5, 16'h1000, 16'h0C00, 1);
        delay4(1, 1278, 4, 1);
        run_ok("window to the last line, v 0.75 progressive: steady limit 1278 passes", 5, 1278);
        delay4(1, 1279, 4, 1);
        run_late("window to the last line, v 0.75 progressive: steady 1279 sets err_late", 5);
        small_timing(0, 0);

        // the unneeded look-ahead after the last source line is still outstanding when
        // the first-row request is due: the request waits for it, it never overlaps
        pic(0, 3, 96, 30, 0, 0, 16'h1000, 16'h0800, 0);           // lines 0..14, line 15 unneeded
        delay4(1, 600, 15, 0);
        run_ok("v 0.5: unneeded look-ahead takes 600, first-row request waits", 4, 600);
        delay4(1, 2500, 15, 0);
        run_ok("v 0.5: unneeded look-ahead takes 2500 (19.5 lines), still in time", 4, 2500);
        delay4(1, 3500, 15, 0);
        run_late("v 0.5: unneeded look-ahead takes 3500, first row missed: err_late", 4);

        // ---- a different raster: htotal 200, 30 rows in 40 lines ------------------
        h_active = 120; h_fp = 20; h_sync = 20; h_bp = 40;
        v_active = 30;  v_fp = 2;  v_sync = 3;  v_bp = 5;
        hs_pol = 1; vs_pol = 0;
        pic(25, 0, 90, 30, 0, 0, 16'h1000, 16'h1000, 0);
        delay4(1, 1998, 0, 1);
        run_ok("htotal 200, y=0 h=30: steady limit 10*200-2 = 1998 passes", 5, 1998);
        delay4(1, 1999, 0, 1);
        run_late("htotal 200, y=0 h=30: steady 1999 sets err_late", 5);
        small_timing(0, 0);

        // ---- random fill delays, all legal ----------------------------------------
        delay(2, 1, 126);
        pic(0, 0, 96, 40, 0, 0, 16'h1000, 16'h1000, 0);
        run_ok("random delays, v 1.0", 6, 126);
        pic(0, 0, 96, 40, 0, 0, 16'h0CCD, 16'h0CCD, 0);
        run_ok("random delays, 0.8 x 0.8", 6, 126);
        pic(0, 0, 96, 40, 0, 0, 16'h1800, 16'h2000, 0);
        run_ok("random delays, v 2.0", 4, 126);
        pic(0, 0, 96, 40, 0, 0, 16'h1000, 16'h0800, 0);
        run_ok("random delays, v 0.5", 4, 126);
        pic(0, 0, 96, 40, 0, 0, 16'h1000, 16'h0AAB, 1);
        run_ok("random delays, progressive v 0.667", 4, 126);

        // ---- a different raster: htotal = 200 -------------------------------------
        h_active = 120; h_fp = 20; h_sync = 20; h_bp = 40;
        v_active = 30;  v_fp = 2;  v_sync = 3;  v_bp = 5;
        hs_pol = 1; vs_pol = 0;
        pic(25, 0, 90, 30, 0, 0, 16'h1000, 16'h1000, 0);
        delay(0, 198, 1);
        run_ok("htotal 200, v 1.0, delay 198 passes", 3, 198);
        delay(0, 199, 1);
        run_late("htotal 200, v 1.0, delay 199 sets err_late", 3);
        pic(25, 0, 90, 30, 0, 0, 16'h1000, 16'h0800, 0);
        delay3(398, 198, 0);
        run_ok("htotal 200, v 0.5, delay 398 passes", 3, 398);
        delay3(399, 198, 0);
        run_late("htotal 200, v 0.5, delay 399 sets err_late", 3);

        // ---- far too slow: rules still hold, raster unharmed --------------------------
        small_timing(1, 0);
        pic(0, 0, 96, 40, 0, 0, 16'h1000, 16'h1000, 0);
        delay(0, 381, 1);
        run_late("delay 3 lines, v 1.0", 4);
        delay(0, 2000, 1);
        run_late("delay 16 lines, v 1.0", 3);
        delay(1, 1, 400);
        run_late("random delays up to 3 lines, v 1.0", 4);
        pic(0, 0, 96, 40, 0, 0, 16'h1000, 16'h0800, 0);
        delay(0, 700, 1);
        run_late("delay 5 lines, v 0.5", 4);
        pic(0, 0, 96, 40, 0, 0, 16'h2000, 16'h3000, 1);
        delay(1, 1, 1000);
        run_late("random delays up to 8 lines, progressive v 3.0", 4);

        // ---- recovery: legal case straight after the slow ones ------------------------
        pic(0, 0, 96, 40, 0, 0, 16'h1000, 16'h1000, 0);
        delay(1, 1, 126);
        run_ok("legal again after slow runs", 3, 0);

        $display("SUMMARY tb_fetch: %0d passed, %0d failed", npass, nfail);
        $display("DONE tb_fetch");
        $finish;
    end
endmodule
