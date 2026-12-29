`timescale 1ns/1ps
// framestore - SDRAM frame store between the capture (clk28) and the output
// (clk_pix), with the SDRAM controller in clk_mem.
//
// Contract: docs/GATEWARE.md, section "framestore".  The SDRAM state machine is
// in sdram_ctrl.v; this file has the line buffers and the clock-domain crossings.
//
// Naming rule (checked by sim/video/cdc_lint.py): a signal that lives in the
// clk28 domain ends in _w, clk_mem in _m, clk_pix in _p.  Ports keep the names of
// the contract: wr_* is clk28, rd_* is clk_pix, sd_* and cfg_line_words are
// clk_mem.  A signal of one domain may only be used in an always block of another
// domain through the helper modules (pulse_xing, rst_sync) or one of the listed
// "data qualified by a flag" crossings below.
//
// Write side (clk28): up to WR_BUFS line buffers.  wr_line_stb starts a line in
//   the buffer whose turn it is, wr_px_stb stores a pixel at the next address,
//   wr_line_end marks the buffer full and sends one pulse to clk_mem.  The
//   controller writes the buffer to the SDRAM and sends one pulse back, which
//   marks the buffer free.  If wr_line_stb finds its buffer still full, wr_overrun
//   is set (sticky until rst) and that whole line is dropped: nothing of it is
//   stored and the line in the buffer is left alone.
//   WR_BUFS = 2 (default) lets the next line be captured while the previous one is
//   still being written.  That is needed: the line gap at 1536 pixels is about
//   10 us and writing a line takes 14 us.  With WR_BUFS = 1 an overrun is flagged
//   whenever a line starts before the previous one is completely in the SDRAM.
//   wr_px_stb may come in the same cycle as wr_line_stb.
//
// Read side (clk_pix): rd_req latches rd_line/rd_bank and sends a pulse to
//   clk_mem.  The controller fills bank rd_bank of the read RAM and sends a pulse
//   back, which becomes rd_ack.  Two banks of 2048 x 24; rd_data follows
//   {rd_sel, rd_addr} one cycle later.
//
// Clock-domain crossings (complete list)
//   1. rst -> rst_w, rst_m, rst_p           rst_sync (2 flops each)
//   2. wr_line_end (clk28) -> wr_req_m      pulse_xing
//        data qualified by it: lq0_w / lq1_w (line number of the buffer, set at
//        wr_line_stb, stable while the buffer is full) read by the controller as
//        wr_line_in_m when the job starts; the write buffer contents (RAM, clk28
//        write port, clk_mem read port, read only while the buffer is full)
//   3. wr_done_m (clk_mem) -> wr_done_w     pulse_xing; clears the full flag
//   4. rd_req (clk_pix) -> rd_req_m         pulse_xing
//        data qualified by it: rq_line_p / rq_bank_p (set at rd_req, stable until
//        the next rd_req, which may not come before rd_ack)
//   5. rd_done_m (clk_mem) -> rd_ack        pulse_xing
//        data qualified by it: the read RAM (clk_mem write port, clk_pix read
//        port, written completely before rd_done_m)
//   6. cfg_line_words: a static setting, used in clk_mem; the caller must change
//      it only while no transfer is running.

module framestore #(
    parameter integer CLK_HZ   = 113_500_000,
    parameter integer WR_BUFS  = 2,
    parameter integer RD_EXTRA = 0,
    parameter integer INIT_US  = 200
) (
    input  wire        clk28,
    input  wire        clk_mem,
    input  wire        clk_pix,
    input  wire        rst,

    // write side (clk28)
    input  wire        wr_line_stb,
    input  wire [9:0]  wr_line,
    input  wire        wr_px_stb,
    input  wire [23:0] wr_px,
    input  wire        wr_line_end,
    output reg         wr_overrun,

    // read side (clk_pix)
    input  wire        rd_rst,     // asynchronous: also resets the clk_pix side (pixel clock
                                   // stopped or being changed). The read in progress, if any,
                                   // completes in clk_mem and its rd_ack is swallowed.
    input  wire        rd_req,
    input  wire [9:0]  rd_line,
    input  wire        rd_bank,
    output wire        rd_ack,
    input  wire        rd_sel,
    input  wire [10:0] rd_addr,
    output wire [23:0] rd_data,

    // memory side (clk_mem)
    input  wire [10:0] cfg_line_words,
    output wire        sd_cke,
    output wire        sd_cs_n,
    output wire        sd_ras_n,
    output wire        sd_cas_n,
    output wire        sd_we_n,
    output wire [1:0]  sd_ba,
    output wire [10:0] sd_a,
    output wire [3:0]  sd_dqm,
    output wire [31:0] sd_dq_o,
    output wire        sd_dq_oe,
    input  wire [31:0] sd_dq_i,
    output wire        sd_ready
);

    localparam integer PP  = (WR_BUFS == 2) ? 1 : 0;
    localparam integer WBA = PP ? 12 : 11;

    // ---------------------------------------------------------------- resets
    wire rst_w;
    wire rst_m;
    wire rst_p;
    rst_sync u_rst_w (.clk(clk28),    .rst_in(rst), .rst_out(rst_w));
    rst_sync u_rst_m (.clk(clk_mem),  .rst_in(rst), .rst_out(rst_m));
    rst_sync u_rst_p (.clk(clk_pix),  .rst_in(rst | rd_rst), .rst_out(rst_p));

    // ------------------------------------------------------------ write side
    reg         buf_w;          // buffer the current / next line goes into
    reg  [1:0]  full_w;         // buffer holds a line not yet written to SDRAM
    reg         open_w;         // a line is being collected
    reg  [10:0] ptr_w;
    reg  [9:0]  lq0_w;
    reg  [9:0]  lq1_w;
    reg         dbuf_w;         // buffer the next done pulse refers to
    reg         end_pulse_w;    // line complete, to clk_mem
    wire        wr_done_w;      // line written, from clk_mem

    wire        cur_full_w = buf_w ? full_w[1] : full_w[0];
    wire        e_open_w   = wr_line_stb ? ~cur_full_w : open_w;
    wire [10:0] e_ptr_w    = wr_line_stb ? 11'd0 : ptr_w;
    wire        wbuf_we_w  = wr_px_stb & e_open_w;
    wire [WBA-1:0] wbuf_wa_w = PP ? {buf_w, e_ptr_w} : e_ptr_w;

    always @(posedge clk28) begin
        if (rst_w) begin
            buf_w       <= 1'b0;
            full_w      <= 2'b00;
            open_w      <= 1'b0;
            ptr_w       <= 11'd0;
            lq0_w       <= 10'd0;
            lq1_w       <= 10'd0;
            dbuf_w      <= 1'b0;
            end_pulse_w <= 1'b0;
            wr_overrun  <= 1'b0;
        end else begin
            end_pulse_w <= 1'b0;

            if (wr_done_w) begin
                if (dbuf_w) full_w[1] <= 1'b0;
                else        full_w[0] <= 1'b0;
                if (PP)     dbuf_w    <= ~dbuf_w;
            end

            if (wr_line_stb) begin
                if (cur_full_w) begin
                    wr_overrun <= 1'b1;
                    open_w     <= 1'b0;
                end else begin
                    open_w     <= 1'b1;
                    ptr_w      <= 11'd0;
                    if (buf_w) lq1_w <= wr_line;
                    else       lq0_w <= wr_line;
                end
            end

            if (wbuf_we_w)
                ptr_w <= e_ptr_w + 11'd1;

            if (wr_line_end && e_open_w) begin
                open_w <= 1'b0;
                if (buf_w) full_w[1] <= 1'b1;
                else       full_w[0] <= 1'b1;
                end_pulse_w <= 1'b1;
                if (PP) buf_w <= ~buf_w;
            end
        end
    end

    // pulse to clk_mem: a line is ready
    wire wr_req_m;
    pulse_xing u_x_end (
        .clk_s(clk28),   .rst_s(rst_w), .pulse_s(end_pulse_w),
        .clk_d(clk_mem), .rst_d(rst_m), .pulse_d(wr_req_m));

    // ------------------------------------------------------------- read side
    reg  [9:0] rq_line_p;
    reg        rq_bank_p;
    reg        rq_pulse_p;

    always @(posedge clk_pix) begin
        if (rst_p) begin
            rq_pulse_p <= 1'b0;
        end else begin
            rq_pulse_p <= rd_req;
        end
        if (rd_req) begin
            rq_line_p <= rd_line;
            rq_bank_p <= rd_bank;
        end
    end

    wire rd_req_m;
    pulse_xing u_x_req (
        .clk_s(clk_pix), .rst_s(rst_p), .pulse_s(rq_pulse_p),
        .clk_d(clk_mem), .rst_d(rst_m), .pulse_d(rd_req_m));

    wire rd_done_m;
    pulse_xing u_x_ack (
        .clk_s(clk_mem), .rst_s(rst_m), .pulse_s(rd_done_m),
        .clk_d(clk_pix), .rst_d(rst_p), .pulse_d(rd_ack));

    // ------------------------------------------------------- memory side
    wire        wr_buf_m;
    wire        wr_done_m;
    wire [11:0] wb_addr_m;
    wire [23:0] wb_q_m;
    wire        rb_we_m;
    wire        rb_bank_m;
    wire [10:0] rb_addr_m;
    wire [23:0] rb_data_m;
    // data qualified by the flag: line number of the buffer that is next to be
    // written, read by the controller when it starts that job
    wire [9:0]  wr_line_in_m = wr_buf_m ? lq1_w : lq0_w;

    sdram_ctrl #(
        .CLK_HZ(CLK_HZ), .WR_BUFS(WR_BUFS), .RD_EXTRA(RD_EXTRA), .INIT_US(INIT_US)
    ) u_ctrl (
        .clk(clk_mem), .rst(rst_m),
        .cfg_line_words(cfg_line_words),
        .rd_req(rd_req_m), .rd_line(rq_line_p), .rd_bank(rq_bank_p),
        .rd_done(rd_done_m),
        .rb_we(rb_we_m), .rb_bank(rb_bank_m), .rb_addr(rb_addr_m), .rb_data(rb_data_m),
        .wr_req(wr_req_m), .wr_buf(wr_buf_m), .wr_line_in(wr_line_in_m),
        .wr_done(wr_done_m), .wb_addr(wb_addr_m), .wb_q(wb_q_m),
        .sd_cke(sd_cke), .sd_cs_n(sd_cs_n), .sd_ras_n(sd_ras_n),
        .sd_cas_n(sd_cas_n), .sd_we_n(sd_we_n), .sd_ba(sd_ba), .sd_a(sd_a),
        .sd_dqm(sd_dqm), .sd_dq_o(sd_dq_o), .sd_dq_oe(sd_dq_oe),
        .sd_dq_i(sd_dq_i), .sd_ready(sd_ready));

    // pulse to clk28: the oldest line has been written
    pulse_xing u_x_done (
        .clk_s(clk_mem), .rst_s(rst_m), .pulse_s(wr_done_m),
        .clk_d(clk28),   .rst_d(rst_w), .pulse_d(wr_done_w));

    // --------------------------------------------------------------- RAMs
    // write line buffer: clk28 in, clk_mem out
    dp_ram_dc #(.AW(WBA), .DW(24)) u_wbuf (
        .clk_w(clk28),   .we(wbuf_we_w), .waddr(wbuf_wa_w), .wdata(wr_px),
        .clk_r(clk_mem), .raddr(wb_addr_m[WBA-1:0]), .rdata(wb_q_m));

    // read line buffers (2 banks): clk_mem in, clk_pix out
    dp_ram_dc #(.AW(12), .DW(24)) u_rbuf (
        .clk_w(clk_mem), .we(rb_we_m), .waddr({rb_bank_m, rb_addr_m}), .wdata(rb_data_m),
        .clk_r(clk_pix), .raddr({rd_sel, rd_addr}), .rdata(rd_data));

endmodule
