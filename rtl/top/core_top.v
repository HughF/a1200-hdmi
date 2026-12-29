// core_top - vendor-neutral top of the scandoubler: bus snoop, beam sync,
// capture, frame store, output scaler and audio. See docs/GATEWARE.md.
//
// The settings (cfg_* and `mode`) and the control block live one level up, in
// sys_top. `mode` selects one of the fixed output formats in mode_rom. The
// decoded bus slots are passed out so sys_top can pick settings writes from them.
//
// Inputs from the Lisa socket are registered once here (the Gowin wrapper should
// keep these in the I/O cells), then handed to the modules.
module core_top #(
    parameter integer MEM_HZ   = 113_500_000,
    parameter integer RD_EXTRA = 0,
    parameter integer INIT_US  = 200,
    parameter integer SNOOP_DLY = 4     // clk28 cycles of delay on RGA/DRD, see below
) (
    input  wire        clk28,
    input  wire        clk_mem,
    input  wire        clk_pix,
    input  wire        rst,            // asynchronous, active high

    // Lisa socket taps
    input  wire [23:0] rgb_pin,        // {R,G,B}
    input  wire        blank_pin,      // Lisa BLANK: LOW while blanked (it drives the DAC's _BLANK)
    input  wire        cck_pin,
    input  wire [8:1]  rga_pin,
    input  wire [15:0] drd_pin,        // DRD31..DRD16

    // settings (quasi-static)
    input  wire [2:0]  mode,
    input  wire [3:0]  cfg_rga_tap,
    input  wire [3:0]  cfg_dat_tap,
    input  wire [10:0] cfg_h_start,
    input  wire [10:0] cfg_h_width,
    input  wire [9:0]  cfg_v_start,
    input  wire [9:0]  cfg_v_rows,
    input  wire        cfg_field_swap,
    input  wire        cfg_force_prog,
    input  wire        cfg_blank_inv,  // 1 = treat BLANK as high while blanked (bench only)
    input  wire        pix_hold,       // any clock: hold the output stage in reset
                                       // (pixel clock being changed, or mode changing)

    // decoded bus slots (clk28), for cfg_regs
    output wire        reg_stb,
    output wire [8:0]  reg_addr,
    output wire [15:0] reg_data,

    // SDRAM
    output wire        sd_cke, sd_cs_n, sd_ras_n, sd_cas_n, sd_we_n,
    output wire [1:0]  sd_ba,
    output wire [10:0] sd_a,
    output wire [3:0]  sd_dqm,
    output wire [31:0] sd_dq_o,
    output wire        sd_dq_oe,
    input  wire [31:0] sd_dq_i,

    // video to the HDMI transmitter (clk_pix)
    output wire [23:0] vid_rgb,
    output wire        vid_de, vid_hs, vid_vs,
    output wire        out_frame_stb,

    // audio (clk28)
    output wire        i2s_sclk, i2s_lrclk, i2s_sdata,

    // status
    output wire        st_locked,      // clk28
    output wire        st_pal,         // clk28
    output wire        st_interlaced,  // clk28
    output wire        st_frame_stb,   // clk28, for the frame lock
    output wire        st_sd_ready,    // clk_mem
    output wire        st_wr_overrun,  // clk28
    output wire        st_err_late     // clk_pix
);
    wire rst28, rst_pix;
    rst_sync u_rst28  (.clk(clk28),   .rst_in(rst), .rst_out(rst28));
    // The output stage is held in reset until the SDRAM has finished its power-up
    // sequence; otherwise its first line requests go unanswered and count as late.
    wire rst_out_async = rst | ~st_sd_ready | pix_hold;
    rst_sync u_rstpix (.clk(clk_pix), .rst_in(rst_out_async), .rst_out(rst_pix));

    // ---------------------------------------------------------------- input registers
    reg [23:0] rgb_r;
    reg        blank_r, cck_r;
    reg [8:1]  rga_r;
    reg [15:0] drd_r;
    always @(posedge clk28) begin
        rgb_r   <= rgb_pin;
        blank_r <= blank_pin;
        cck_r   <= cck_pin;
        rga_r   <= rga_pin;
        drd_r   <= drd_pin;
    end

    // bus_snoop finds the CCK fall three clocks after it reaches its input (two
    // synchroniser flops and the edge detector). RGA and DRD are delayed here by
    // SNOOP_DLY = 4 clocks, one more than that, so a tap value t samples the pins
    // (t - 1) clocks after the fall was first seen low, i.e. between (t - 1) x 35 ns
    // and t x 35 ns after the true fall:
    //   cfg_rga_tap = 0 : 35 .. 0 ns before the fall (Lisa spec: RGA set-up 30 ns, hold 30 ns)
    //   cfg_dat_tap = 4 : 105 .. 140 ns after the fall (Lisa spec: data out valid from
    //                     90 ns after the fall until 10 ns after the next rise at 140 ns)
    // Both remain settings; the write-data timing of Alice has not been measured.
    reg [SNOOP_DLY*8-1:0]  rga_dl;
    reg [SNOOP_DLY*16-1:0] drd_dl;
    always @(posedge clk28) begin
        rga_dl <= {rga_dl[(SNOOP_DLY-1)*8-1:0],  rga_r};
        drd_dl <= {drd_dl[(SNOOP_DLY-1)*16-1:0], drd_r};
    end
    wire [8:1]  rga_d = rga_dl[SNOOP_DLY*8-1  -: 8];
    wire [15:0] drd_d = drd_dl[SNOOP_DLY*16-1 -: 16];

    // ---------------------------------------------------------------- snoop + beam
    wire        cck_tick;
    bus_snoop u_snoop (
        .clk28(clk28), .rst(rst28),
        .cck_i(cck_r), .rga_i(rga_d), .drd_i(drd_d),
        .cfg_rga_tap(cfg_rga_tap), .cfg_dat_tap(cfg_dat_tap),
        .cck_tick(cck_tick), .cck_ph(), .reg_stb(reg_stb),
        .reg_addr(reg_addr), .reg_data(reg_data));

    wire        line_stb, frame_stb, interlaced, cur_long, pal, locked;
    wire [10:0] hcnt;
    wire [9:0]  vcnt;
    beam_sync u_beam (
        .clk28(clk28), .rst(rst28),
        .reg_stb(reg_stb), .reg_addr(reg_addr),
        .line_stb(line_stb), .hcnt(hcnt), .vcnt(vcnt), .vbl(),
        .frame_stb(frame_stb), .frame_lines(), .interlaced(interlaced),
        .cur_long(cur_long), .pal(pal), .locked(locked));

    assign st_locked    = locked;
    assign st_pal       = pal;
    assign st_frame_stb = frame_stb;

    // ---------------------------------------------------------------- capture
    wire        wr_line_stb, wr_px_stb, wr_line_end, cap_interlaced;
    wire [9:0]  wr_line;
    wire [23:0] wr_px;
    lisa_capture u_cap (
        .clk28(clk28), .rst(rst28),
        .rgb_i(rgb_r), .blank_i(~blank_r ^ cfg_blank_inv),
        .line_stb(line_stb), .hcnt(hcnt), .vcnt(vcnt), .frame_stb(frame_stb),
        .interlaced(interlaced), .cur_long(cur_long), .locked(locked),
        .cfg_h_start(cfg_h_start), .cfg_h_width(cfg_h_width),
        .cfg_v_start(cfg_v_start), .cfg_v_rows(cfg_v_rows),
        .cfg_field_swap(cfg_field_swap), .cfg_force_prog(cfg_force_prog),
        .wr_line_stb(wr_line_stb), .wr_line(wr_line), .wr_px_stb(wr_px_stb),
        .wr_px(wr_px), .wr_line_end(wr_line_end),
        .st_interlaced(cap_interlaced), .st_rows());
    assign st_interlaced = cap_interlaced;

    // ---------------------------------------------------------------- frame store
    wire        rd_req, rd_bank, rd_ack, rd_sel;
    wire [9:0]  rd_line;
    wire [10:0] rd_addr;
    wire [23:0] rd_data;
    framestore #(.CLK_HZ(MEM_HZ), .RD_EXTRA(RD_EXTRA), .INIT_US(INIT_US)) u_fs (
        .clk28(clk28), .clk_mem(clk_mem), .clk_pix(clk_pix), .rst(rst),
        .wr_line_stb(wr_line_stb), .wr_line(wr_line), .wr_px_stb(wr_px_stb),
        .wr_px(wr_px), .wr_line_end(wr_line_end), .wr_overrun(st_wr_overrun),
        .rd_rst(pix_hold),
        .rd_req(rd_req), .rd_line(rd_line), .rd_bank(rd_bank), .rd_ack(rd_ack),
        .rd_sel(rd_sel), .rd_addr(rd_addr), .rd_data(rd_data),
        .cfg_line_words(cfg_h_width),
        .sd_cke(sd_cke), .sd_cs_n(sd_cs_n), .sd_ras_n(sd_ras_n), .sd_cas_n(sd_cas_n),
        .sd_we_n(sd_we_n), .sd_ba(sd_ba), .sd_a(sd_a), .sd_dqm(sd_dqm),
        .sd_dq_o(sd_dq_o), .sd_dq_oe(sd_dq_oe), .sd_dq_i(sd_dq_i),
        .sd_ready(st_sd_ready));

    // ---------------------------------------------------------------- output
    wire [11:0] m_ha, m_hf, m_hs, m_hb, m_va, m_vf, m_vs, m_vb, m_wx, m_wy, m_ww, m_wh;
    wire        m_hp, m_vp;
    wire [10:0] m_sx;
    wire [9:0]  m_sl;
    wire [15:0] m_hstep, m_vstep;
    mode_rom u_mode (
        .mode(mode),
        .h_active(m_ha), .h_fp(m_hf), .h_sync(m_hs), .h_bp(m_hb),
        .v_active(m_va), .v_fp(m_vf), .v_sync(m_vs), .v_bp(m_vb),
        .hs_pol(m_hp), .vs_pol(m_vp),
        .win_x(m_wx), .win_y(m_wy), .win_w(m_ww), .win_h(m_wh),
        .src_x(m_sx), .src_line(m_sl), .h_step(m_hstep), .v_step(m_vstep));

    // video_out samples its settings only around reset, so the progressive flag
    // is taken as it stands when the output is (re)started.
    wire progressive_pix;
    sync2 #(.W(1)) u_prog (.clk(clk_pix), .d(~cap_interlaced), .q(progressive_pix));

    video_out u_out (
        .clk_pix(clk_pix), .rst(rst_pix),
        .cfg_h_active(m_ha), .cfg_h_fp(m_hf), .cfg_h_sync(m_hs), .cfg_h_bp(m_hb),
        .cfg_v_active(m_va), .cfg_v_fp(m_vf), .cfg_v_sync(m_vs), .cfg_v_bp(m_vb),
        .cfg_hs_pol(m_hp), .cfg_vs_pol(m_vp),
        .cfg_win_x(m_wx), .cfg_win_y(m_wy), .cfg_win_w(m_ww), .cfg_win_h(m_wh),
        .cfg_src_x(m_sx), .cfg_src_line(m_sl),
        .cfg_h_step(m_hstep), .cfg_v_step(m_vstep),
        .cfg_progressive(progressive_pix),
        .vid_rgb(vid_rgb), .vid_de(vid_de), .vid_hs(vid_hs), .vid_vs(vid_vs),
        .out_frame_stb(out_frame_stb),
        .rd_req(rd_req), .rd_line(rd_line), .rd_bank(rd_bank), .rd_ack(rd_ack),
        .rd_sel(rd_sel), .rd_addr(rd_addr), .rd_data(rd_data),
        .err_late(st_err_late));

    // ---------------------------------------------------------------- audio
    wire signed [15:0] au_l, au_r;
    paula_audio u_paula (
        .clk28(clk28), .rst(rst28),
        .cck_tick(cck_tick), .reg_stb(reg_stb), .reg_addr(reg_addr), .reg_data(reg_data),
        .left(au_l), .right(au_r));
    audio_out u_aout (
        .clk28(clk28), .rst(rst28),
        .cck_tick(cck_tick), .left(au_l), .right(au_r), .pal(pal),
        .pcm_l(), .pcm_r(), .pcm_stb(),
        .i2s_sclk(i2s_sclk), .i2s_lrclk(i2s_lrclk), .i2s_sdata(i2s_sdata));
endmodule
