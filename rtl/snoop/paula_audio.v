// paula_audio - register-accurate copy of Paula's four audio channels.
//
// Contract: docs/GATEWARE.md, section "paula_audio".  Driven only by the
// snooped register bus (reg_stb/reg_addr/reg_data) and cck_tick.
//
// Registers decoded (reg_addr is the byte offset):
//   $096 DMACON  write, SET/CLR in bit 15: DMAEN (bit 9) and AUD0EN..AUD3EN (bits 0-3)
//   $09C INTREQ  write, SET/CLR in bit 15: audio bits 7-10 (AUD0..AUD3)
//   $09E ADKCON  write, SET/CLR in bit 15: bits 7-0
//                  bit0 USE0V1  bit1 USE1V2  bit2 USE2V3  bit3 USE3VN
//                  bit4 USE0P1  bit5 USE1P2  bit6 USE2P3  bit7 USE3PN
//   AUDxPER $0A6/$0B6/$0C6/$0D6   AUDxVOL $0A8/$0B8/$0C8/$0D8
//   AUDxDAT $0AA/$0BA/$0CA/$0DA
// Everything else (AUDxLCH/LCL/LEN, colour registers, idle $1FE, ...) is ignored.
//
// A channel plays only if DMACON.DMAEN and its AUDxEN are both set (DMA mode),
// otherwise it runs in interrupt-driven mode (see paula_chan).  The channel
// sets its own INTREQ bit each time it takes a word; software clears it.  If a
// register write and a channel set land on the same clock, the set wins.
// reg_stb and cck_tick in the same cycle: the tick sees the state before the
// write.
//
// Output: left = channels 0 + 3, right = channels 1 + 2.  Per channel
// product = signed sample (-128..127) * volume (0..64; volume register values
// 64..127 count as 64).  The sum of two channels (-16384..16256) is multiplied
// by two, which uses the full 16 bit range and cannot clip
// (-128*64*2*2 = -32768).  left/right update on cck_tick from the channel
// registers as they are before that tick's own state changes, i.e. they lag
// the channel output by one tick.  A channel being used as a modulator
// (ADKCON attach bit set, including USE3VN/USE3PN for channel 3) is silent.

