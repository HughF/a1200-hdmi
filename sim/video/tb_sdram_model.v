`timescale 1ns/1ps
// Self-test of sdram_model: a legal command sequence must produce no errors and
// the right data, and every deliberate violation must be reported in the
// matching error class.  If this fails, the timing checks used by the other
// tests mean nothing.

module tb_sdram_model;
    localparam real TCK = 8.81;

    reg        clk = 1'b0;
    reg        cke = 1'b0;
    reg        cs_n = 1'b1, ras_n = 1'b1, cas_n = 1'b1, we_n = 1'b1;
    reg [1:0]  ba = 2'd0;
    reg [10:0] a = 11'd0;
    reg [3:0]  dqm = 4'hF;
    reg [31:0] dq_o = 32'd0;
    reg        dq_oe = 1'b0;
    wire [31:0] dq;
    assign dq = dq_oe ? dq_o : 32'bz;

    always #(TCK/2.0) clk = ~clk;

    sdram_model #(.VERBOSE(0)) m (
        .clk(clk), .cke(cke), .cs_n(cs_n), .ras_n(ras_n), .cas_n(cas_n),
        .we_n(we_n), .ba(ba), .a(a), .dqm(dqm), .dq(dq));

    // capture of the DQ pins at every edge, indexed by edge number
    // (pcnt only changes on the falling edge, so every process that runs at a
    // rising edge sees the same value)
    integer pcnt = 0;
    reg [31:0] capw [0:4095];
    always @(negedge clk) pcnt = pcnt + 1;
    always @(posedge clk) capw[pcnt & 4095] = dq;

    integer fails = 0;
    integer i;
    integer e0;

    // ------------------------------------------------------------- commands
    // one call = one clock; the command is sampled by the SDRAM on the next edge
    task cmd;
        input [3:0]  c;
        input [1:0]  b;
        input [10:0] aa;
        input [3:0]  dm;
        begin
            @(posedge clk);
            {cs_n, ras_n, cas_n, we_n} <= c;
            ba <= b; a <= aa; dqm <= dm;
            dq_oe <= 1'b0;
        end
    endtask
    task nop;     begin cmd(4'b0111, 2'd0, 11'd0, 4'h0); end endtask
    task nops;    input integer n; integer j; begin for (j = 0; j < n; j = j + 1) nop; end endtask
    task act;     input [1:0] b; input [10:0] r; begin cmd(4'b0011, b, r, 4'h0); end endtask
    task pre;     input [1:0] b; begin cmd(4'b0010, b, 11'd0, 4'h0); end endtask
    task preall;  begin cmd(4'b0010, 2'd0, 11'h400, 4'hF); end endtask
    task refr;    begin cmd(4'b0001, 2'd0, 11'd0, 4'h0); end endtask
    task mrs;     input [10:0] v; begin cmd(4'b0000, 2'd0, v, 4'hF); end endtask
    task bst;     begin cmd(4'b0110, 2'd0, 11'd0, 4'h0); end endtask
    task rd;      input [1:0] b; input [7:0] col; begin cmd(4'b0101, b, {3'b000, col}, 4'h0); e0 = pcnt + 1; end endtask
    task wr;      // WRITE with the first data word
        input [1:0] b; input [7:0] col; input [31:0] d; input [3:0] dm;
        begin
            cmd(4'b0100, b, {3'b000, col}, dm);
            dq_o <= d; dq_oe <= 1'b1;
        end
    endtask
    task wdat;    // a following data word with a NOP command
        input [31:0] d; input [3:0] dm;
        begin
            cmd(4'b0111, 2'd0, 11'd0, dm);
            dq_o <= d; dq_oe <= 1'b1;
        end
    endtask

    // legal power-up
    task init_ok;
        begin
            m.sim_reset;
            cke <= 1'b0;
            nops(22900);               // 201.7 us
            @(posedge clk); cke <= 1'b1;
            nops(2);
            preall;  nops(2);          // tRP = 3 clocks
            mrs(11'h037); nop;         // tMRD = 2 clocks
            refr; nops(6);             // tRFC = 7 clocks
            refr; nops(6);
        end
    endtask

    // pass/fail
    task result;
        input ok;
        input [8*40-1:0] name;
        begin
            if (ok) $display("PASS: %0s", name);
            else begin $display("FAIL: %0s", name); fails = fails + 1; end
        end
    endtask
    task expect_err;
        input integer code;
        input [8*40-1:0] name;
        begin
            nops(10);
            result(m.err_cnt[code] > 0, name);
        end
    endtask

    function [31:0] dword;
        input integer n;
        begin
            dword = 32'hC0DE0000 ^ (n * 32'h01010101) ^ (n << 7);
        end
    endfunction

    integer nbad;
    initial begin
        // ------------------------------------------------ legal sequences
        init_ok;
        result(m.err_total == 0, "model_init_clean");

        // write 16 words at bank 1 row 7 col 10, close, reopen, read them back
        act(2'd1, 11'd7); nops(2);
        wr(2'd1, 8'd10, dword(0), 4'h0);
        for (i = 1; i < 16; i = i + 1) wdat(dword(i), 4'h0);
        cmd(4'b0111, 2'd0, 11'd0, 4'hF);          // words 16, 17 masked
        cmd(4'b0010, 2'd1, 11'd0, 4'hF);          // PRECHARGE, DQM still high
        nops(2);
        act(2'd1, 11'd7); nops(2);
        rd(2'd1, 8'd10);
        nops(15);
        pre(2'd1);                                  // READ + 16
        nops(8);
        nbad = 0;
        for (i = 0; i < 16; i = i + 1)
            if (capw[(e0 + 4 + i) & 4095] !== dword(i)) nbad = nbad + 1;
        if (capw[(e0 + 4 + 16) & 4095] !== 32'bz) nbad = nbad + 1;   // no word 16
        result(nbad == 0, "model_burst_read_16_words");
        result(m.err_total == 0, "model_legal_sequence_clean");

        // word 16 and 17 must not have been written (masked)
        result(m.peek(2'd1, 11'd7, 8'd26) === 32'bx && m.peek(2'd1, 11'd7, 8'd27) === 32'bx,
               "model_dqm_masks_write_tail");

        // burst stop ends a read after exactly N words
        act(2'd1, 11'd7); nops(2);
        rd(2'd1, 8'd10);
        nops(4);
        bst;                                        // READ + 5: stops after 5 words
        nops(10);
        nbad = 0;
        for (i = 0; i < 5; i = i + 1)
            if (capw[(e0 + 4 + i) & 4095] !== dword(i)) nbad = nbad + 1;
        if (capw[(e0 + 4 + 5) & 4095] !== 32'bz) nbad = nbad + 1;
        result(nbad == 0, "model_burst_stop_read");
        pre(2'd1); nops(4);
        result(m.err_total == 0, "model_burst_stop_clean");

        // ------------------------------------------------ violations
        init_ok;                                    // tRCD
        act(2'd0, 11'd1); nop; rd(2'd0, 8'd0);
        expect_err(0, "model_flags_trcd");

        init_ok;                                    // tRP
        act(2'd0, 11'd1); nops(4); pre(2'd0); nop; act(2'd0, 11'd1);
        expect_err(1, "model_flags_trp");

        init_ok;                                    // tRAS and tRC
        act(2'd0, 11'd1); nops(2); pre(2'd0); nops(2); act(2'd0, 11'd2);
        nops(10);
        result(m.err_cnt[2] > 0, "model_flags_tras");
        result(m.err_cnt[4] > 0, "model_flags_trc");

        init_ok;                                    // tWR
        act(2'd0, 11'd1); nops(2);
        wr(2'd0, 8'd0, dword(0), 4'h0);
        wdat(dword(1), 4'h0); wdat(dword(2), 4'h0); wdat(dword(3), 4'h0);
        cmd(4'b0010, 2'd0, 11'd0, 4'hF);            // PRE one clock after the last word
        expect_err(6, "model_flags_twr");

        init_ok;                                    // tWR respected: no error
        act(2'd0, 11'd1); nops(2);
        wr(2'd0, 8'd0, dword(0), 4'h0);
        wdat(dword(1), 4'h0); wdat(dword(2), 4'h0); wdat(dword(3), 4'h0);
        cmd(4'b0111, 2'd0, 11'd0, 4'hF);
        cmd(4'b0010, 2'd0, 11'd0, 4'hF);            // PRE two clocks after the last word
        nops(10);
        result(m.err_total == 0, "model_twr_exact_two_clocks_ok");

        // tMRD: REFRESH one clock after MODE REGISTER SET
        m.sim_reset; cke <= 1'b0; nops(22900);
        @(posedge clk); cke <= 1'b1; nops(2);
        preall; nops(2); mrs(11'h037); refr; nops(6); refr; nops(10);
        result(m.err_cnt[7] > 0, "model_flags_tmrd");

        init_ok;                                    // busy bank: second ACTIVATE
        act(2'd0, 11'd1); nops(5); act(2'd0, 11'd2);
        expect_err(9, "model_flags_act_to_open_bank");

        init_ok;                                    // READ to a closed bank
        rd(2'd2, 8'd0);
        expect_err(9, "model_flags_read_to_closed_bank");

        init_ok;                                    // REFRESH with a bank open
        act(2'd3, 11'd5); nops(7); refr;
        expect_err(9, "model_flags_refresh_with_open_bank");

        init_ok;                                    // tRFC
        refr; nops(3); refr;
        expect_err(8, "model_flags_trfc");

        init_ok;                                    // tRRD
        act(2'd0, 11'd1); act(2'd1, 11'd1);
        expect_err(5, "model_flags_trrd");

        init_ok;                                    // starvation: nothing for 200 us
        nops(23000);
        result(m.err_cnt[10] > 0, "model_flags_refresh_starvation");

        init_ok;                                    // refreshing keeps it quiet
        for (i = 0; i < 20; i = i + 1) begin
            nops(1700); refr; nops(6);
        end
        result(m.err_total == 0, "model_refresh_every_15us_clean");

        // init: CKE too early
        m.sim_reset; cke <= 1'b0; nops(11000);
        @(posedge clk); cke <= 1'b1; nops(2);
        result(m.err_cnt[11] > 0, "model_flags_cke_early");

        // init: ACTIVATE before the power-up sequence is complete
        m.sim_reset; cke <= 1'b0; nops(22900);
        @(posedge clk); cke <= 1'b1; nops(2);
        preall; nops(2); act(2'd0, 11'd0); nops(5);
        result(m.err_cnt[11] > 0, "model_flags_act_before_init_done");

        // mode register: CL2 is not what the design needs
        init_ok;
        nops(4);
        mrs(11'h027);
        expect_err(12, "model_flags_wrong_mode");

        // write data that is not driven
        init_ok;
        act(2'd0, 11'd1); nops(2);
        cmd(4'b0100, 2'd0, 11'd0, 4'h0);           // WRITE, nobody drives DQ
        nops(4);
        expect_err(13, "model_flags_undriven_write_data");

        // contention: the controller drives DQ while the part is reading
        init_ok;
        act(2'd0, 11'd1); nops(2);
        rd(2'd0, 8'd0);
        nops(2);
        for (i = 0; i < 8; i = i + 1) wdat(32'h12345678, 4'h0);   // from READ+3 on
        expect_err(14, "model_flags_dq_contention");

        if (fails == 0) $display("ALL TESTS PASSED (tb_sdram_model)");
        else            $display("TESTS FAILED: %0d (tb_sdram_model)", fails);
        $finish;
    end

    initial begin
        #(40_000_000.0);   // 40 ms safety stop
        $display("FAIL: tb_sdram_model timeout");
        $finish;
    end
endmodule
