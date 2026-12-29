// a1200hdmi_top - Gowin GW2A-LV18PG256 wrapper around sys_top: PLLs, SDRAM clock
// and data pins, reset. Pin constraints (.cst) wait for the schematic.
//
// PLLs (both from Lisa's C28OUT, 28.375 MHz PAL / 28.636 MHz NTSC):
//   u_pll_cap : CLKOUTP = 28 MHz capture clock. Its phase is the cfg_cap_phase
//               setting, 22.5 degree (2.2 ns) steps. Lisa's video changes within
//               10 ns of the FALLING edge of C28OUT, so the sample point belongs
//               near the rising edge. Inside the FPGA the clock reaches the input
//               flops about 3 to 4 ns later than the data does (clock pad, PLL and
//               clock net against the data pad; place-and-route figures), so the
//               default is 15 (-22.5 degrees, 2.2 ns early). To be trimmed on the
//               bench. Changing the phase may glitch clk28 once.
//   u_pll_mem : CLKOUT = MEM_MULT x 28 MHz for the SDRAM controller,
//               CLKOUTP = the same clock with a static phase for the SDRAM CLK pin.
module a1200hdmi_top #(
    parameter integer MEM_MULT = 4              // 4 -> 113.5 MHz, 5 -> 141.9 MHz
) (
    // Lisa socket, through the 74LVC16244 buffers
    input  wire        c28out,         // to the capture PLL, on that PLL's own input pad
    input  wire        c28out_mem,     // the same clock through a second buffer channel,
                                       // on the memory PLL's own input pad
    input  wire [23:0] lisa_rgb,       // {R,G,B}
    input  wire        lisa_blank,
    input  wire        lisa_cck,
    input  wire [8:1]  lisa_rga,
    input  wire [15:0] lisa_drd,       // DRD31..DRD16
    // pixel clock from the Si5351
    input  wire        clk_pix_in,
    // SDRAM
    output wire        sd_clk,
    output wire        sd_cke, sd_cs_n, sd_ras_n, sd_cas_n, sd_we_n,
    output wire [1:0]  sd_ba,
    output wire [10:0] sd_a,
    output wire [3:0]  sd_dqm,
    inout  wire [31:0] sd_dq,
    // ADV7513
    output wire        vid_clk,
    output wire [23:0] vid_d,
    output wire        vid_de, vid_hs, vid_vs,
    output wire        i2s_sclk, i2s_lrclk, i2s_sdata,
    output wire        adv_mclk,       // not used: the ADV7513 makes its own (held low)
    output wire        adv_pd,         // power down, held low (chip on)
    // PCM1808 fallback audio, ADC is clock master
    input  wire        adc_bck, adc_lrck, adc_dout,
    // I2C to the ADV7513 and Si5351 (open drain, external pull-ups), hot plug, interrupt
    inout  wire        i2c_scl, i2c_sda,
    input  wire        adv_hpd, adv_int,
    // misc
    output wire [3:0]  led
);
    localparam integer MEM_HZ = MEM_MULT * 28_375_160;

    wire clk28, lock_cap;
    wire [3:0] cap_phase;
    rPLL #(.FCLKIN("28.375"), .IDIV_SEL(0), .FBDIV_SEL(0), .ODIV_SEL(32),
           .PSDA_SEL("1111"), .DUTYDA_SEL("0111"), .DYN_DA_EN("true"),
           .CLKFB_SEL("internal"), .DEVICE("GW2A-18C"))
    u_pll_cap (.CLKIN(c28out), .CLKFB(1'b0), .RESET(1'b0), .RESET_P(1'b0),
               .FBDSEL(6'd0), .IDSEL(6'd0), .ODSEL(6'd0),
               .PSDA(cap_phase), .DUTYDA(cap_phase + 4'd8), .FDLY(4'b1111),
               .CLKOUT(), .CLKOUTP(clk28), .CLKOUTD(), .CLKOUTD3(), .LOCK(lock_cap));

    wire clk_mem, clk_mem_p, lock_mem;
    rPLL #(.FCLKIN("28.375"), .IDIV_SEL(0), .FBDIV_SEL(MEM_MULT - 1),
           .ODIV_SEL(MEM_MULT == 4 ? 8 : 4),
           .PSDA_SEL("1000"), .DUTYDA_SEL("1000"), .DYN_DA_EN("false"),
           .CLKFB_SEL("internal"), .DEVICE("GW2A-18C"))
    u_pll_mem (.CLKIN(c28out_mem), .CLKFB(1'b0), .RESET(1'b0), .RESET_P(1'b0),
               .FBDSEL(6'd0), .IDSEL(6'd0), .ODSEL(6'd0),
               .PSDA(4'd0), .DUTYDA(4'd0), .FDLY(4'd0),
               .CLKOUT(clk_mem), .CLKOUTP(clk_mem_p), .CLKOUTD(), .CLKOUTD3(), .LOCK(lock_mem));

    wire rst = ~(lock_cap & lock_mem);

    // clock forwarding through output DDR cells
    ODDR u_sdclk (.D0(1'b1), .D1(1'b0), .TX(1'b0), .CLK(clk_mem_p), .Q0(sd_clk), .Q1());
    ODDR u_vclk  (.D0(1'b0), .D1(1'b1), .TX(1'b0), .CLK(clk_pix_in), .Q0(vid_clk), .Q1());

    wire [31:0] sd_dq_o, sd_dq_i;
    wire        sd_dq_oe;
    genvar g;
    generate for (g = 0; g < 32; g = g + 1) begin : dq
        IOBUF u_io (.O(sd_dq_i[g]), .IO(sd_dq[g]), .I(sd_dq_o[g]), .OEN(~sd_dq_oe));
    end endgenerate

    wire scl_oe, sda_oe, scl_i, sda_i;
    IOBUF u_scl (.O(scl_i), .IO(i2c_scl), .I(1'b0), .OEN(~scl_oe));
    IOBUF u_sda (.O(sda_i), .IO(i2c_sda), .I(1'b0), .OEN(~sda_oe));

    // Sound source: rebuilt Paula, or the ADC passed straight through. The ADC's
    // clocks are not related to clk28; the ADV7513 measures the rate itself.
    wire core_sclk, core_lrclk, core_sdata, audio_adc;
    assign i2s_sclk  = audio_adc ? adc_bck  : core_sclk;
    assign i2s_lrclk = audio_adc ? adc_lrck : core_lrclk;
    assign i2s_sdata = audio_adc ? adc_dout : core_sdata;
    assign adv_mclk  = 1'b0;
    assign adv_pd    = 1'b0;

    wire st_locked, st_sd_ready, st_wr_overrun, st_err_late, st_ready, st_frame_locked, st_i2c_err, st_seq_err;
    sys_top #(.MEM_HZ(MEM_HZ)) u_sys (
        .clk28(clk28), .clk_mem(clk_mem), .clk_pix(clk_pix_in), .rst(rst),
        .rgb_pin(lisa_rgb), .blank_pin(lisa_blank), .cck_pin(lisa_cck),
        .rga_pin(lisa_rga), .drd_pin(lisa_drd),
        .sd_cke(sd_cke), .sd_cs_n(sd_cs_n), .sd_ras_n(sd_ras_n), .sd_cas_n(sd_cas_n),
        .sd_we_n(sd_we_n), .sd_ba(sd_ba), .sd_a(sd_a), .sd_dqm(sd_dqm),
        .sd_dq_o(sd_dq_o), .sd_dq_oe(sd_dq_oe), .sd_dq_i(sd_dq_i),
        .vid_rgb(vid_d), .vid_de(vid_de), .vid_hs(vid_hs), .vid_vs(vid_vs),
        .i2s_sclk(core_sclk), .i2s_lrclk(core_lrclk), .i2s_sdata(core_sdata),
        .scl_oe(scl_oe), .sda_oe(sda_oe), .scl_i(scl_i), .sda_i(sda_i),
        .hpd_i(adv_hpd), .int_i(adv_int), .cfg_cap_phase(cap_phase), .cfg_dvi(), .cfg_audio_adc(audio_adc),
        .st_locked(st_locked), .st_pal(), .st_interlaced(), .st_sd_ready(st_sd_ready),
        .st_wr_overrun(st_wr_overrun), .st_err_late(st_err_late),
        .st_hpd(), .st_ready(st_ready), .st_frame_locked(st_frame_locked), .st_free_run(),
        .st_i2c_err(st_i2c_err), .st_seq_err(st_seq_err));

    // led3 fault, led2 frame lock, led1 Amiga sync found, led0 HDMI chips programmed and SDRAM up
    assign led = {st_err_late | st_wr_overrun | st_i2c_err | st_seq_err,
                  st_frame_locked, st_locked, st_ready & st_sd_ready};
endmodule