module paula_audio (
    input  wire        clk28,
    input  wire        rst,

    input  wire        cck_tick,
    input  wire        reg_stb,
    input  wire [8:0]  reg_addr,
    input  wire [15:0] reg_data,

    output reg  signed [15:0] left,
    output reg  signed [15:0] right
);

    localparam [8:0] A_DMACON = 9'h096;
    localparam [8:0] A_INTREQ = 9'h09C;
    localparam [8:0] A_ADKCON = 9'h09E;

    reg [4:0] dmacon;   // {DMAEN, AUD3EN, AUD2EN, AUD1EN, AUD0EN}
    reg [3:0] intreq;   // AUD3..AUD0
    reg [7:0] adkcon;

    wire wr_dmacon = reg_stb && (reg_addr == A_DMACON);
    wire wr_intreq = reg_stb && (reg_addr == A_INTREQ);
    wire wr_adkcon = reg_stb && (reg_addr == A_ADKCON);

    wire [3:0] irq_set;
    wire [3:0] wr_per, wr_vol, wr_dat;
    wire [3:0] dma_on;

    genvar g;
    generate
        for (g = 0; g < 4; g = g + 1) begin : decode
            assign wr_per[g] = reg_stb && (reg_addr == (9'h0A6 + 9'h010 * g));
            assign wr_vol[g] = reg_stb && (reg_addr == (9'h0A8 + 9'h010 * g));
            assign wr_dat[g] = reg_stb && (reg_addr == (9'h0AA + 9'h010 * g));
            assign dma_on[g] = dmacon[4] && dmacon[g];
        end
    endgenerate

    always @(posedge clk28) begin
        if (rst) begin
            dmacon <= 5'd0;
            intreq <= 4'd0;
            adkcon <= 8'd0;
        end else begin
            if (wr_dmacon) begin
                if (reg_data[15]) dmacon <= dmacon |  {reg_data[9], reg_data[3:0]};
                else              dmacon <= dmacon & ~{reg_data[9], reg_data[3:0]};
            end
            if (wr_adkcon) begin
                if (reg_data[15]) adkcon <= adkcon |  reg_data[7:0];
                else              adkcon <= adkcon & ~reg_data[7:0];
            end
            if (wr_intreq) begin
                if (reg_data[15]) intreq <= (intreq |  reg_data[10:7]) | irq_set;
                else              intreq <= (intreq & ~reg_data[10:7]) | irq_set;
            end else begin
                intreq <= intreq | irq_set;
            end
        end
    end

    // Modulation links: channel g writes channel g+1.
    wire [3:0]  mvwe, mpwe;
    wire [15:0] mdat0, mdat1, mdat2, mdat3;
    wire signed [14:0] prod0, prod1, prod2, prod3;

    paula_chan ch0 (
        .clk28(clk28), .rst(rst), .tick(cck_tick),
        .wr_per(wr_per[0]), .wr_vol(wr_vol[0]), .wr_dat(wr_dat[0]), .wdata(reg_data),
        .dma_on(dma_on[0]), .irq_pend(intreq[0]),
        .att_vol(adkcon[0]), .att_per(adkcon[4]),
        .m_vol_we(1'b0), .m_per_we(1'b0), .m_data(16'd0),
        .irq_set(irq_set[0]), .mod_vol_we(mvwe[0]), .mod_per_we(mpwe[0]), .mod_data(mdat0),
        .prod(prod0));

    paula_chan ch1 (
        .clk28(clk28), .rst(rst), .tick(cck_tick),
        .wr_per(wr_per[1]), .wr_vol(wr_vol[1]), .wr_dat(wr_dat[1]), .wdata(reg_data),
        .dma_on(dma_on[1]), .irq_pend(intreq[1]),
        .att_vol(adkcon[1]), .att_per(adkcon[5]),
        .m_vol_we(mvwe[0]), .m_per_we(mpwe[0]), .m_data(mdat0),
        .irq_set(irq_set[1]), .mod_vol_we(mvwe[1]), .mod_per_we(mpwe[1]), .mod_data(mdat1),
        .prod(prod1));

    paula_chan ch2 (
        .clk28(clk28), .rst(rst), .tick(cck_tick),
        .wr_per(wr_per[2]), .wr_vol(wr_vol[2]), .wr_dat(wr_dat[2]), .wdata(reg_data),
        .dma_on(dma_on[2]), .irq_pend(intreq[2]),
        .att_vol(adkcon[2]), .att_per(adkcon[6]),
        .m_vol_we(mvwe[1]), .m_per_we(mpwe[1]), .m_data(mdat1),
        .irq_set(irq_set[2]), .mod_vol_we(mvwe[2]), .mod_per_we(mpwe[2]), .mod_data(mdat2),
        .prod(prod2));

    paula_chan ch3 (
        .clk28(clk28), .rst(rst), .tick(cck_tick),
        .wr_per(wr_per[3]), .wr_vol(wr_vol[3]), .wr_dat(wr_dat[3]), .wdata(reg_data),
        .dma_on(dma_on[3]), .irq_pend(intreq[3]),
        .att_vol(adkcon[3]), .att_per(adkcon[7]),
        .m_vol_we(mvwe[2]), .m_per_we(mpwe[2]), .m_data(mdat2),
        .irq_set(irq_set[3]), .mod_vol_we(mvwe[3]), .mod_per_we(mpwe[3]), .mod_data(mdat3),
        .prod(prod3));

    // Channel 3 modulates nothing: its mod outputs are unused.

    wire signed [15:0] sum_l = {prod0[14], prod0} + {prod3[14], prod3};
    wire signed [15:0] sum_r = {prod1[14], prod1} + {prod2[14], prod2};

    always @(posedge clk28) begin
        if (rst) begin
            left  <= 16'sd0;
            right <= 16'sd0;
        end else if (cck_tick) begin
            left  <= {sum_l[14:0], 1'b0};
            right <= {sum_r[14:0], 1'b0};
        end
    end

endmodule
