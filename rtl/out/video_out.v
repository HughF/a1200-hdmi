// video_out - timing generator, line fetcher and nearest-neighbour scaler.
//
// See docs/GATEWARE.md. Files: video_timing.v (raster, sync, DE, window flags),
// video_fetch.v (vertical DDA, bank handover, frame-store requests, err_late),
// video_xdda.v (horizontal DDA, rd_addr) and this top level (output pipeline).
//
// cfg_progressive is the exception to the rule below: it follows its input while the
// raster runs and must be synchronous to clk_pix. The value present in the clock of the
// tick that starts the last window row of a frame applies to the whole next frame (see
// video_fetch.v); a change at any other time takes effect at the following frame.
//
// Configuration: every cfg_* input is quasi-static and is sampled only while the
// raster is not running, i.e. while rst is high and during the 32 clocks after it
// falls. To change a setting: set cfg_*, pulse rst. Changing cfg_* while the raster
// runs has no effect until the next reset. After rst falls the module starts at the
// last line of a frame, so the first complete frame is already correct.
//
// Latency (clk_pix clocks):
//   raster position p (hc == p)  ->  vid_* register output : 6
//   rd_addr (module output)      ->  vid_rgb              : 3
//     rd_addr valid in clock n, rd_data in n+1 (frame store), s_data in n+2,
//     vid_rgb in n+3.
//   vid_de / vid_hs / vid_vs / out_frame_stb leave in the same clock as the pixel
//   that belongs to them; out_frame_stb is high in the clock in which vid_vs first
//   goes active.
//
// Frame-store handshake (see video_fetch.v): rd_req is a one-clock pulse, issued in
// the clock after the first clock of each output line (the "tick"). Legal fill
// latency, counted from the clock in which rd_req is high to the clock in which
// rd_ack is high:
//   first window row of a frame: (vtotal - win_h) * htotal - 2 clocks, because its line
//     is requested early in vertical blanking (>= 20 lines when win_h <= v_active; only
//     right after reset it is (win_y + 1) * htotal - 2);
//   later rows: 1 .. htotal-2 clocks for every row when v_step >= 0.5; (n * htotal - 2)
//     when each source line is shown for n >= 2 rows (v_step <= 0.5).
// Anything slower sets err_late (sticky, cleared by rst); the slow row is shown with the
// previous line, the rules of the frame store (one request at a time, no read of a bank
// being filled) are still kept. After rst the module assumes no fill is outstanding in
// the frame store.
//
// Operating limits (not checked in hardware; tested down to these values):
//   * htotal and vtotal <= 4096, htotal >= 16, h_active + h_fp >= 4;
//   * horizontal blanking (htotal - h_active) >= 8;
//   * pixels of the window beyond h_active are never displayed (clipped by DE).
//
// Outputs are black (vid_rgb == 0) whenever vid_de is low.
module video_out (
    input  wire        clk_pix,
    input  wire        rst,

    input  wire [11:0] cfg_h_active,
    input  wire [11:0] cfg_h_fp,
    input  wire [11:0] cfg_h_sync,
    input  wire [11:0] cfg_h_bp,
    input  wire [11:0] cfg_v_active,
    input  wire [11:0] cfg_v_fp,
    input  wire [11:0] cfg_v_sync,
    input  wire [11:0] cfg_v_bp,
    input  wire        cfg_hs_pol,      // 1 = positive
    input  wire        cfg_vs_pol,      // 1 = positive
    input  wire [11:0] cfg_win_x,
    input  wire [11:0] cfg_win_y,
    input  wire [11:0] cfg_win_w,
    input  wire [11:0] cfg_win_h,
    input  wire [10:0] cfg_src_x,
    input  wire [9:0]  cfg_src_line,
    input  wire [15:0] cfg_h_step,      // unsigned 4.12
    input  wire [15:0] cfg_v_step,      // unsigned 4.12
    input  wire        cfg_progressive,

    output reg  [23:0] vid_rgb,
    output reg         vid_de,
    output reg         vid_hs,
    output reg         vid_vs,
    output reg         out_frame_stb,

    // frame-store read side
    output wire        rd_req,
    output wire [9:0]  rd_line,
    output wire        rd_bank,
    input  wire        rd_ack,
    output wire        rd_sel,
    output wire [10:0] rd_addr,
    input  wire [23:0] rd_data,

    output wire        err_late         // sticky: a line was shown before its rd_ack
);

    wire        prep_go, line_adv, tick, xinit, wx2, cfg_ld;
    wire [11:0] v_last;
    wire        de3, hs3, vs3, fs3, win3;
    wire        row_in;

    video_timing u_timing (
        .clk(clk_pix), .rst(rst),
        .cfg_h_active(cfg_h_active), .cfg_h_fp(cfg_h_fp),
        .cfg_h_sync(cfg_h_sync),     .cfg_h_bp(cfg_h_bp),
        .cfg_v_active(cfg_v_active), .cfg_v_fp(cfg_v_fp),
        .cfg_v_sync(cfg_v_sync),     .cfg_v_bp(cfg_v_bp),
        .cfg_win_x(cfg_win_x),       .cfg_win_w(cfg_win_w),
        .prep_go(prep_go), .line_adv(line_adv), .tick(tick), .v_last(v_last), .cfg_ld(cfg_ld),
        .xinit(xinit), .wx2(wx2),
        .de3(de3), .hs3(hs3), .vs3(vs3), .fs3(fs3), .win3(win3)
    );

    video_fetch u_fetch (
        .clk(clk_pix), .rst(rst),
        .cfg_win_y(cfg_win_y), .cfg_win_h(cfg_win_h),
        .cfg_src_line(cfg_src_line), .cfg_v_step(cfg_v_step),
        .cfg_progressive(cfg_progressive),
        .v_last(v_last), .cfg_ld(cfg_ld), .prep_go(prep_go), .line_adv(line_adv), .tick(tick),
        .rd_req(rd_req), .rd_line(rd_line), .rd_bank(rd_bank), .rd_ack(rd_ack),
        .rd_sel(rd_sel), .row_in(row_in), .err_late(err_late)
    );

    video_xdda u_xdda (
        .clk(clk_pix), .rst(rst), .cfg_ld(cfg_ld),
        .cfg_src_x(cfg_src_x), .cfg_h_step(cfg_h_step),
        .init(xinit), .en(wx2), .rd_addr(rd_addr)
    );

    // ---- output pipeline, stages 4 and 5 ---------------------------------
    reg hs_pol_q, vs_pol_q;
    always @(posedge clk_pix) if (cfg_ld) begin
        hs_pol_q <= cfg_hs_pol;
        vs_pol_q <= cfg_vs_pol;
    end

    // {de, hs, vs, frame strobe, pixel gate} travel together
    reg [4:0]  p4, p5;
    reg [23:0] s_data;
    always @(posedge clk_pix) begin
        p4     <= {de3, hs3, vs3, fs3, win3 & row_in};
        p5     <= p4;
        s_data <= rd_data;
    end

    // ---- stage 6: output registers ---------------------------------------
    always @(posedge clk_pix) begin
        vid_rgb       <= p5[0] ? s_data : 24'd0;
        vid_de        <= p5[4];
        vid_hs        <= p5[3] ~^ hs_pol_q;
        vid_vs        <= p5[2] ~^ vs_pol_q;
        out_frame_stb <= p5[1];
    end

endmodule
