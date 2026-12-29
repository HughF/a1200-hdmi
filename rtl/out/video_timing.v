// video_timing - output timing generator for video_out (clk_pix domain).
//
// Produces the raster (hc, vc), the line tick that drives the line fetcher, and
// the registered horizontal/vertical flags. Nothing here touches pixel data.
//
// Pipeline, counting clocks after the clock in which hc holds position p:
//   p+0  hc, vc registers
//   p+1  equality events against registered constants (e_*)
//   p+2  set/clear flags (hde2, hs2, vs2, fs2, wx2)
//   p+3  de3 hs3 vs3 fs3 win3   <- outputs of this module
//
// The raster starts at the LAST line of a frame (vc = vtotal-1) so that the
// first tick already requests the source line for output line 0. Start-up takes
// 32 clocks after rst falls: the derived constants settle, then the fetcher is
// told to prepare line 0 (prep_go), then the counters run.
//
// Limits: htotal and vtotal at most 4096; h_active + h_fp >= 1; the picture
// window must end at least 4 pixels before htotal (see video_out.v).
module video_timing (
    input  wire        clk,
    input  wire        rst,
    input  wire [11:0] cfg_h_active,
    input  wire [11:0] cfg_h_fp,
    input  wire [11:0] cfg_h_sync,
    input  wire [11:0] cfg_h_bp,
    input  wire [11:0] cfg_v_active,
    input  wire [11:0] cfg_v_fp,
    input  wire [11:0] cfg_v_sync,
    input  wire [11:0] cfg_v_bp,
    input  wire [11:0] cfg_win_x,
    input  wire [11:0] cfg_win_w,

    output reg         prep_go,   // one pulse during start-up: prepare line 0
    output reg         line_adv,  // high in the last clock of every line (and once before run)
    output reg         tick,      // high in the first clock (hc == 0) of every line
    output reg  [11:0] v_last,    // vtotal - 1
    output wire        cfg_ld,    // high until the counters start: cfg_* are sampled meanwhile

    output reg         xinit,     // stage 1: position == win_x
    output reg         wx2,       // stage 2: position inside [win_x, win_x + win_w)

    output reg         de3,       // stage 3: display enable
    output reg         hs3,       // stage 3: hsync, active high
    output reg         vs3,       // stage 3: vsync, active high
    output reg         fs3,       // stage 3: one clock at the start of vsync
    output reg         win3       // stage 3: inside window horizontally and inside DE
);

    reg        run;
    reg [4:0]  wc;
    assign cfg_ld = ~run;

    // ---- configuration, registered once -----------------------------------
    // Sampled only until the counters start, so a change while rst is asserted
    // (or during the 32-clock warm-up) takes effect and nothing changes mid-frame.
    reg [11:0] c_hact, c_hfp, c_hsy, c_hbp;
    reg [11:0] c_vact, c_vfp, c_vsy, c_vbp;
    reg [11:0] c_wx, c_ww;
    always @(posedge clk) if (!run) begin
        c_hact <= cfg_h_active;  c_hfp <= cfg_h_fp;   c_hsy <= cfg_h_sync;  c_hbp <= cfg_h_bp;
        c_vact <= cfg_v_active;  c_vfp <= cfg_v_fp;   c_vsy <= cfg_v_sync;  c_vbp <= cfg_v_bp;
        c_wx   <= cfg_win_x;     c_ww  <= cfg_win_w;
    end

    // ---- derived constants, one addition per stage ------------------------
    reg [12:0] k_hss, k_vss, k_wxe;   // hsync start, vsync start line, window end
    reg [12:0] k_hse, k_vse;          // hsync end, vsync end line
    reg [12:0] k_htot, k_vtot;        // totals
    reg [11:0] k_htm2;                // htotal - 2
    always @(posedge clk) if (!run) begin
        k_hss  <= {1'b0, c_hact} + {1'b0, c_hfp};
        k_vss  <= {1'b0, c_vact} + {1'b0, c_vfp};
        k_wxe  <= {1'b0, c_wx}   + {1'b0, c_ww};
        k_hse  <= k_hss + {1'b0, c_hsy};
        k_vse  <= k_vss + {1'b0, c_vsy};
        k_htot <= k_hse + {1'b0, c_hbp};
        k_vtot <= k_vse + {1'b0, c_vbp};
        k_htm2 <= k_htot[11:0] - 12'd2;
        v_last <= k_vtot[11:0] - 12'd1;
    end

    // ---- start-up sequencing ----------------------------------------------
    always @(posedge clk) begin
        if (rst) begin
            wc  <= 5'd0;
            run <= 1'b0;
        end else if (!run) begin
            if (wc == 5'd31) run <= 1'b1;
            else             wc  <= wc + 5'd1;
        end
    end
    always @(posedge clk) prep_go <= ~rst & ~run & (wc == 5'd12);

    // ---- raster -----------------------------------------------------------
    reg [11:0] hc;
    reg [11:0] vc;
    reg        vc_last_q;

    // line_adv is high in the clock where hc == htotal-1; before run it is
    // pulsed once (wc == 31) so the fetcher's line counter steps to line 1.
    wire adv_pre = ~run & (wc == 5'd30);
    wire adv_hc  =  run & (hc == k_htm2);
    always @(posedge clk) line_adv <= ~rst & (adv_pre | adv_hc);
    always @(posedge clk) tick     <= ~rst & line_adv;

    always @(posedge clk) begin
        if (!run)          hc <= 12'd0;
        else if (line_adv) hc <= 12'd0;
        else               hc <= hc + 12'd1;
    end

    always @(posedge clk) vc_last_q <= (vc == v_last);
    always @(posedge clk) begin
        if (!run)          vc <= v_last;
        else if (line_adv) vc <= vc_last_q ? 12'd0 : vc + 12'd1;
    end

    // ---- stage 1: events at hc == constant ---------------------------------
    wire [12:0] hcx = {1'b0, hc};
    reg e_first, e_dee, e_hss, e_hse, e_wxe;
    always @(posedge clk) begin
        e_first <= tick;
        e_dee   <= run & (hcx == {1'b0, c_hact});
        e_hss   <= run & (hcx == k_hss);
        e_hse   <= run & (hcx == k_hse);
        xinit   <= run & (hcx == {1'b0, c_wx});
        e_wxe   <= run & (hcx == k_wxe);
    end

    // ---- line-level flags from vc (stable for the whole line) -------------
    reg vde_q, vs_ge, vs_lt, vs_line;
    wire [12:0] vcx = {1'b0, vc};
    always @(posedge clk) begin
        vde_q   <= (vcx < {1'b0, c_vact});
        vs_ge   <= (vcx >= k_vss);
        vs_lt   <= (vcx <  k_vse);
        vs_line <= vs_ge & vs_lt;
    end

    // ---- stage 2: flags ------------------------------------------------------
    reg hde2, hs2, vs2, fs2;
    always @(posedge clk) begin
        if (!run) begin
            hde2 <= 1'b0;
            hs2  <= 1'b0;
            vs2  <= 1'b0;
            fs2  <= 1'b0;
            wx2  <= 1'b0;
        end else begin
            hde2 <= e_dee   ? 1'b0 : e_first ? 1'b1 : hde2;
            hs2  <= e_hse   ? 1'b0 : e_hss   ? 1'b1 : e_first ? 1'b0 : hs2;
            wx2  <= e_wxe   ? 1'b0 : xinit   ? 1'b1 : e_first ? 1'b0 : wx2;
            // vsync changes on the hsync leading edge, so the two are aligned
            if (e_hss) vs2 <= vs_line;
            fs2  <= e_hss & vs_line & ~vs2;
        end
    end

    // ---- stage 3 -------------------------------------------------------------
    always @(posedge clk) begin
        de3  <= hde2 & vde_q;
        hs3  <= hs2;
        vs3  <= vs2;
        fs3  <= fs2;
        win3 <= wx2 & hde2 & vde_q;
    end

endmodule
