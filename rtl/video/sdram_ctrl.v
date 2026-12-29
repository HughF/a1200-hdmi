`timescale 1ns/1ps
// sdram_ctrl - SDRAM state machine for the frame store (everything in one clock).
//
// Part: Etron EM638325TS-6G (2M x 32, 4 banks x 2048 rows x 256 columns), alternate
// ISSI IS42S32200L-6TLI.  Mode: CAS latency 3, burst length "full page", sequential.
// Used at CLK_HZ = 113.5 MHz (-6 grade is rated 166 MHz at CL3).
//
// ---------------------------------------------------------------------------
// Datasheet numbers used (speed grade -6, CL = 3, 0..70 C, VDD 3.3 V)
// ---------------------------------------------------------------------------
// Source A: Etron EM638325 datasheet, Rev. 3.2 (Aug 2015), downloaded from
//   https://etron.com/wp-content/uploads/2022/04/EM638325_Rev-3.2.pdf
// Source B: ISSI IS42S32200L / IS45S32200L datasheet, Rev. C (06/23/2023), from
//   https://www.issi.com/WW/pdf/42-45S32200L.pdf
//
//   parameter                          value   Source A                    Source B
//   tRCD  ACT to READ/WRITE            18 ns   Table 16, p.20              AC table, p.35
//   tRP   PRE to ACT/REF               18 ns   Table 16, p.20              AC table, p.35
//   tRAS  ACT to PRE, minimum          42 ns   Table 16, p.20 (max 100 us) AC table, p.35 (max 120 us)
//   tRC   ACT to ACT, same bank        60 ns   Table 16, p.20              AC table, p.35
//   tRFC  REF to next command          60 ns   Table 16, p.20              (= tRC, "REF to REF")
//   tRRD  ACT to ACT, other bank       12 ns   Table 16, p.20              AC table, p.35
//         (not needed: this controller never has two banks open)
//   tWR   last write data to PRE       2 CLK   Table 16, p.20              latency table, p.37 (trdl = 2 cycles)
//   tMRD  MODE REGISTER SET to command 2 CLK   Table 16, p.20              latency table, p.37
//   tREF  refresh                      4096 cycles per 64 ms (tREFI 15.6 us)  p.1 and AutoRefresh text p.16 (A);
//                                      "4096 refresh cycles every 64 ms" p.1 (B).  NOTE: 4096, not 2048.
//   Power-up: CKE low, DQM high, clock stable 200 us, then CKE high, PRECHARGE ALL,
//         MODE REGISTER SET, two AUTO REFRESH (before or after the MRS), per
//         Table 16 note 11 (p.21) and Figure 23 (p.25) of A.  (B asks for 100 us;
//         the longer figure is used.)
//   Mode register: Table 5 / Table 9 / Table 11, pp.13-15 of A.  A[2:0]=111 full page,
//         A3=0 sequential, A[6:4]=011 CL3, A9=0 burst write, A[8:7]=00, A10/BA=0
//         -> A[10:0] = 11'h037.
//   Burst terminate, read: the burst ends CAS-latency clocks after the BURST STOP or
//         PRECHARGE command, i.e. with CL3 the last data word is the one on the
//         2nd clock edge after the command (A: section 10 and Figure 17, p.16;
//         Figure 10, p.10; B: troh = 3 cycles, p.37).  So a read of N words is
//         READ at edge R and PRECHARGE at edge R+N.
//   Burst terminate, write: the data word on the clock edge of the BURST STOP or
//         PRECHARGE command is not written; PRECHARGE must come at least tWR = 2
//         clocks after the last written data word, and DQM must be high on every
//         edge from the one after the last data up to and including the PRECHARGE
//         edge (A: Figure 14, p.12 and text above it; Figure 18, p.17).
//   Full page with auto-precharge: the auto-precharge is ignored (A: p.10-11), so
//         every page is closed with an explicit PRECHARGE.
//
// Cycle counts are derived from CLK_HZ: ceil(t / period).  tWR and tMRD are in
// clocks in the datasheet.  Nothing here has been run on a real part.
//
// ---------------------------------------------------------------------------
// What the controller does
// ---------------------------------------------------------------------------
// Word address = {line[9:0], x[10:0]} (docs/GATEWARE.md).  A page is 256 words:
//   bank = x[9:8], row = {line, x[10]}, column = x[7:0]
// so the six pages of a 1536-pixel line sit in banks 0,1,2,3,0,1.
// Every page transfer is self-contained: ACTIVATE, wait tRCD, READ or WRITE at
// column 0, N words (N = 256 or the tail of the line), PRECHARGE, wait tRP.  All
// banks are idle between pages, so refresh can go in at any page boundary.
//   read  of N words: READ at edge e0, PRECHARGE at e0+N (this ends the burst, the
//         last word is on the pins two edges after the PRECHARGE edge), data
//         captured into the line RAM e0+5 .. e0+4+N.
//   write of N words: WRITE at e0 together with word 0, words 1..N-1 at e0+1..,
//         DQM high from e0+N, PRECHARGE at e0+N+1.
// Per page overhead is 6 clocks for a read, 7 for a write.
//
// Arbitration, decided at every page boundary:
//   1. refresh if two or more are owed
//   2. the read line job (reads have priority and are not interleaved with writes)
//   3. refresh if one is owed
//   4. the write line job
// A refresh is owed every tREFI = 15.625 us (4096 per 64 ms) from the end of the
// power-up sequence; owed refreshes are counted (0..7).
//
// Timing of the interface (all clk):
//   rd_req   pulse, rd_line/rd_bank valid in that cycle (they are latched).
//            One request at a time: no new rd_req before rd_done.
//   rd_done  pulse, after the last word of the line is in the read RAM.
//   rb_we/rb_bank/rb_addr/rb_data : write port of the read line RAM.
//   wr_req   pulse: a line has been committed to the write buffer.  Up to two may
//            be queued (WR_BUFS = 2).
//   wr_buf   buffer holding the oldest queued line; wr_line_in must show that
//            line's frame-store line number.  Both are read when the job starts.
//   wr_done  pulse: the oldest queued line has been written to the SDRAM and its
//            buffer may be reused.
//   wb_addr  address into the write line buffer (read, one clock latency to wb_q).
//   cfg_line_words : words per line transfer, sampled when a job starts.
//
// Read-data capture: with registered outputs the READ command is at the pins one
// edge after e0 and the part drives word 0 CL edges after that; the pins are
// captured by the next edge.  RD_EXTRA adds clocks if the real data path (I/O
// delay, clock phase) needs it.  Not measured on hardware.

module sdram_ctrl #(
    parameter integer CLK_HZ   = 113_500_000,
    parameter integer WR_BUFS  = 2,      // 1 or 2 write line buffers
    parameter integer RD_EXTRA = 0,      // extra clocks on the read capture path
    parameter integer INIT_US  = 200     // power-up wait with CKE low
) (
    input  wire        clk,
    input  wire        rst,

    input  wire [10:0] cfg_line_words,

    // read line job
    input  wire        rd_req,
    input  wire [9:0]  rd_line,
    input  wire        rd_bank,
    output reg         rd_done,
    output reg         rb_we,
    output wire        rb_bank,
    output reg  [10:0] rb_addr,
    output reg  [23:0] rb_data,

    // write line job
    input  wire        wr_req,
    output reg         wr_buf,
    input  wire [9:0]  wr_line_in,
    output reg         wr_done,
    output reg  [11:0] wb_addr,
    input  wire [23:0] wb_q,

    // SDRAM pins
    output reg         sd_cke,
    output reg         sd_cs_n,
    output reg         sd_ras_n,
    output reg         sd_cas_n,
    output reg         sd_we_n,
    output reg  [1:0]  sd_ba,
    output reg  [10:0] sd_a,
    output reg  [3:0]  sd_dqm,
    output reg  [31:0] sd_dq_o,
    output reg         sd_dq_oe,
    input  wire [31:0] sd_dq_i,
    output reg         sd_ready
);

    // ---------------------------------------------------------------------
    // Timing constants
    // ---------------------------------------------------------------------
    // cycles = ceil(t / period); plain expressions (no functions) so that every
    // synthesis tool evaluates them
    localparam integer PERIOD_PS = 1000000000 / (CLK_HZ / 1000);   // clock period in ps, rounded down
    localparam integer N_RCD  = (18 * 1000 + PERIOD_PS - 1) / PERIOD_PS;
    localparam integer N_RP   = (18 * 1000 + PERIOD_PS - 1) / PERIOD_PS;
    localparam integer N_RAS  = (42 * 1000 + PERIOD_PS - 1) / PERIOD_PS;
    localparam integer N_RC   = (60 * 1000 + PERIOD_PS - 1) / PERIOD_PS;
    localparam integer N_RFC  = (60 * 1000 + PERIOD_PS - 1) / PERIOD_PS;

    localparam integer C_RCD  = (N_RCD < 2) ? 2 : N_RCD;      // ACT -> READ/WRITE (>= 2 for the write data prefetch)
    localparam integer C_RP   = (N_RP  < 2) ? 2 : N_RP;       // PRE -> ACT / REF
    localparam integer C_RAS  = (N_RAS < 1) ? 1 : N_RAS;      // ACT -> PRE
    localparam integer C_RC   = (N_RC  < 1) ? 1 : N_RC;       // ACT -> ACT
    localparam integer C_RFC  = (N_RFC < 1) ? 1 : N_RFC;      // REF -> any
    localparam integer C_MRD  = 2;                            // MRS -> any, clocks
    localparam integer C_WR   = 2;                            // last write data -> PRE, clocks
    localparam integer C_REFI = (15625 * 1000) / PERIOD_PS;   // rounded down: refresh a little early
    localparam integer C_INIT = (INIT_US * 1000 * 1000 + PERIOD_PS - 1) / PERIOD_PS;
    localparam integer RD_LAT = 5 + RD_EXTRA;                 // CL (3) + 2, see header

    localparam [10:0] MODE_REG = 11'h037;   // CL3, full page, sequential, burst write

    // ---------------------------------------------------------------------
    // State
    // ---------------------------------------------------------------------
    localparam [4:0] S_PWR   = 5'd0,   // power-up wait, CKE low
                     S_CKE   = 5'd1,
                     S_IPRE  = 5'd2,
                     S_IMRS  = 5'd3,
                     S_IREF1 = 5'd4,
                     S_IREF2 = 5'd5,
                     S_IRDY  = 5'd6,
                     S_IDLE  = 5'd7,
                     S_REF   = 5'd8,
                     S_ACT   = 5'd9,
                     S_RW    = 5'd10,
                     S_BURST = 5'd11,
                     S_WTAIL = 5'd12;

    reg [4:0]  st;
    reg [17:0] tmr;                 // power-up counter

    // down counters, loaded with (n-1); an action is allowed when the counter is 0
    reg [7:0]  tm_rcd;
    reg [7:0]  tm_ras;
    reg [7:0]  tm_rc;
    reg [7:0]  tm_blk;              // after PRE / REF / MRS
    reg [7:0]  tm_wr;

    // refresh bookkeeping
    reg [12:0] ref_tmr;
    reg [2:0]  ref_debt;

    // page being transferred
    reg        pg_wr;
    reg [1:0]  pg_bank;
    reg [10:0] pg_row;
    reg [8:0]  pg_n;
    reg [8:0]  bc;

    // read job
    reg        rd_pend;
    reg        rj_act;
    reg        rd_fin;
    reg [9:0]  rq_line;
    reg        rq_bank;
    reg [10:0] rj_rem;
    reg [2:0]  rj_pg;

    // write job
    reg [1:0]  wr_cnt;
    reg        wj_act;
    reg [9:0]  wj_line;
    reg        wj_buf;
    reg [10:0] wj_rem;
    reg [2:0]  wj_pg;

    // read data capture
    reg [3:0]  cap_dly;
    reg [10:0] cap_base;
    reg [8:0]  cap_n;
    reg [8:0]  cap_left;

    assign rb_bank = rq_bank;

    wire gate_act = (tm_blk == 8'd0) && (tm_rc == 8'd0);
    wire cap_busy = (cap_dly != 4'd0) || rb_we;
    wire ref_force = (ref_debt >= 3'd2);
    wire ref_due   = (ref_debt != 3'd0);

    reg fin_w;          // write job finishes this cycle (blocking temp)
    reg ref_inc;        // refresh interval elapsed (blocking temp)
    reg ref_dec;        // refresh issued (blocking temp)

    always @(posedge clk) begin
        if (rst) begin
            st        <= S_PWR;
            tmr       <= 18'd0;
            tm_rcd    <= 8'd0;
            tm_ras    <= 8'd0;
            tm_rc     <= 8'd0;
            tm_blk    <= 8'd0;
            tm_wr     <= 8'd0;
            ref_tmr   <= 13'd0;
            ref_debt  <= 3'd0;
            pg_wr     <= 1'b0;
            pg_bank   <= 2'd0;
            pg_row    <= 11'd0;
            pg_n      <= 9'd0;
            bc        <= 9'd0;
            rd_pend   <= 1'b0;
            rj_act    <= 1'b0;
            rd_fin    <= 1'b0;
            rq_line   <= 10'd0;
            rq_bank   <= 1'b0;
            rj_rem    <= 11'd0;
            rj_pg     <= 3'd0;
            wr_cnt    <= 2'd0;
            wj_act    <= 1'b0;
            wj_line   <= 10'd0;
            wj_buf    <= 1'b0;
            wj_rem    <= 11'd0;
            wj_pg     <= 3'd0;
            wr_buf    <= 1'b0;
            wr_done   <= 1'b0;
            rd_done   <= 1'b0;
            wb_addr   <= 12'd0;
            cap_dly   <= 4'd0;
            cap_base  <= 11'd0;
            cap_n     <= 9'd0;
            cap_left  <= 9'd0;
            rb_we     <= 1'b0;
            rb_addr   <= 11'd0;
            rb_data   <= 24'd0;
            sd_cke    <= 1'b0;
            sd_cs_n   <= 1'b1;
            sd_ras_n  <= 1'b1;
            sd_cas_n  <= 1'b1;
            sd_we_n   <= 1'b1;
            sd_ba     <= 2'd0;
            sd_a      <= 11'd0;
            sd_dqm    <= 4'hF;
            sd_dq_o   <= 32'd0;
            sd_dq_oe  <= 1'b0;
            sd_ready  <= 1'b0;
        end else begin
            // ---- defaults: NOP, outputs idle -------------------------------
            sd_cs_n  <= 1'b0;
            sd_ras_n <= 1'b1;
            sd_cas_n <= 1'b1;
            sd_we_n  <= 1'b1;
            sd_dqm   <= 4'h0;
            sd_dq_oe <= 1'b0;
            wr_done  <= 1'b0;
            rd_done  <= 1'b0;
            fin_w    = 1'b0;
            ref_inc  = 1'b0;
            ref_dec  = 1'b0;

            if (tm_rcd != 8'd0) tm_rcd <= tm_rcd - 8'd1;
            if (tm_ras != 8'd0) tm_ras <= tm_ras - 8'd1;
            if (tm_rc  != 8'd0) tm_rc  <= tm_rc  - 8'd1;
            if (tm_blk != 8'd0) tm_blk <= tm_blk - 8'd1;
            if (tm_wr  != 8'd0) tm_wr  <= tm_wr  - 8'd1;

            // ---- refresh interval ------------------------------------------
            if (sd_ready) begin
                if (ref_tmr == C_REFI - 1) begin
                    ref_tmr <= 13'd0;
                    ref_inc = 1'b1;
                end else begin
                    ref_tmr <= ref_tmr + 13'd1;
                end
            end

            // ---- main state machine ----------------------------------------
            case (st)
            // ---------------- power-up sequence -----------------------------
            S_PWR: begin
                sd_cke <= 1'b0;
                sd_dqm <= 4'hF;
                tmr    <= tmr + 18'd1;
                if (tmr == C_INIT - 1)
                    st <= S_CKE;
            end
            S_CKE: begin
                sd_cke <= 1'b1;
                sd_dqm <= 4'hF;
                st     <= S_IPRE;
            end
            S_IPRE: begin                       // PRECHARGE ALL
                sd_dqm   <= 4'hF;
                sd_ras_n <= 1'b0;
                sd_cas_n <= 1'b1;
                sd_we_n  <= 1'b0;
                sd_ba    <= 2'd0;
                sd_a     <= 11'h400;
                tm_blk   <= C_RP - 1;
                st       <= S_IMRS;
            end
            S_IMRS: begin                       // MODE REGISTER SET
                sd_dqm <= 4'hF;
                if (tm_blk == 8'd0) begin
                    sd_ras_n <= 1'b0;
                    sd_cas_n <= 1'b0;
                    sd_we_n  <= 1'b0;
                    sd_ba    <= 2'd0;
                    sd_a     <= MODE_REG;
                    tm_blk   <= C_MRD - 1;
                    st       <= S_IREF1;
                end
            end
            S_IREF1: begin                      // AUTO REFRESH
                sd_dqm <= 4'hF;
                if (tm_blk == 8'd0) begin
                    sd_ras_n <= 1'b0;
                    sd_cas_n <= 1'b0;
                    sd_we_n  <= 1'b1;
                    tm_blk   <= C_RFC - 1;
                    st       <= S_IREF2;
                end
            end
            S_IREF2: begin                      // AUTO REFRESH
                sd_dqm <= 4'hF;
                if (tm_blk == 8'd0) begin
                    sd_ras_n <= 1'b0;
                    sd_cas_n <= 1'b0;
                    sd_we_n  <= 1'b1;
                    tm_blk   <= C_RFC - 1;
                    st       <= S_IRDY;
                end
            end
            S_IRDY: begin
                sd_dqm <= 4'hF;
                if (tm_blk == 8'd0) begin
                    sd_ready <= 1'b1;
                    st       <= S_IDLE;
                end
            end

            // ---------------- arbitration at a page boundary ----------------
            S_IDLE: begin
                if (rj_act && rj_rem == 11'd0) begin
                    // last page of the read line is done; ack when data is in
                    rj_act <= 1'b0;
                    rd_fin <= 1'b1;
                end else if (wj_act && wj_rem == 11'd0) begin
                    wj_act  <= 1'b0;
                    wr_done <= 1'b1;
                    fin_w   = 1'b1;
                    if (WR_BUFS == 2)
                        wr_buf <= ~wr_buf;
                end else if (ref_force) begin
                    st <= S_REF;
                end else if (rj_act) begin
                    pg_wr   <= 1'b0;
                    pg_bank <= rj_pg[1:0];
                    pg_row  <= {rq_line, rj_pg[2]};
                    pg_n    <= (|rj_rem[10:8]) ? 9'd256 : {1'b0, rj_rem[7:0]};
                    st      <= S_ACT;
                end else if (rd_pend) begin
                    rj_act  <= 1'b1;
                    rd_pend <= 1'b0;
                    rj_rem  <= cfg_line_words;
                    rj_pg   <= 3'd0;
                end else if (ref_due) begin
                    st <= S_REF;
                end else if (wj_act) begin
                    pg_wr   <= 1'b1;
                    pg_bank <= wj_pg[1:0];
                    pg_row  <= {wj_line, wj_pg[2]};
                    pg_n    <= (|wj_rem[10:8]) ? 9'd256 : {1'b0, wj_rem[7:0]};
                    st      <= S_ACT;
                end else if (wr_cnt != 2'd0) begin
                    wj_act  <= 1'b1;
                    wj_line <= wr_line_in;
                    wj_buf  <= wr_buf;
                    wj_rem  <= cfg_line_words;
                    wj_pg   <= 3'd0;
                end
            end

            S_REF: begin
                if (gate_act) begin
                    sd_ras_n <= 1'b0;
                    sd_cas_n <= 1'b0;
                    sd_we_n  <= 1'b1;
                    tm_blk   <= C_RFC - 1;
                    ref_dec  = 1'b1;
                    st       <= S_IDLE;
                end
            end

            // ---------------- one page --------------------------------------
            S_ACT: begin
                if (gate_act) begin
                    sd_ras_n <= 1'b0;
                    sd_cas_n <= 1'b1;
                    sd_we_n  <= 1'b1;
                    sd_ba    <= pg_bank;
                    sd_a     <= pg_row;
                    tm_rcd   <= C_RCD - 1;
                    tm_ras   <= C_RAS - 1;
                    tm_rc    <= C_RC - 1;
                    if (pg_wr)
                        wb_addr <= {wj_buf, wj_pg, 8'h00};
                    st <= S_RW;
                end
            end

            S_RW: begin
                if (pg_wr) begin
                    // the write buffer has one clock of read latency: start
                    // stepping its address one edge before the WRITE command
                    if (tm_rcd == 8'd1)
                        wb_addr <= wb_addr + 12'd1;
                    if (tm_rcd == 8'd0) begin
                        sd_ras_n <= 1'b1;
                        sd_cas_n <= 1'b0;
                        sd_we_n  <= 1'b0;
                        sd_ba    <= pg_bank;
                        sd_a     <= 11'h000;
                        sd_dq_o  <= {8'h00, wb_q};
                        sd_dq_oe <= 1'b1;
                        wb_addr  <= wb_addr + 12'd1;
                        bc       <= pg_n - 9'd1;
                        st       <= S_BURST;
                    end
                end else begin
                    if (tm_rcd == 8'd0 && !cap_busy) begin
                        sd_ras_n <= 1'b1;
                        sd_cas_n <= 1'b0;
                        sd_we_n  <= 1'b1;
                        sd_ba    <= pg_bank;
                        sd_a     <= 11'h000;
                        cap_dly  <= RD_LAT;
                        cap_base <= {rj_pg, 8'h00};
                        cap_n    <= pg_n;
                        bc       <= pg_n - 9'd1;
                        st       <= S_BURST;
                    end
                end
            end

            S_BURST: begin
                if (pg_wr) begin
                    if (bc != 9'd0) begin
                        bc       <= bc - 9'd1;
                        sd_dq_o  <= {8'h00, wb_q};
                        sd_dq_oe <= 1'b1;
                        wb_addr  <= wb_addr + 12'd1;
                    end else begin
                        sd_dqm <= 4'hF;
                        tm_wr  <= C_WR - 2;
                        st     <= S_WTAIL;
                    end
                end else begin
                    if (bc != 9'd0) begin
                        bc <= bc - 9'd1;
                    end else if (tm_ras == 8'd0) begin
                        // PRECHARGE ends the read burst
                        sd_ras_n <= 1'b0;
                        sd_cas_n <= 1'b1;
                        sd_we_n  <= 1'b0;
                        sd_ba    <= pg_bank;
                        sd_a     <= 11'h000;
                        tm_blk   <= C_RP - 1;
                        rj_rem   <= rj_rem - {2'b00, pg_n};
                        rj_pg    <= rj_pg + 3'd1;
                        st       <= S_IDLE;
                    end
                end
            end

            S_WTAIL: begin
                sd_dqm <= 4'hF;
                if (tm_wr == 8'd0 && tm_ras == 8'd0) begin
                    sd_ras_n <= 1'b0;
                    sd_cas_n <= 1'b1;
                    sd_we_n  <= 1'b0;
                    sd_ba    <= pg_bank;
                    sd_a     <= 11'h000;
                    tm_blk   <= C_RP - 1;
                    wj_rem   <= wj_rem - {2'b00, pg_n};
                    wj_pg    <= wj_pg + 3'd1;
                    st       <= S_IDLE;
                end
            end

            default: st <= S_PWR;
            endcase

            // ---- refresh debt ----------------------------------------------
            if (ref_inc && !ref_dec) begin
                if (ref_debt != 3'd7) ref_debt <= ref_debt + 3'd1;
            end else if (!ref_inc && ref_dec) begin
                if (ref_debt != 3'd0) ref_debt <= ref_debt - 3'd1;
            end

            // ---- read data capture -----------------------------------------
            rb_data <= sd_dq_i[23:0];
            if (cap_dly != 4'd0) begin
                cap_dly <= cap_dly - 4'd1;
                if (cap_dly == 4'd1) begin
                    rb_we    <= 1'b1;
                    rb_addr  <= cap_base[10:0];
                    cap_left <= cap_n;
                end
            end
            if (rb_we) begin
                rb_addr  <= rb_addr + 11'd1;
                cap_left <= cap_left - 9'd1;
                if (cap_left == 9'd1)
                    rb_we <= 1'b0;
            end
            if (rd_fin && !cap_busy) begin
                rd_fin  <= 1'b0;
                rd_done <= 1'b1;
            end

            // ---- requests from outside (set wins over clear) ---------------
            wr_cnt <= wr_cnt + {1'b0, wr_req} - {1'b0, fin_w};
            if (rd_req) begin
                rq_line <= rd_line;
                rq_bank <= rd_bank;
                rd_pend <= 1'b1;
            end
        end
    end
endmodule
