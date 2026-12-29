`timescale 1ns/1ps
// sdram_model - behavioural 2M x 32 SDR SDRAM (4 banks x 2048 rows x 256 columns)
// with timing checks.  Simulation only.  Written for this project from the
// Etron EM638325 and ISSI IS42S32200L datasheets; not an independent reference.
//
// What is modelled
//   power-up (CKE low >= 200 us from the first clock, PRECHARGE ALL, MODE
//   REGISTER SET, 2 AUTO REFRESH), mode register (CL 2 or 3, full-page burst,
//   sequential; anything else is reported as E_MODE and the model keeps going with
//   full page), per-bank row state, full-page burst read and write, burst
//   termination by PRECHARGE (same bank), BURST STOP and an interrupting READ or
//   WRITE, DQM (write mask on the same edge, read mask two edges earlier),
//   AUTO REFRESH, CAS latency pipeline with an output delay of TAC after the clock
//   edge so that capturing on the wrong edge gives wrong data.
//
// What is checked (each counts in err_cnt[E_...] and err_total, and prints)
//   E_TRCD   READ/WRITE sooner than tRCD after ACTIVATE
//   E_TRP    ACTIVATE / REFRESH / MODE REGISTER SET sooner than tRP after PRECHARGE
//   E_TRAS   PRECHARGE sooner than tRAS after ACTIVATE
//   E_TRASX  row open longer than tRAS max when PRECHARGE arrives
//   E_TRC    ACTIVATE sooner than tRC after the previous ACTIVATE of that bank
//   E_TRRD   ACTIVATE sooner than tRRD after an ACTIVATE of another bank
//   E_TWR    PRECHARGE sooner than tWR (clocks) after the last unmasked write word
//   E_TMRD   any command sooner than tMRD after MODE REGISTER SET
//   E_TRFC   any command sooner than tRFC after REFRESH
//   E_BUSY   ACTIVATE to an open bank, READ/WRITE to a closed bank, REFRESH or
//            MODE REGISTER SET with a bank open
//   E_REF    refresh starvation: a refresh is owed every REFI_NS, more than
//            MAX_DEBT owed at once is an error
//   E_INIT   wrong power-up (CKE early, command before PRECHARGE ALL / MRS / 2 REF)
//   E_MODE   MODE REGISTER SET other than CL3 / full page / sequential /
//            burst write, or READ/WRITE before any MODE REGISTER SET
//   E_DATAX  an unmasked write word with X/Z bits
//   E_CONT   bus contention: the model drives DQ and someone else drives it too
//   E_TCK    clock period shorter than TCK_MIN
//
// Limits: refresh retention is modelled as a leaky bucket (see E_REF), not as a
// 64 ms row timer; a 64 ms run is too long to simulate.  Burst types other than
// full page are not modelled.

module sdram_model #(
    parameter real    TRCD     = 18.0,
    parameter real    TRP      = 18.0,
    parameter real    TRAS     = 42.0,
    parameter real    TRAS_MAX = 100000.0,
    parameter real    TRC      = 60.0,
    parameter real    TRRD     = 12.0,
    parameter real    TRFC     = 60.0,
    parameter real    TAC      = 5.4,
    parameter real    TCK_MIN  = 6.0,
    parameter integer TWR_CK   = 2,
    parameter integer TMRD_CK  = 2,
    parameter real    INIT_NS  = 200000.0,
    parameter real    REFI_NS  = 15625.0,
    parameter integer MAX_DEBT = 8,
    parameter integer VERBOSE  = 1
) (
    input  wire        clk,
    input  wire        cke,
    input  wire        cs_n,
    input  wire        ras_n,
    input  wire        cas_n,
    input  wire        we_n,
    input  wire [1:0]  ba,
    input  wire [10:0] a,
    input  wire [3:0]  dqm,
    inout  wire [31:0] dq
);

    localparam integer E_TRCD  = 0, E_TRP  = 1, E_TRAS = 2, E_TRASX = 3,
                       E_TRC   = 4, E_TRRD = 5, E_TWR  = 6, E_TMRD  = 7,
                       E_TRFC  = 8, E_BUSY = 9, E_REF  = 10, E_INIT = 11,
                       E_MODE  = 12, E_DATAX = 13, E_CONT = 14, E_TCK = 15;
    localparam real EPS = 0.001;

    // ---------------------------------------------------------------- storage
    reg [31:0] mem [0:2097151];

    // ------------------------------------------------------------ statistics
    integer err_total;
    integer err_cnt [0:15];
    integer n_act, n_ref, n_rd_words, n_wr_words, n_pre;

    // ----------------------------------------------------------------- state
    reg        bk_open [0:3];
    reg [10:0] bk_row  [0:3];
    real       bk_t_act [0:3];
    real       bk_t_pre [0:3];
    integer    bk_wr_ck [0:3];
    real       t_ref;
    real       t_act_any;
    integer    ck_mrs;
    integer    cyc;
    real       now;
    real       t_prev_clk;
    real       t_first;
    reg        first_clk;
    reg        cke_seen;
    reg        mode_set;
    integer    mode_cl;
    reg        pre_all_seen;
    reg        mrs_seen;
    integer    ref_seen;
    reg        init_done;
    integer    ref_debt;

    // streams
    reg        rd_active;
    reg [1:0]  rd_bank_q;
    reg [7:0]  rd_col;
    reg        wr_active;
    reg [1:0]  wr_bank_q;
    reg [7:0]  wr_col;

    // read pipeline: entry pushed at edge n leaves at edge n + mode_cl
    reg        hv [0:7];
    reg [31:0] hd [0:7];
    reg [3:0]  hm [0:7];            // dqm history

    // output drivers
    reg [31:0] dq_out;
    reg [3:0]  dq_oe;
    wire [31:0] dq_drv;
    assign dq_drv[ 7: 0] = dq_oe[0] ? dq_out[ 7: 0] : 8'bz;
    assign dq_drv[15: 8] = dq_oe[1] ? dq_out[15: 8] : 8'bz;
    assign dq_drv[23:16] = dq_oe[2] ? dq_out[23:16] : 8'bz;
    assign dq_drv[31:24] = dq_oe[3] ? dq_out[31:24] : 8'bz;
    assign dq = dq_drv;

    // --------------------------------------------------------------- helpers
    task flag;
        input integer code;
        input [8*64-1:0] msg;
        begin
            err_total        = err_total + 1;
            err_cnt[code]    = err_cnt[code] + 1;
            if (VERBOSE != 0)
                $display("SDRAM-MODEL ERROR %0t ns: %0s", $realtime, msg);
        end
    endtask

    task sim_reset;
        integer i;
        begin
            err_total = 0;
            for (i = 0; i < 16; i = i + 1) err_cnt[i] = 0;
            n_act = 0; n_ref = 0; n_rd_words = 0; n_wr_words = 0; n_pre = 0;
            for (i = 0; i < 4; i = i + 1) begin
                bk_open[i]  = 1'b0;
                bk_row[i]   = 11'd0;
                bk_t_act[i] = -1.0e9;
                bk_t_pre[i] = -1.0e9;
                bk_wr_ck[i] = -1000;
            end
            t_ref = -1.0e9;
            t_act_any = -1.0e9;
            ck_mrs = -1000;
            cyc = 0;
            t_prev_clk = -1.0e9;
            first_clk = 1'b1;
            t_first = 0.0;
            cke_seen = 1'b0;
            mode_set = 1'b0;
            mode_cl = 3;
            pre_all_seen = 1'b0;
            mrs_seen = 1'b0;
            ref_seen = 0;
            init_done = 1'b0;
            ref_debt = 0;
            rd_active = 1'b0;
            wr_active = 1'b0;
            for (i = 0; i < 8; i = i + 1) begin
                hv[i] = 1'b0; hd[i] = 32'd0; hm[i] = 4'd0;
            end
            dq_oe = 4'b0000;
            dq_out = 32'd0;
        end
    endtask

    initial sim_reset;

    function [20:0] midx;
        input [1:0] b;
        input [7:0] col;
        begin
            midx = {b, bk_row[b], col};
        end
    endfunction

    // direct access for testbenches: word address {line, x} as seen by the
    // frame store contract is mapped by the caller to bank/row/column
    function [31:0] peek;
        input [1:0]  b;
        input [10:0] row;
        input [7:0]  col;
        begin
            peek = mem[{b, row, col}];
        end
    endfunction

    // ------------------------------------------------- refresh leaky bucket
    always begin
        #(REFI_NS);
        if (init_done) begin
            ref_debt = ref_debt + 1;
            if (ref_debt > MAX_DEBT) begin
                flag(E_REF, "refresh starvation");
                ref_debt = 0;
            end
        end
    end

    // ------------------------------------------------------- command checks
    function integer cks_since_mrs;
        input dummy;
        begin
            cks_since_mrs = cyc - ck_mrs;
        end
    endfunction

    task chk_common;           // checks every non-NOP command must pass
        begin
            if ((cyc - ck_mrs) < TMRD_CK)
                flag(E_TMRD, "command within tMRD of MODE REGISTER SET");
            if ((now - t_ref) < (TRFC - EPS))
                flag(E_TRFC, "command within tRFC of AUTO REFRESH");
        end
    endtask

    integer k;
    reg [3:0] cmd;
    reg [31:0] wdat;
    reg        any_wr;
    reg        l_v;
    reg [31:0] l_d;
    reg [3:0]  l_m;
    reg        any_open;

    // negedge: contention check against what the model is driving
    always @(negedge clk) begin
        if (dq_oe != 4'b0000) begin
            for (k = 0; k < 4; k = k + 1)
                if (dq_oe[k] && (dq[8*k +: 8] !== dq_out[8*k +: 8]))
                    flag(E_CONT, "DQ contention");
        end
    end

    always @(posedge clk) begin
        now = $realtime;
        if (first_clk) begin
            first_clk = 1'b0;
            t_first = now;
        end
        if ((now - t_prev_clk) < (TCK_MIN - EPS))
            flag(E_TCK, "clock period below minimum");
        t_prev_clk = now;
        cyc = cyc + 1;
        hm[cyc & 7] = dqm;

        if (cke) begin
            if (!cke_seen) begin
                cke_seen = 1'b1;
                if ((now - t_first) < INIT_NS)
                    flag(E_INIT, "CKE high before 200 us of clock");
            end

            cmd = {cs_n, ras_n, cas_n, we_n};

            // ------------------------------------------------ command decode
            case (cmd)
            4'b0011: begin                                   // ACTIVATE
                chk_common;
                n_act = n_act + 1;
                if (!init_done) begin
                    if (pre_all_seen && mrs_seen && ref_seen >= 2) init_done = 1'b1;
                    else flag(E_INIT, "ACTIVATE before power-up sequence done");
                end
                if (bk_open[ba]) flag(E_BUSY, "ACTIVATE to an open bank");
                if ((now - bk_t_pre[ba]) < (TRP - EPS))
                    flag(E_TRP, "ACTIVATE within tRP of PRECHARGE");
                if ((now - bk_t_act[ba]) < (TRC - EPS))
                    flag(E_TRC, "ACTIVATE within tRC of ACTIVATE");
                if ((now - t_act_any) < (TRRD - EPS))
                    flag(E_TRRD, "ACTIVATE within tRRD of ACTIVATE");
                bk_open[ba]  = 1'b1;
                bk_row[ba]   = a;
                bk_t_act[ba] = now;
                bk_wr_ck[ba] = -1000;
                t_act_any    = now;
            end

            4'b0010: begin                                   // PRECHARGE
                chk_common;
                n_pre = n_pre + 1;
                if (!init_done && a[10] && !pre_all_seen) pre_all_seen = 1'b1;
                for (k = 0; k < 4; k = k + 1) begin
                    if (a[10] || ba == k) begin
                        if (bk_open[k]) begin
                            if ((now - bk_t_act[k]) < (TRAS - EPS))
                                flag(E_TRAS, "PRECHARGE within tRAS of ACTIVATE");
                            if ((now - bk_t_act[k]) > TRAS_MAX)
                                flag(E_TRASX, "row open longer than tRAS max");
                            if ((cyc - bk_wr_ck[k]) < TWR_CK)
                                flag(E_TWR, "PRECHARGE within tWR of write data");
                        end
                        bk_open[k]  = 1'b0;
                        bk_t_pre[k] = now;
                        if (rd_active && rd_bank_q == k) rd_active = 1'b0;
                        if (wr_active && wr_bank_q == k) wr_active = 1'b0;
                    end
                end
            end

            4'b0101: begin                                   // READ
                chk_common;
                if (!mode_set) flag(E_MODE, "READ before MODE REGISTER SET");
                if (!init_done) flag(E_INIT, "READ before power-up sequence done");
                if (!bk_open[ba]) flag(E_BUSY, "READ to a closed bank");
                else if ((now - bk_t_act[ba]) < (TRCD - EPS))
                    flag(E_TRCD, "READ within tRCD of ACTIVATE");
                wr_active = 1'b0;                     // a READ ends a write burst
                rd_active = 1'b1;
                rd_bank_q = ba;
                rd_col    = a[7:0];
            end

            4'b0100: begin                                   // WRITE
                chk_common;
                if (!mode_set) flag(E_MODE, "WRITE before MODE REGISTER SET");
                if (!init_done) flag(E_INIT, "WRITE before power-up sequence done");
                if (!bk_open[ba]) flag(E_BUSY, "WRITE to a closed bank");
                else if ((now - bk_t_act[ba]) < (TRCD - EPS))
                    flag(E_TRCD, "WRITE within tRCD of ACTIVATE");
                rd_active = 1'b0;
                wr_active = 1'b1;
                wr_bank_q = ba;
                wr_col    = a[7:0];
            end

            4'b0110: begin                                   // BURST STOP
                chk_common;
                rd_active = 1'b0;
                wr_active = 1'b0;
            end

            4'b0001: begin                                   // AUTO REFRESH
                chk_common;
                n_ref = n_ref + 1;
                any_open = 1'b0;
                for (k = 0; k < 4; k = k + 1) begin
                    if (bk_open[k]) any_open = 1'b1;
                    if ((now - bk_t_pre[k]) < (TRP - EPS))
                        flag(E_TRP, "REFRESH within tRP of PRECHARGE");
                end
                if (any_open) flag(E_BUSY, "REFRESH with a bank open");
                if (!init_done && !pre_all_seen)
                    flag(E_INIT, "REFRESH before PRECHARGE ALL");
                ref_seen = ref_seen + 1;
                if (ref_debt > 0) ref_debt = ref_debt - 1;
                t_ref = now;
                if (!init_done && pre_all_seen && mrs_seen && ref_seen >= 2)
                    init_done = 1'b1;
            end

            4'b0000: begin                                   // MODE REGISTER SET
                chk_common;
                any_open = 1'b0;
                for (k = 0; k < 4; k = k + 1) begin
                    if (bk_open[k]) any_open = 1'b1;
                    if ((now - bk_t_pre[k]) < (TRP - EPS))
                        flag(E_TRP, "MODE REGISTER SET within tRP of PRECHARGE");
                end
                if (any_open) flag(E_BUSY, "MODE REGISTER SET with a bank open");
                if (!init_done && !pre_all_seen)
                    flag(E_INIT, "MODE REGISTER SET before PRECHARGE ALL");
                if (a[2:0] != 3'b111 || a[3] != 1'b0 || a[9] != 1'b0 ||
                    a[8:7] != 2'b00 || a[6:4] != 3'b011 || ba != 2'b00 || a[10])
                    flag(E_MODE, "mode register is not CL3/full page/seq/burst write");
                case (a[6:4])
                    3'b010:  mode_cl = 2;
                    default: mode_cl = 3;
                endcase
                mode_set = 1'b1;
                mrs_seen = 1'b1;
                ck_mrs = cyc;
                if (!init_done && pre_all_seen && mrs_seen && ref_seen >= 2)
                    init_done = 1'b1;
            end

            default: begin end                               // NOP, deselect
            endcase

            // ---------------------------------------------- write data stream
            if (wr_active) begin
                any_wr = 1'b0;
                wdat = mem[midx(wr_bank_q, wr_col)];
                for (k = 0; k < 4; k = k + 1) begin
                    if (!dqm[k]) begin
                        if ((^dq[8*k +: 8]) === 1'bx)
                            flag(E_DATAX, "write data has X or Z");
                        wdat[8*k +: 8] = dq[8*k +: 8];
                        any_wr = 1'b1;
                    end
                end
                mem[midx(wr_bank_q, wr_col)] = wdat;
                if (any_wr) begin
                    bk_wr_ck[wr_bank_q] = cyc;
                    n_wr_words = n_wr_words + 1;
                end
                wr_col = wr_col + 8'd1;
            end

            // ----------------------------------------------- read data stream
            if (rd_active) begin
                hv[cyc & 7] = 1'b1;
                hd[cyc & 7] = mem[midx(rd_bank_q, rd_col)];
                rd_col = rd_col + 8'd1;
                n_rd_words = n_rd_words + 1;
            end else begin
                hv[cyc & 7] = 1'b0;
                hd[cyc & 7] = 32'bx;
            end

            // ------------------------------------------------ output launch
            l_v = hv[(cyc - mode_cl) & 7];
            l_d = hd[(cyc - mode_cl) & 7];
            l_m = hm[(cyc - 2) & 7];
            dq_out <= #(TAC) l_d;
            dq_oe  <= #(TAC) (l_v ? ~l_m : 4'b0000);
        end
    end

endmodule
