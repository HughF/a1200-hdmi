`timescale 1ns/1ps
module tb_cfg_regs;
    reg clk = 0, rst = 1; always #17.6 clk = ~clk;
    reg reg_stb = 0; reg [8:0] reg_addr = 0; reg [15:0] reg_data = 0;
    wire [2:0] mode; wire [3:0] rga_tap, dat_tap; wire [10:0] h_start, h_width;
    wire [9:0] v_start, v_rows; wire fswap, fprog, wide, dvi, adc, binv; wire [15:0] lphase; wire [3:0] cphase; wire commit;
    cfg_regs dut (.clk(clk), .rst(rst), .reg_stb(reg_stb), .reg_addr(reg_addr), .reg_data(reg_data),
        .mode(mode), .cfg_rga_tap(rga_tap), .cfg_dat_tap(dat_tap), .cfg_h_start(h_start),
        .cfg_h_width(h_width), .cfg_v_start(v_start), .cfg_v_rows(v_rows), .cfg_field_swap(fswap),
        .cfg_force_prog(fprog), .cfg_wide(wide), .cfg_dvi(dvi), .cfg_audio_adc(adc), .cfg_blank_inv(binv), .cfg_lock_phase(lphase), .cfg_cap_phase(cphase), .commit_stb(commit));
    integer pass = 0, fail = 0, commits = 0;
    always @(posedge clk) if (commit) commits = commits + 1;
    task chk(input ok, input [255:0] what);
        begin if (ok) pass = pass + 1; else begin fail = fail + 1; $display("FAIL %0s", what); end end
    endtask
    task slot(input [8:0] a, input [15:0] d);
        begin @(negedge clk); reg_stb = 1; reg_addr = a; reg_data = d;
              @(negedge clk); reg_stb = 0; repeat (3) @(negedge clk); end
    endtask
    task noise; begin slot(9'h1FE, $random); slot(9'h180, 16'hA1C0); slot(9'h1FC, 16'hFF5A); end endtask
    task wr(input [7:0] i, input [7:0] v);
        begin slot(9'h1F0, 16'hA1C0); noise; slot(9'h1F0, {i, v}); end
    endtask
    wire defaults = mode == 0 && rga_tap == 0 && dat_tap == 4 && h_start == 360 && h_width == 1440
                 && v_start == 26 && v_rows == 286 && !fswap && !fprog && !wide && !dvi && !adc && !binv && lphase == 0 && cphase == 15;
    initial begin
        repeat (4) @(negedge clk); rst = 0;
        chk(defaults, "reset defaults");
        // unarmed writes do nothing, even a commit-shaped one
        slot(9'h1F0, 16'h0005); slot(9'h1F0, 16'hFF5A);
        chk(defaults && commits == 0, "unarmed ignored");
        // shadow writes do not show until commit
        wr(8'h00, 8'h05); wr(8'h01, 8'h73); wr(8'h02, 8'h23); wr(8'h03, 8'hF1);
        wr(8'h04, 8'h45); wr(8'h05, 8'h02); wr(8'h06, 8'h67); wr(8'h07, 8'hFE);
        wr(8'h08, 8'h89); wr(8'h09, 8'h01); wr(8'h0A, 8'hFD); wr(8'h0B, 8'hCD); wr(8'h0C, 8'hAB); wr(8'h0D, 8'hF6);
        chk(defaults && commits == 0, "shadow hidden before commit");
        // wrong commit value
        wr(8'hFF, 8'h5B); chk(defaults && commits == 0, "bad commit value ignored");
        wr(8'hFF, 8'h5A);
        chk(commits == 1, "one commit strobe");
        chk(mode == 5, "mode"); chk(rga_tap == 3 && dat_tap == 7, "taps");
        chk(h_start == 11'h123, "h_start"); chk(h_width == 11'h245, "h_width");
        chk(v_start == 10'h267, "v_start"); chk(v_rows == 10'h189, "v_rows");
        chk(fswap && !fprog && wide && dvi && adc, "flags"); chk(lphase == 16'hABCD, "lock_phase"); chk(cphase == 4'h6, "cap_phase");
        // arming lasts for one write only
        slot(9'h1F0, 16'hA1C0); slot(9'h1F0, 16'h0002); slot(9'h1F0, 16'h0003);
        wr(8'hFF, 8'h5A); chk(mode == 2 && commits == 2, "armed for one write only");
        // magic twice: second is taken as index $A1 (unused), block disarms
        slot(9'h1F0, 16'hA1C0); slot(9'h1F0, 16'hA1C0); slot(9'h1F0, 16'h0004);
        wr(8'hFF, 8'h5A); chk(mode == 2 && commits == 3, "double magic disarms");
        // other registers carrying the magic do not arm
        slot(9'h1F2, 16'hA1C0); slot(9'h1F0, 16'h0001);
        wr(8'hFF, 8'h5A); chk(mode == 2, "magic on another register ignored");
        // reg_stb low: nothing
        @(negedge clk); reg_addr = 9'h1F0; reg_data = 16'hA1C0; @(negedge clk);
        reg_data = 16'h0001; @(negedge clk); reg_addr = 0;
        wr(8'hFF, 8'h5A); chk(mode == 2, "needs reg_stb");
        // address is compared on all nine bits
        slot(9'h0F0, 16'hA1C0); slot(9'h1F0, 16'h0001);
        wr(8'hFF, 8'h5A); chk(mode == 2, "magic at $0F0 ignored");
        slot(9'h1F0, 16'hA1C0); slot(9'h0F0, 16'h0001); slot(9'h1F0, 16'h0100);
        wr(8'hFF, 8'h5A); chk(mode == 2, "data at $0F0 ignored");
        // commit key is compared on all eight bits
        wr(8'h00, 8'h03); wr(8'hFF, 8'h0A); wr(8'hFF, 8'h50);
        chk(mode == 2, "partial commit key ignored");
        wr(8'h00, 8'h02);
        // defaults: wrong key, then right key, then commit
        wr(8'hFE, 8'h00); wr(8'hFF, 8'h5A); chk(mode == 2 && h_start == 11'h123, "bad defaults key ignored");
        wr(8'hFE, 8'hA5); chk(mode == 2, "defaults wait for commit");
        wr(8'hFF, 8'h5A); chk(defaults, "defaults restored");
        // each byte lands only in its own field
        wr(8'h03, 8'h07); wr(8'hFF, 8'h5A);
        chk(h_start == {3'd7, 8'd104} && h_width == 1440 && v_start == 26 && v_rows == 286 && mode == 0, "byte isolation");
        wr(8'h0A, 8'h02); wr(8'hFF, 8'h5A); chk(!fswap && fprog && !wide && !dvi && !adc, "force_prog flag");
        wr(8'h0A, 8'h08); wr(8'hFF, 8'h5A); chk(dvi && !adc && !fprog, "dvi flag");
        wr(8'h0A, 8'h10); wr(8'hFF, 8'h5A); chk(!dvi && adc && !binv, "audio_adc flag");
        wr(8'h0A, 8'h20); wr(8'hFF, 8'h5A); chk(binv && !adc && !dvi && !wide, "blank_inv flag");
        wr(8'h0A, 8'h04); wr(8'hFF, 8'h5A); chk(wide && !dvi && !adc && !fprog && !fswap, "wide flag");
        // the unlock word is compared on all sixteen bits
        wr(8'h00, 8'h00); wr(8'hFF, 8'h5A); chk(mode == 0, "mode 0 before unlock test");
        slot(9'h1F0, 16'h00C0); slot(9'h1F0, 16'h0005); slot(9'h1F0, 16'hA1C0); slot(9'h1F0, 16'hFF5A);
        chk(mode == 0, "unlock word with wrong high byte ignored");
        slot(9'h1F0, 16'hA100); slot(9'h1F0, 16'h0005); slot(9'h1F0, 16'hA1C0); slot(9'h1F0, 16'hFF5A);
        chk(mode == 0, "unlock word with wrong low byte ignored");
        rst = 1; repeat (2) @(negedge clk); rst = 0; @(negedge clk);
        chk(defaults, "reset restores");
        $display("tb_cfg_regs: %0d passed, %0d failed", pass, fail);
        if (fail == 0) $display("PASS"); else $display("FAIL");
        $finish;
    end
endmodule
