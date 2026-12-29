// tb_timing - output timing measured from vid_de / vid_hs / vid_vs only.
//
// Every run captures clock-accurate edge times of the three outputs, then checks
//   * line period == htotal for every line, hsync width, DE width
//   * horizontal front porch (DE fall -> hsync leading edge) and back porch
//     (hsync trailing edge -> DE rise) on every DE row
//   * polarity of hsync and vsync (the idle level is the one held for most clocks)
//   * vsync leading and trailing edges coincide with an hsync leading edge
//   * vsync width in lines, back porch, active lines, front porch, total lines
//   * one out_frame_stb per vsync, in the clock of its leading edge
// against the numbers the module was configured with, which are in turn compared
// with the CEA-861 totals written independently in the mode table.
//
// A full 1080p frame is ~3 million clocks and the simulator manages ~50k clocks/s on
// this machine, so by default each CEA mode is measured in two runs that use its exact
// numbers: one with the exact horizontal timing and a short frame, one with the exact
// vertical timing and short lines. Plus three small made-up modes and one complete
// 720x480p60 frame. `+full` measures all six complete modes (about 18 million clocks).
//
//   +failfast   stop at the first failing test
//   +full       six complete CEA modes, two frames each
module tb_timing;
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
        .chk_pix(1'b0),
        .vid_rgb(vid_rgb), .vid_de(vid_de), .vid_hs(vid_hs), .vid_vs(vid_vs),
        .out_frame_stb(out_frame_stb), .err_late(err_late)
    );

    integer npass = 0, nfail = 0;
    reg failfast;

    // ---- edge capture ---------------------------------------------------------
    integer hs_r [0:4095];
    integer hs_f [0:4095];
    integer de_r [0:4095];
    integer de_f [0:4095];
    integer vs_r [0:15];
    integer vs_f [0:15];
    integer st_t [0:15];
    integer n_hsr, n_hsf, n_der, n_def, n_vsr, n_vsf, n_stb;
    integer hs_hi, vs_hi, cyc, ovf;
    reg     cap, p_hs, p_de, p_vs;

    always @(posedge clk) begin
        if (cap) begin
            cyc = cyc + 1;
            if (vid_hs === 1'b1) hs_hi = hs_hi + 1;
            if (vid_vs === 1'b1) vs_hi = vs_hi + 1;
            if (vid_hs === 1'b1 && !p_hs) begin if (n_hsr < 4096) hs_r[n_hsr] = cyc; else ovf = 1; n_hsr = n_hsr + 1; end
            if (vid_hs !== 1'b1 && p_hs)  begin if (n_hsf < 4096) hs_f[n_hsf] = cyc; else ovf = 1; n_hsf = n_hsf + 1; end
            if (vid_de === 1'b1 && !p_de) begin if (n_der < 4096) de_r[n_der] = cyc; else ovf = 1; n_der = n_der + 1; end
            if (vid_de !== 1'b1 && p_de)  begin if (n_def < 4096) de_f[n_def] = cyc; else ovf = 1; n_def = n_def + 1; end
            if (vid_vs === 1'b1 && !p_vs) begin if (n_vsr < 16) vs_r[n_vsr] = cyc; n_vsr = n_vsr + 1; end
            if (vid_vs !== 1'b1 && p_vs)  begin if (n_vsf < 16) vs_f[n_vsf] = cyc; n_vsf = n_vsf + 1; end
            if (out_frame_stb === 1'b1)   begin if (n_stb < 16) st_t[n_stb] = cyc; n_stb = n_stb + 1; end
            p_hs = (vid_hs === 1'b1);
            p_de = (vid_de === 1'b1);
            p_vs = (vid_vs === 1'b1);
        end
    end

    // ---- analysis -------------------------------------------------------------
    integer HL [0:4095];   // hsync leading edges
    integer HT [0:4095];   // hsync trailing edges
    integer VL [0:15];
    integer VT [0:15];
    integer nHL, nHT, nVL, nVT;

    task measure;
        input [8*40-1:0] name;
        input integer hact, hfp, hsy, hbp;
        input integer vact, vfp, vsy, vbp;
        input integer hpol, vpol;
        input integer tot_h, tot_v;          // CEA totals, written independently
        input integer nframes_cap;
        integer htot, vtot, i, j, ncap, ht0, pi, pt, a0, j0, iVL0, iVL1, iVT0, k;
        integer e_cfg, e_per, e_hsw, e_dew, e_hfp, e_hbp, e_pol, e_vsa, e_vsw, e_vbp, e_act,
                e_vfp, e_vtot, e_fper, e_stb, e_ovf, e_min;
        integer m_hfp, m_hbp, m_vsw, m_vbp, m_vfp, m_vtot, m_hsw, m_dew, m_htot;
        integer hs_pos, vs_pos, nact, last_dr;
        integer ok;
        begin
            h_active = hact; h_fp = hfp; h_sync = hsy; h_bp = hbp;
            v_active = vact; v_fp = vfp; v_sync = vsy; v_bp = vbp;
            hs_pol = hpol; vs_pol = vpol;
            win_x = 2; win_y = 0; win_w = 8; win_h = 8;
            src_x = 0; src_line = 0; h_step = 16'h1000; v_step = 16'h1000; progressive = 0;
            dmode = 0; dfix = 1; dmax = 1; dfirst = 1; dfirst_line = 32'hFFFF;
            htot = hact + hfp + hsy + hbp;
            vtot = vact + vfp + vsy + vbp;
            ncap = nframes_cap * htot * vtot + 4 * htot;

            // reset, let the pipeline start, then capture
            cap = 1'b0;
            @(negedge clk);
            rst = 1'b1;
            repeat (12) @(negedge clk);
            rst = 1'b0;
            repeat (8) @(negedge clk);
            n_hsr = 0; n_hsf = 0; n_der = 0; n_def = 0; n_vsr = 0; n_vsf = 0; n_stb = 0;
            hs_hi = 0; vs_hi = 0; cyc = 0; ovf = 0;
            p_hs = (vid_hs === 1'b1); p_de = (vid_de === 1'b1); p_vs = (vid_vs === 1'b1);
            cap = 1'b1;
            repeat (ncap) @(negedge clk);
            cap = 1'b0;

            // polarity: the idle level is held for most of the time
            hs_pos = (hs_hi * 2 < cyc);
            vs_pos = (vs_hi * 2 < cyc);
            if (hs_pos) begin
                nHL = n_hsr; for (i = 0; i < n_hsr && i < 4096; i = i + 1) HL[i] = hs_r[i];
                nHT = n_hsf; for (i = 0; i < n_hsf && i < 4096; i = i + 1) HT[i] = hs_f[i];
            end else begin
                nHL = n_hsf; for (i = 0; i < n_hsf && i < 4096; i = i + 1) HL[i] = hs_f[i];
                nHT = n_hsr; for (i = 0; i < n_hsr && i < 4096; i = i + 1) HT[i] = hs_r[i];
            end
            if (vs_pos) begin
                nVL = n_vsr; for (i = 0; i < n_vsr && i < 16; i = i + 1) VL[i] = vs_r[i];
                nVT = n_vsf; for (i = 0; i < n_vsf && i < 16; i = i + 1) VT[i] = vs_f[i];
            end else begin
                nVL = n_vsf; for (i = 0; i < n_vsf && i < 16; i = i + 1) VL[i] = vs_f[i];
                nVT = n_vsr; for (i = 0; i < n_vsr && i < 16; i = i + 1) VT[i] = vs_r[i];
            end

            e_cfg = (htot != tot_h) || (vtot != tot_v);      // mode table consistent with the standard
            e_ovf = ovf;
            e_min = (nHL < 4) || (nVL < 2) || (n_der < 2) || (nVT < 1);
            e_per = 0; e_hsw = 0; e_dew = 0; e_hfp = 0; e_hbp = 0;
            e_pol = (hs_pos != hpol) || (vs_pos != vpol);
            e_vsa = 0; e_vsw = 0; e_vbp = 0; e_act = 0; e_vfp = 0; e_vtot = 0; e_fper = 0; e_stb = 0;
            m_hfp = -1; m_hbp = -1; m_vsw = -1; m_vbp = -1; m_vfp = -1; m_vtot = -1; m_hsw = -1;
            m_dew = -1; m_htot = -1;

            if (!e_min && !e_ovf) begin
                // ---- horizontal ----
                m_htot = HL[1] - HL[0];
                for (i = 0; i + 1 < nHL; i = i + 1)
                    if (HL[i+1] - HL[i] != htot) e_per = e_per + 1;
                ht0 = 0;
                while (ht0 < nHT && HT[ht0] < HL[0]) ht0 = ht0 + 1;
                m_hsw = HT[ht0] - HL[0];
                for (i = 0; i < nHL && ht0 + i < nHT; i = i + 1)
                    if (HT[ht0 + i] - HL[i] != hsy) e_hsw = e_hsw + 1;
                m_dew = de_f[0] - de_r[0];
                pi = 0; pt = 0;
                for (j = 0; j < n_der && j < n_def; j = j + 1) begin
                    if (de_f[j] - de_r[j] != hact) e_dew = e_dew + 1;
                    while (pi < nHL && HL[pi] < de_f[j]) pi = pi + 1;
                    if (pi < nHL) begin
                        if (HL[pi] - de_f[j] != hfp) e_hfp = e_hfp + 1;
                        if (j == 0) m_hfp = HL[pi] - de_f[j];
                    end
                    while (pt + 1 < nHT && HT[pt + 1] < de_r[j]) pt = pt + 1;
                    if (pt < nHT && HT[pt] < de_r[j]) begin
                        if (de_r[j] - HT[pt] != hbp) e_hbp = e_hbp + 1;
                        if (j == 0) m_hbp = de_r[j] - HT[pt];
                    end
                end

                // ---- vertical ----
                m_vtot = VL[1] - VL[0];
                if (VL[1] - VL[0] != htot * vtot) e_fper = 1;
                // each vsync edge is also an hsync leading edge
                iVL0 = -1; iVL1 = -1; iVT0 = -1;
                for (i = 0; i < nHL; i = i + 1) begin
                    if (HL[i] == VL[0]) iVL0 = i;
                    if (HL[i] == VL[1]) iVL1 = i;
                    if (HL[i] == VT[0]) iVT0 = i;
                end
                if (iVL0 < 0 || iVL1 < 0 || iVT0 < 0) e_vsa = 1;
                if (!e_vsa) begin
                    m_vsw  = iVT0 - iVL0;
                    m_vtot = iVL1 - iVL0;
                    if (m_vsw != vsy)  e_vsw = 1;
                    if (m_vtot != vtot) e_vtot = 1;
                    // active rows between the end of vsync and the next vsync
                    j0 = 0;
                    while (j0 < n_der && de_r[j0] < VT[0]) j0 = j0 + 1;
                    nact = 0; last_dr = -1;
                    for (j = j0; j < n_der && de_r[j] < VL[1]; j = j + 1) begin
                        nact = nact + 1;
                        if (last_dr >= 0 && de_r[j] - last_dr != htot) e_act = e_act + 1;
                        last_dr = de_r[j];
                    end
                    if (nact != vact) e_act = e_act + 1;
                    if (j0 < n_der) begin
                        a0 = 0;
                        while (a0 < nHL && HL[a0] < de_f[j0]) a0 = a0 + 1;
                        m_vbp = a0 - iVT0;
                        m_vfp = iVL1 - (a0 + nact);
                        if (m_vbp != vbp) e_vbp = 1;
                        if (m_vfp != vfp) e_vfp = 1;
                    end else e_act = e_act + 1;
                end
                // out_frame_stb: one pulse per vsync leading edge, in the same clock
                if (n_stb != nVL) e_stb = 1;
                for (k = 0; k < nVL && k < n_stb; k = k + 1) if (st_t[k] != VL[k]) e_stb = 1;
            end

            ok = !e_cfg && !e_ovf && !e_min && !e_per && !e_hsw && !e_dew && !e_hfp && !e_hbp &&
                 !e_pol && !e_vsa && !e_vsw && !e_vbp && !e_act && !e_vfp && !e_vtot && !e_fper &&
                 !e_stb && err_late == 1'b0 && env.viol_req == 0 && env.viol_read == 0 &&
                 env.row_err == 0 && env.w_err == 0 && env.stb_err == 0 && env.blank_err == 0;
            if (ok) begin
                npass = npass + 1;
                $display("PASS %0s: %0dx%0d total, hsync %0d clk %0s, hfp %0d bp %0d, DE %0d; vsync %0d lines %0s, vfp %0d bp %0d, %0d active rows; edges aligned",
                         name, m_htot, m_vtot, m_hsw, hs_pos ? "positive" : "negative", m_hfp, m_hbp,
                         m_dew, m_vsw, vs_pos ? "positive" : "negative", m_vfp, m_vbp, nact);
            end else begin
                nfail = nfail + 1;
                $display("FAIL %0s: cfg_totals=%0d ovf=%0d too_few_edges=%0d (hs %0d, vs %0d, de %0d) period=%0d hsw=%0d dew=%0d hfp=%0d hbp=%0d pol=%0d (hs_pos=%0d vs_pos=%0d) vs_align=%0d vsw=%0d vbp=%0d act=%0d vfp=%0d vtot=%0d frame_period=%0d stb=%0d err_late=%b viol=%0d/%0d mon: row=%0d w=%0d stb=%0d blank=%0d",
                         name, e_cfg, e_ovf, e_min, nHL, nVL, n_der, e_per, e_hsw, e_dew, e_hfp, e_hbp,
                         e_pol, hs_pos, vs_pos, e_vsa, e_vsw, e_vbp, e_act, e_vfp, e_vtot, e_fper, e_stb,
                         err_late, env.viol_req, env.viol_read, env.row_err, env.w_err,
                         env.stb_err, env.blank_err);
                $display("     measured: htotal %0d hsw %0d hfp %0d hbp %0d dew %0d vsw %0d vbp %0d vfp %0d vtot %0d (configured %0d/%0d/%0d/%0d/%0d, %0d/%0d/%0d/%0d)",
                         m_htot, m_hsw, m_hfp, m_hbp, m_dew, m_vsw, m_vbp, m_vfp, m_vtot, htot, hsy, hfp, hbp, hact, vsy, vbp, vfp, vtot);
                if (failfast) begin
                    $display("DONE tb_timing (failfast)");
                    $finish;
                end
            end
        end
    endtask

    // one CEA mode, in one of three ways
    //   kind 0: exact horizontal numbers, short frame
    //   kind 1: exact vertical numbers, short lines
    //   kind 2: complete mode
    task cea;
        input [8*40-1:0] name;
        input integer kind;
        input integer hact, hfp, hsy, hbp;
        input integer vact, vfp, vsy, vbp;
        input integer hpol, vpol;
        input integer tot_h, tot_v;
        begin
            case (kind)
                0: measure(name, hact, hfp, hsy, hbp, 12, 2, 3, 5, hpol, vpol, tot_h, 22, 4);
                1: measure(name, 40, 6, 6, 8, vact, vfp, vsy, vbp, hpol, vpol, 60, tot_v, 2);
                default: measure(name, hact, hfp, hsy, hbp, vact, vfp, vsy, vbp, hpol, vpol, tot_h, tot_v, 2);
            endcase
        end
    endtask

    task all_modes;
        input integer kind;
        input [8*40-1:0] suffix;
        begin
            cea("720x576p50 H", kind, 720, 12, 64, 68,  576, 5, 5, 39, 0, 0, 864, 625);
            cea("720x480p60 H", kind, 720, 16, 62, 60,  480, 9, 6, 30, 0, 0, 858, 525);
            cea("1280x720p50 H", kind, 1280, 440, 40, 220,  720, 5, 5, 20, 1, 1, 1980, 750);
            cea("1280x720p60 H", kind, 1280, 110, 40, 220,  720, 5, 5, 20, 1, 1, 1650, 750);
            cea("1920x1080p50 H", kind, 1920, 528, 44, 148,  1080, 4, 5, 36, 1, 1, 2640, 1125);
            cea("1920x1080p60 H", kind, 1920, 88, 44, 148,  1080, 4, 5, 36, 1, 1, 2200, 1125);
        end
    endtask

    initial begin
        failfast = $test$plusargs("failfast");
        cap = 1'b0;
        h_active = 48; h_fp = 5; h_sync = 7; h_bp = 9;
        v_active = 20; v_fp = 3; v_sync = 4; v_bp = 6;
        hs_pol = 1; vs_pol = 0;
        win_x = 2; win_y = 0; win_w = 8; win_h = 8; src_x = 0; src_line = 0;
        h_step = 16'h1000; v_step = 16'h1000; progressive = 0;
        dmode = 0; dfix = 1; dmax = 1; dfirst = 1; dfirst_line = 32'hFFFF;
        repeat (4) @(negedge clk);

        // small made-up rasters (all different numbers, so swapped fields are visible)
        measure("tiny A  48+5+7+9 x 20+3+4+6, +hs -vs", 48, 5, 7, 9, 20, 3, 4, 6, 1, 0, 69, 33, 3);
        measure("tiny B  41+2+3+4 x 10+1+2+2, -hs +vs", 41, 2, 3, 4, 10, 1, 2, 2, 0, 1, 50, 15, 4);
        measure("tiny C  40+1+6+1 x 12+1+1+1, +hs +vs", 40, 1, 6, 1, 12, 1, 1, 1, 1, 1, 48, 15, 4);
        measure("tiny D  30+16+2+17 x 9+7+1+8, -hs -vs", 30, 16, 2, 17, 9, 7, 1, 8, 0, 0, 65, 25, 3);

        if ($test$plusargs("full")) begin
            cea("720x576p50 full", 2, 720, 12, 64, 68,  576, 5, 5, 39, 0, 0, 864, 625);
            cea("720x480p60 full", 2, 720, 16, 62, 60,  480, 9, 6, 30, 0, 0, 858, 525);
            cea("1280x720p50 full", 2, 1280, 440, 40, 220,  720, 5, 5, 20, 1, 1, 1980, 750);
            cea("1280x720p60 full", 2, 1280, 110, 40, 220,  720, 5, 5, 20, 1, 1, 1650, 750);
            cea("1920x1080p50 full", 2, 1920, 528, 44, 148,  1080, 4, 5, 36, 1, 1, 2640, 1125);
            cea("1920x1080p60 full", 2, 1920, 88, 44, 148,  1080, 4, 5, 36, 1, 1, 2200, 1125);
        end else begin
            all_modes(0, "");
            cea("720x576p50 V", 1, 720, 12, 64, 68,  576, 5, 5, 39, 0, 0, 864, 625);
            cea("720x480p60 V", 1, 720, 16, 62, 60,  480, 9, 6, 30, 0, 0, 858, 525);
            cea("1280x720p50 V", 1, 1280, 440, 40, 220,  720, 5, 5, 20, 1, 1, 1980, 750);
            cea("1280x720p60 V", 1, 1280, 110, 40, 220,  720, 5, 5, 20, 1, 1, 1650, 750);
            cea("1920x1080p50 V", 1, 1920, 528, 44, 148,  1080, 4, 5, 36, 1, 1, 2640, 1125);
            cea("1920x1080p60 V", 1, 1920, 88, 44, 148,  1080, 4, 5, 36, 1, 1, 2200, 1125);
            cea("720x480p60 full", 2, 720, 16, 62, 60,  480, 9, 6, 30, 0, 0, 858, 525);
        end

        $display("SUMMARY tb_timing: %0d passed, %0d failed", npass, nfail);
        $display("DONE tb_timing");
        $finish;
    end
endmodule
