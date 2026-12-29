// End-to-end check of the snoop chain: pin-level bus (CCK, RGA[8:1], DRD[15:0])
// -> bus_snoop -> beam_sync and paula_audio -> audio_out.
//
// The bus model drives CCK at clk28/8 and, in every slot, the register address
// (as RGA[8:1] = address >> 1) and write data - but only in the single cycle
// that the default taps (0 and 4) sample; every other cycle carries random
// garbage.  So this also proves that the taps, the address bit alignment
// (reg_addr[0] is 0, RGA[1] is reg_addr[1]) and the pairing agree end to end.
//
//  * Lines of 227 slots (1816 cycles).  Slot 0 of each line carries STRHOR
//    ($03C), or STREQU/STRVBL in the first lines of a frame; other slots idle
//    ($1FE), except the audio writes below.  Expect line_stb exactly 9 cycles
//    after the CCK fall of slot 0 (fall + 4 + dat_tap + 1) and a 1816-cycle period.
//  * Audio: AUD0 DMA with PER 4, VOL 64, one throw-away AUDxDAT word and then 4
//    real words, written through the same bus.  The channel output must follow
//    the Paula rules: the first word is never heard, the second write starts the
//    first byte one CCK tick later.
module tb_chain;
    reg clk = 1'b0;
    always #5 clk = ~clk;

    localparam LINES = 6;
    localparam SLOTS = 227;
    localparam J0 = 12;                       // first CCK fall (cycle index)
    localparam NC = J0 + 8 * SLOTS * LINES + 100;

    reg         rst = 1'b1;
    reg         cck_i = 1'b1;
    reg  [8:1]  rga_i = 8'hFF;
    reg  [15:0] drd_i = 16'h0000;

    wire        cck_tick, reg_stb;
    wire [3:0]  cck_ph;
    wire [8:0]  reg_addr;
    wire [15:0] reg_data;

    bus_snoop snoop (.clk28(clk), .rst(rst), .cck_i(cck_i), .rga_i(rga_i), .drd_i(drd_i),
                     .cfg_rga_tap(4'd0), .cfg_dat_tap(4'd4),
                     .cck_tick(cck_tick), .cck_ph(cck_ph), .reg_stb(reg_stb),
                     .reg_addr(reg_addr), .reg_data(reg_data));

    wire        line_stb, vbl, frame_stb, interlaced, cur_long, pal, locked;
    wire [10:0] hcnt;
    wire [9:0]  vcnt, frame_lines;
    beam_sync beam (.clk28(clk), .rst(rst), .reg_stb(reg_stb), .reg_addr(reg_addr),
                    .line_stb(line_stb), .hcnt(hcnt), .vcnt(vcnt), .vbl(vbl),
                    .frame_stb(frame_stb), .frame_lines(frame_lines), .interlaced(interlaced),
                    .cur_long(cur_long), .pal(pal), .locked(locked));

    wire signed [15:0] left, right;
    paula_audio paula (.clk28(clk), .rst(rst), .cck_tick(cck_tick), .reg_stb(reg_stb),
                       .reg_addr(reg_addr), .reg_data(reg_data), .left(left), .right(right));

    wire signed [15:0] pcm_l, pcm_r;
    wire pcm_stb, sclk, lrclk, sdata;
    audio_out aout (.clk28(clk), .rst(rst), .cck_tick(cck_tick), .left(left), .right(right),
                    .pal(pal), .pcm_l(pcm_l), .pcm_r(pcm_r), .pcm_stb(pcm_stb),
                    .i2s_sclk(sclk), .i2s_lrclk(lrclk), .i2s_sdata(sdata));

    // ---- stimulus plan: address / data per slot -----------------------------
    reg [8:0]  s_addr [0:SLOTS*LINES-1];
    reg [15:0] s_data [0:SLOTS*LINES-1];
    integer seed = 32'h13572468;
    integer i;
    // audio words (as the DMA would deliver them), P = 4 -> a word every 8 ticks
    reg [15:0] w [0:3];

    integer cyc = 0;
    integer n_pass = 0, n_fail = 0;
    integer ls_cnt, bad_ls, last_ls, bad_vc;
    integer ev_t [0:7];
    integer tickn = 0;
    integer TL [0:1023];
    integer EXL [0:1023];
    integer first_audio_slot;

    task flag;
        input [8*140-1:0] name;
        input ok;
        begin
            if (ok) begin $display("PASS %0s", name); n_pass = n_pass + 1; end
            else    begin $display("FAIL %0s", name); n_fail = n_fail + 1; end
        end
    endtask

    // pins by cycle
    function pin_cck;
        input integer c;
        begin pin_cck = (c < J0) ? 1'b1 : (((c - J0) % 8) >= 4); end
    endfunction

    always @(posedge clk) begin
        cyc <= cyc + 1;
        rst <= (cyc + 1 < 8);
        cck_i <= pin_cck(cyc + 1);
        // slot of cycle c+1 and phase within it
        begin : drive
            integer c, rel, sl;
            c = cyc + 1;
            rel = (c - J0) % 8; sl = (c - J0) / 8;
            rga_i <= $random(seed);
            drd_i <= $random(seed);
            if (c >= J0 && sl >= 0 && sl < SLOTS*LINES) begin
                if (rel == 3) rga_i <= s_addr[sl][8:1];        // sampled with rga_tap = 0: fall + 3
                if (rel == 7) drd_i  <= s_data[sl];            // dat_tap = 4: fall + 7
            end
        end
    end

    // ---- observation ------------------------------------------------------------------
    always @(posedge clk) begin
        if (line_stb && cyc < J0 + 8 * SLOTS * LINES) begin
            ls_cnt = ls_cnt + 1;
            if (vcnt != ls_cnt - 1 || vbl != (ls_cnt <= 3)) bad_vc = bad_vc + 1;
            if (ls_cnt == 1) begin
                // first line start: slot 0 falls at J0, strobe visible J0+8, line_stb J0+9
                if (cyc != J0 + 9) bad_ls = bad_ls + 1;
            end else begin
                if (cyc - last_ls != 1816) bad_ls = bad_ls + 1;
            end
            last_ls = cyc;
        end
        if (cck_tick) begin
            if (tickn < 1024) TL[tickn] = left;
            tickn = tickn + 1;
        end
    end

    integer m, k, E0, dslot, nb, n;
    integer sb [0:7];
    initial begin
        ls_cnt = 0; bad_ls = 0; last_ls = 0; bad_vc = 0;
        for (i = 0; i < SLOTS*LINES; i = i + 1) begin s_addr[i] = 9'h1FE; s_data[i] = 16'h0000; end
        for (i = 0; i < 1024; i = i + 1) begin TL[i] = 0; EXL[i] = 0; end
        // line strobes
        for (i = 0; i < LINES; i = i + 1) begin
            s_addr[i*SLOTS] = (i < 2) ? 9'h038 : (i < 3) ? 9'h03A : 9'h03C;
            s_data[i*SLOTS] = 16'hBEEF;
        end
        // idle slots (address $1FE) carry random data, which must be ignored
        for (i = 12; i < 80; i = i + 1) s_data[i] = $random(seed);
        // audio on channel 0 through the bus: DMA on, PER 4, VOL 64, words
        w[0] = 16'h7F81; w[1] = 16'h8001; w[2] = 16'hFF00; w[3] = 16'h1234;
        s_addr[5]  = 9'h096; s_data[5]  = 16'h8201;       // DMACON: SET DMAEN|AUD0EN
        s_addr[6]  = 9'h0A6; s_data[6]  = 16'h0004;       // AUD0PER
        s_addr[7]  = 9'h0A8; s_data[7]  = 16'h0040;       // AUD0VOL
        s_addr[8]  = 9'h0AA; s_data[8]  = 16'h6D93;       // AUD0DAT: throw-away first DMA word (not played)
        s_addr[9]  = 9'h0AA; s_data[9]  = w[0];           // AUD0DAT: second write, this word plays
        dslot = 9;
        // The write in slot s comes after tick s+1, and the first byte starts one tick
        // after the second write: E0 = (dslot+1) + 1.  Word k is delivered the slot after
        // word k-1 started to play; each word lasts 2*4 ticks.
        E0 = (dslot + 1) + 1;
        for (k = 1; k < 4; k = k + 1) begin
            s_addr[E0 + 8*(k-1) + 1 - 1] = 9'h0AA;       // slot index = tick - 1
            s_data[E0 + 8*(k-1) + 1 - 1] = w[k];
        end

        // expected left at tick n+1 is 2*64*sample[n] ...: bytes and their tick ranges
        // sample after tick edge n: byte b (0..7) holds for ticks E0+4b .. E0+4b+3
        for (n = 0; n < 1024; n = n + 1) EXL[n] = 0;
        for (k = 0; k < 4; k = k + 1) begin
            for (nb = 0; nb < 2; nb = nb + 1) begin
                for (n = 0; n < 4; n = n + 1) begin : fillb
                    integer idx, sv;
                    reg [7:0] bb;
                    idx = E0 + 8*k + 4*nb + n;
                    bb = nb ? w[k][7:0] : w[k][15:8];
                    sv = (bb >= 128) ? bb - 256 : bb;
                    EXL[idx + 1] = 2 * 64 * sv;        // the mix lags the channel by one tick
                end
            end
        end

        // run
        wait (cyc > NC - 50);
        flag("chain: first line_stb 9 cycles after the first strobe slot's CCK fall, then every 1816 cycles",
             bad_ls == 0 && ls_cnt == LINES);
        begin : audio_cmp
            integer bad, first;
            bad = 0; first = -1;
            // TL[j] is left as read in the cycle of the (j+1)-th tick = the value after j ticks
            for (n = 0; n <= E0 + 32; n = n + 1)   // after the last word the channel replays it (DMA still on)
                if (TL[n] !== EXL[n]) begin if (bad == 0) first = n; bad = bad + 1; end
            if (bad != 0) $display("  first audio mismatch after %0d ticks: got %0d want %0d", first, TL[first], EXL[first]);
            flag("chain: DMA audio written over the pin-level bus plays exactly (4 words, P=4, ch0 -> left)", bad == 0);
        end
        // frame state after two STREQU lines, one STRVBL line, STRHOR lines
        flag("chain: vcnt counts lines 0..5 and vbl is high on lines 0-2 (STREQU, STREQU, STRVBL) then low (STRHOR)",
             bad_vc == 0 && ls_cnt == LINES);
        $display("chain: %0d checks passed, %0d failed", n_pass, n_fail);
        if (n_fail == 0) $display("PASS tb_chain all");
        else             $display("FAIL tb_chain");
        $finish;
    end
endmodule
