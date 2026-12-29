// sys_top - vendor-neutral system: core_top (picture and sound path) plus the
// settings block (cfg_regs) and the control block (ctrl: I2C set-up of the
// ADV7513 and Si5351, frame lock).
//
// Settings come from the Amiga through cfg_regs. `mode` and the capture
// settings are in the clk28 domain and feed logic in other domains; that is
// safe because they only change on a cfg_regs commit, and every commit holds
// the output stage in reset (pix_hold) for HOLD_TICKS clk28 cycles while they
// settle. ctrl adds its own hold while the pixel clock is being reprogrammed.
//
// A commit that changes the capture window while a frame is being captured can
// leave one damaged frame in the frame store; it is overwritten by the next.
module sys_top #(
    parameter integer MEM_HZ     = 113_500_000,
    parameter integer RD_EXTRA   = 0,
    parameter integer INIT_US    = 200,
    parameter integer HOLD_TICKS = 4096,     // output held in reset after a commit
    // 8 input lines, in units of 32 clk28 ticks. Provisional: set on the bench.
    parameter [15:0]  D_LOCK_PHASE = 16'd454
) (
    input  wire        clk28,
    input  wire        clk_mem,
    input  wire        clk_pix,
    input  wire        rst,            // asynchronous, active high

    input  wire [23:0] rgb_pin,
    input  wire        blank_pin,
    input  wire        cck_pin,
    input  wire [8:1]  rga_pin,
    input  wire [15:0] drd_pin,

    output wire        sd_cke, sd_cs_n, sd_ras_n, sd_cas_n, sd_we_n,
    output wire [1:0]  sd_ba,
    output wire [10:0] sd_a,
    output wire [3:0]  sd_dqm,
    output wire [31:0] sd_dq_o,
    output wire        sd_dq_oe,
    input  wire [31:0] sd_dq_i,

    output wire [23:0] vid_rgb,
    output wire        vid_de, vid_hs, vid_vs,
    output wire        i2s_sclk, i2s_lrclk, i2s_sdata,

    // I2C to the ADV7513 and Si5351 (oe = pull the line low)
    output wire        scl_oe, sda_oe,
    input  wire        scl_i, sda_i,
    input  wire        hpd_i, int_i,

    output wire [3:0]  cfg_cap_phase,  // capture clock phase setting, for the PLL (clk28)
    output wire        cfg_dvi,        // DVI output wanted (no packets, no sound)
    output wire        cfg_audio_adc,  // take sound from the ADC instead of i2s_* above

    output wire        st_locked, st_pal, st_interlaced, st_sd_ready,
    output wire        st_wr_overrun, st_err_late,
    output wire        st_hpd, st_ready, st_frame_locked, st_free_run,
    output wire        st_i2c_err, st_seq_err
);
    wire rst28;
    rst_sync u_rst28 (.clk(clk28), .rst_in(rst), .rst_out(rst28));

    wire        reg_stb;
    wire [8:0]  reg_addr;
    wire [15:0] reg_data;

    wire [2:0]  mode;
    wire [3:0]  cfg_rga_tap, cfg_dat_tap;
    wire [10:0] cfg_h_start, cfg_h_width;
    wire [9:0]  cfg_v_start, cfg_v_rows;
    wire        cfg_field_swap, cfg_force_prog, cfg_wide, cfg_blank_inv, commit_stb;
    wire [15:0] cfg_lock_phase;
    cfg_regs #(.D_LOCK_PHASE(D_LOCK_PHASE)) u_cfg (
        .clk(clk28), .rst(rst28),
        .reg_stb(reg_stb), .reg_addr(reg_addr), .reg_data(reg_data),
        .mode(mode), .cfg_rga_tap(cfg_rga_tap), .cfg_dat_tap(cfg_dat_tap),
        .cfg_h_start(cfg_h_start), .cfg_h_width(cfg_h_width),
        .cfg_v_start(cfg_v_start), .cfg_v_rows(cfg_v_rows),
        .cfg_field_swap(cfg_field_swap), .cfg_force_prog(cfg_force_prog),
        .cfg_wide(cfg_wide), .cfg_lock_phase(cfg_lock_phase),
        .cfg_dvi(cfg_dvi), .cfg_audio_adc(cfg_audio_adc), .cfg_blank_inv(cfg_blank_inv),
        .cfg_cap_phase(cfg_cap_phase),
        .commit_stb(commit_stb));

    // hold the output stage in reset for a while after every commit
    reg [15:0] hold_cnt;
    reg        hold_cfg;
    always @(posedge clk28) begin
        if (rst28) begin hold_cnt <= 16'd0; hold_cfg <= 1'b0; end
        else if (commit_stb) begin hold_cnt <= HOLD_TICKS; hold_cfg <= 1'b1; end
        else if (hold_cnt != 16'd0) hold_cnt <= hold_cnt - 16'd1;
        else hold_cfg <= 1'b0;
    end

    wire pix_rst_req, st_frame_stb, out_frame_stb;
    reg  pix_hold;
    always @(posedge clk28) pix_hold <= hold_cfg | pix_rst_req;

    core_top #(.MEM_HZ(MEM_HZ), .RD_EXTRA(RD_EXTRA), .INIT_US(INIT_US)) u_core (
        .clk28(clk28), .clk_mem(clk_mem), .clk_pix(clk_pix), .rst(rst),
        .rgb_pin(rgb_pin), .blank_pin(blank_pin), .cck_pin(cck_pin),
        .rga_pin(rga_pin), .drd_pin(drd_pin),
        .mode(mode), .cfg_rga_tap(cfg_rga_tap), .cfg_dat_tap(cfg_dat_tap),
        .cfg_h_start(cfg_h_start), .cfg_h_width(cfg_h_width),
        .cfg_v_start(cfg_v_start), .cfg_v_rows(cfg_v_rows),
        .cfg_field_swap(cfg_field_swap), .cfg_force_prog(cfg_force_prog),
        .cfg_blank_inv(cfg_blank_inv), .pix_hold(pix_hold),
        .reg_stb(reg_stb), .reg_addr(reg_addr), .reg_data(reg_data),
        .sd_cke(sd_cke), .sd_cs_n(sd_cs_n), .sd_ras_n(sd_ras_n), .sd_cas_n(sd_cas_n),
        .sd_we_n(sd_we_n), .sd_ba(sd_ba), .sd_a(sd_a), .sd_dqm(sd_dqm),
        .sd_dq_o(sd_dq_o), .sd_dq_oe(sd_dq_oe), .sd_dq_i(sd_dq_i),
        .vid_rgb(vid_rgb), .vid_de(vid_de), .vid_hs(vid_hs), .vid_vs(vid_vs),
        .out_frame_stb(out_frame_stb),
        .i2s_sclk(i2s_sclk), .i2s_lrclk(i2s_lrclk), .i2s_sdata(i2s_sdata),
        .st_locked(st_locked), .st_pal(st_pal), .st_interlaced(st_interlaced),
        .st_frame_stb(st_frame_stb), .st_sd_ready(st_sd_ready),
        .st_wr_overrun(st_wr_overrun), .st_err_late(st_err_late));

    ctrl u_ctrl (
        .clk28(clk28), .rst(rst28),
        .scl_oe(scl_oe), .sda_oe(sda_oe), .scl_i(scl_i), .sda_i(sda_i),
        .mode(mode), .cfg_wide(cfg_wide), .cfg_dvi(cfg_dvi), .cfg_audio_adc(cfg_audio_adc),
        .cfg_lock_phase({cfg_lock_phase, 5'd0}),
        .hpd_i(hpd_i), .int_i(int_i),
        .in_frame_stb(st_frame_stb), .in_locked(st_locked),
        .clk_pix(clk_pix), .out_frame_stb_pix(out_frame_stb),
        .pix_rst_req(pix_rst_req),
        .st_hpd(st_hpd), .st_ready(st_ready), .st_frame_locked(st_frame_locked),
        .st_free_run(st_free_run), .st_i2c_err(st_i2c_err), .st_seq_err(st_seq_err),
        .dbg_trim());
endmodule
