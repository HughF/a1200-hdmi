// Self-checking testbench for paula_audio (+ paula_chan).
//
// Every test builds, from the Hardware Reference Manual rules stated in the
// comments, the exact value that left/right must have after every CCK tick, and
// compares all of them.  The expectations are written as explicit timelines
// (which byte is held on which ticks, which volume applies when), not by running
// a copy of the channel logic.
//
// Time base.  A "tick edge" T(n) is the clock edge ending the n-th cycle with
// cck_tick high after reset.  "After T(t)" means: in the bus slot between T(t)
// and T(t+1) (the testbench drives one reg_stb per slot, 5 cycles after the
// tick).  left/right are registered; "L[n]" is their value just after T(n).
//
// Rules used for the expectations (HRM audio chapter, plus the documented
// timing of this implementation - see paula_chan.v):
//  R1  Start.  A DMA channel (DMAEN and its AUDxEN set) needs two AUDxDAT writes:
//      the first (state 001 -> 101) is a throw-away word and is never played;
//      the word of the second write (101 -> 010) plays.  If the second write is
//      after T(m) the first byte starts at tick edge E0 = m + 1.  A non-DMA
//      channel (DMA off, own INTREQ bit clear) starts on its single AUDxDAT write
//      the same way: write after T(m), first byte at E0 = m + 1.  (The one tick
//      is the latency of this implementation; the HRM gives no absolute figure.)
//      DMA off in 001 or 101 returns the channel to idle; the next DMA start
//      needs two writes again.
//  R2  A word plays as high byte then low byte (bits 15-8, then 7-0), each held
//      for exactly AUDxPER ticks; the next word follows without a gap.
//  R3  AUDxPER is sampled when a byte starts; a write in mid-byte takes effect
//      at the next byte.  A write after T(E-1) is seen by a byte starting at
//      edge E, a write after T(E) is not.
//  R4  Output = 2 * (sample * volume) summed over the channels of a side; channels
//      0 and 3 go left, 1 and 2 go right; volume 0..64, register values 64..127
//      count as 64.  The mix at T(n) uses the channel state left by T(n-1) and any
//      register write made after T(n-1).
//  R5  A channel stopped at the end of a word holds its last sample.
//  R6  A modulator channel (ADKCON attach bit) is silent; when it starts a word,
//      the 16-bit word is written to the next channel's AUDxVOL (low 7 bits) or
//      AUDxPER; the new value is seen by the mix at the tick edge of that word
//      start (volume) / by bytes starting after it (period).
module tb_paula_audio;
    localparam NT = 1200;

    reg clk = 1'b0;
    always #5 clk = ~clk;

    reg         rst = 1'b1;
    reg         reg_stb = 1'b0;
    reg  [8:0]  reg_addr = 9'h1FE;
    reg  [15:0] reg_data = 16'h0000;
    reg         tick = 1'b1;
    wire signed [15:0] left, right;

    paula_audio dut (.clk28(clk), .rst(rst), .cck_tick(tick), .reg_stb(reg_stb),
                     .reg_addr(reg_addr), .reg_data(reg_data), .left(left), .right(right));

    // ---- clocking: tick in every cycle with cyc % 8 == 0 ------------------
    integer cyc = 0;
    integer tn = 0;
    always @(posedge clk) begin
        cyc  <= cyc + 1;
        tick <= (((cyc + 1) % 8) == 0);
        if (rst) tn <= 0;
        else if (tick) tn <= tn + 1;
    end

    integer TL [0:NT-1];
    integer TR [0:NT-1];
    always @(posedge clk)
        if (tick && !rst && tn < NT) begin
            TL[tn] <= left;
            TR[tn] <= right;
        end

    // ---- register address helpers -----------------------------------------
    localparam [8:0] A_DMACON = 9'h096, A_INTREQ = 9'h09C, A_ADKCON = 9'h09E;
    function [8:0] A_PER; input integer ch; A_PER = 9'h0A6 + 9'h010 * ch; endfunction
    function [8:0] A_VOL; input integer ch; A_VOL = 9'h0A8 + 9'h010 * ch; endfunction
    function [8:0] A_DAT; input integer ch; A_DAT = 9'h0AA + 9'h010 * ch; endfunction

    // ---- schedule of bus writes (one per slot) ----------------------------
    reg         wv [0:NT-1];
    reg  [8:0]  wa [0:NT-1];
    reg  [15:0] wd [0:NT-1];
    integer Wt;      // tick actually used by the last W / Wb

    // ---- expectation arrays --------------------------------------------------
    integer S  [0:4*NT-1];     // sample (signed byte) after T(n), by ch*NT+n
    integer V  [0:4*NT-1];     // effective volume 0..64 in force before T(n+1)
    reg     MU [0:4*NT-1];     // channel muted (modulator)
    integer EXL [0:NT-1];
    integer EXR [0:NT-1];
    reg [15:0] WC [0:63];      // words per channel: WC[ch*16+k]
    integer EW [0:63];         // start edge of word k: EW[ch*16+k]
    integer EB [0:3];          // edge after the last expected byte, per channel
    // modulation events as the expectation sees them
    integer me_ch [0:63]; integer me_kind [0:63]; integer me_t [0:63]; integer me_v [0:63];
    integer nme;

    integer n_pass = 0, n_fail = 0;

    task clr;
        integer i;
        begin
            for (i = 0; i < NT; i = i + 1) begin
                wv[i] = 1'b0; wa[i] = 9'd0; wd[i] = 16'd0; EXL[i] = 0; EXR[i] = 0;
            end
            for (i = 0; i < 4*NT; i = i + 1) begin S[i] = 0; V[i] = 0; MU[i] = 1'b0; end
            for (i = 0; i < 64; i = i + 1) begin WC[i] = 16'd0; EW[i] = 0; end
            for (i = 0; i < 4; i = i + 1) EB[i] = 0;
            nme = 0;
        end
    endtask

    task W;
        input integer t;
        input [8:0] a;
        input [15:0] d;
        begin
            if (t < 1 || t >= NT) $display("TB BUG: write at tick %0d out of range", t);
            else if (wv[t]) $display("TB BUG: slot after T(%0d) already used (addr %h vs %h)", t, wa[t], a);
            wv[t] = 1'b1; wa[t] = a; wd[t] = d; Wt = t;
        end
    endtask

    // like W but take the first free slot at or after t
    task Wb;
        input integer t;
        input [8:0] a;
        input [15:0] d;
        integer tt;
        begin
            tt = t;
            while (tt < NT && wv[tt]) tt = tt + 1;
            W(tt, a, d);
        end
    endtask

    function integer sbyte;
        input [7:0] b;
        begin sbyte = (b >= 8'd128) ? (b - 256) : b; end
    endfunction

    function integer effvol;
        input integer v;
        begin effvol = (v >= 64) ? 64 : v; end
    endfunction

    task exp_put;
        input integer ch;
        input integer from;
        input integer to_;
        input integer val;
        integer n;
        begin
            for (n = from; n < to_ && n < NT; n = n + 1) S[ch*NT + n] = val;
        end
    endtask

    task exp_vol;
        input integer ch;
        input integer from;
        input integer to_;
        input integer vol;
        integer n;
        begin
            for (n = from; n < to_ && n < NT; n = n + 1) V[ch*NT + n] = effvol(vol);
        end
    endtask

    task exp_mute;
        input integer ch;
        input integer from;
        input integer to_;
        integer n;
        begin
            for (n = from; n < to_ && n < NT; n = n + 1) MU[ch*NT + n] = 1'b1;
        end
    endtask

    task mod_add;
        input integer ch;      // target channel
        input integer kind;    // 0 volume, 1 period
        input integer t;       // tick edge at which the modulator's word starts
        input integer v;
        begin
            me_ch[nme] = ch; me_kind[nme] = kind; me_t[nme] = t; me_v[nme] = v;
            nme = nme + 1;
        end
    endtask

    // AUDxPER in force for a byte starting at edge E: last CPU write after T(t<=E-1)
    // or modulation word started at an edge <= E-1
    function integer per_at;
        input integer ch;
        input integer E;
        integer t, best_t, v, i;
        begin
            best_t = -1; v = 0;
            for (t = 1; t <= E - 1 && t < NT; t = t + 1)
                if (wv[t] && wa[t] == A_PER(ch)) begin best_t = t; v = wd[t]; end
            for (i = 0; i < nme; i = i + 1)
                if (me_ch[i] == ch && me_kind[i] == 1 && me_t[i] <= E - 1 && me_t[i] >= best_t) begin
                    best_t = me_t[i]; v = me_v[i];
                end
            per_at = v;
        end
    endfunction

    // volume register in force before T(n+1)
    function integer vol_at;
        input integer ch;
        input integer n;
        integer t, best_t, v, i;
        begin
            best_t = -1; v = 0;
            for (t = 1; t <= n && t < NT; t = t + 1)
                if (wv[t] && wa[t] == A_VOL(ch)) begin best_t = t; v = wd[t] & 16'h007F; end
            for (i = 0; i < nme; i = i + 1)
                if (me_ch[i] == ch && me_kind[i] == 0 && me_t[i] <= n && me_t[i] >= best_t) begin
                    best_t = me_t[i]; v = me_v[i] & 16'h007F;
                end
            vol_at = v;
        end
    endfunction

    // volume timeline: CPU writes after T(t) and modulation words started at edge t
    // are in force from index t on
    task fill_vol;
        input integer ch;
        input integer to_;
        integer n, i, cur;
        begin
            cur = 0;
            for (n = 0; n < to_ && n < NT; n = n + 1) begin
                if (n >= 1 && wv[n] && wa[n] == A_VOL(ch)) cur = wd[n] & 16'h007F;
                for (i = 0; i < nme; i = i + 1)
                    if (me_ch[i] == ch && me_kind[i] == 0 && me_t[i] == n) cur = me_v[i] & 16'h007F;
                V[ch*NT + n] = effvol(cur);
            end
        end
    endtask

    // Expected sample timeline of a DMA channel whose first byte starts at edge E0:
    // R2 / R3.  Records EW[] (start of each word) and EB[ch] (end of last byte).
    task exp_dma;
        input integer ch;
        input integer E0;
        input integer nbytes;
        integer b, E, P;
        reg [15:0] w;
        begin
            E = E0;
            for (b = 0; b < nbytes; b = b + 1) begin
                P = per_at(ch, E);
                w = WC[ch*16 + b/2];
                if (b % 2 == 0) EW[ch*16 + b/2] = E;
                exp_put(ch, E, E + P, (b % 2 == 0) ? sbyte(w[15:8]) : sbyte(w[7:0]));
                E = E + P;
            end
            EB[ch] = E;
        end
    endtask

    // R4 mix
    task mk_exp;
        input integer n_hi;
        integer n;
        begin
            EXL[0] = 0; EXR[0] = 0;
            for (n = 1; n <= n_hi && n < NT; n = n + 1) begin
                EXL[n] = 2 * ((MU[0*NT+n-1] ? 0 : S[0*NT+n-1] * V[0*NT+n-1]) +
                              (MU[3*NT+n-1] ? 0 : S[3*NT+n-1] * V[3*NT+n-1]));
                EXR[n] = 2 * ((MU[1*NT+n-1] ? 0 : S[1*NT+n-1] * V[1*NT+n-1]) +
                              (MU[2*NT+n-1] ? 0 : S[2*NT+n-1] * V[2*NT+n-1]));
            end
        end
    endtask

    // ---- bus / run helpers ------------------------------------------------------
    task wr_now;
        input [8:0] a;
        input [15:0] d;
        begin
            @(posedge clk);
            while ((cyc % 8) != 4) @(posedge clk);
            reg_stb <= 1'b1; reg_addr <= a; reg_data <= d;
            @(posedge clk);
            reg_stb <= 1'b0; reg_addr <= 9'h1FE; reg_data <= 16'h0000;
        end
    endtask

    task dut_reset;
        begin
            @(posedge clk);
            while ((cyc % 8) != 2) @(posedge clk);
            rst <= 1'b1;
            repeat (3) @(posedge clk);
            rst <= 1'b0;
            @(posedge clk);
        end
    endtask

    task run_sched;
        input integer nticks;
        integer t;
        begin
            dut_reset;
            for (t = 1; t <= nticks; t = t + 1) begin
                while (tn < t) @(posedge clk);
                if (wv[t]) wr_now(wa[t], wd[t]);
            end
            while (tn < nticks + 2) @(posedge clk);
        end
    endtask

    // compare the L/R trace with the expectation for ticks n_lo..n_hi
    task cmp;
        input [8*120-1:0] name;
        input integer n_lo;
        input integer n_hi;
        integer n, bad, first;
        begin
            bad = 0; first = -1;
            for (n = n_lo; n <= n_hi; n = n + 1)
                if (TL[n] !== EXL[n] || TR[n] !== EXR[n]) begin
                    if (bad == 0) first = n;
                    bad = bad + 1;
                end
            if (bad == 0) begin
                $display("PASS %0s", name);
                n_pass = n_pass + 1;
            end else begin
                $display("FAIL %0s: %0d ticks differ, first at tick %0d: L %0d (want %0d), R %0d (want %0d)",
                         name, bad, first, TL[first], EXL[first], TR[first], EXR[first]);
                n_fail = n_fail + 1;
            end
        end
    endtask

    task flag;
        input [8*120-1:0] name;
        input ok;
        begin
            if (ok) begin $display("PASS %0s", name); n_pass = n_pass + 1; end
            else    begin $display("FAIL %0s", name); n_fail = n_fail + 1; end
        end
    endtask

    // Start DMA on channel ch in the standard way: DMACON set after T(t0), PER, VOL,
    // the throw-away first AUDxDAT word after T(t0+3), the real first word after
    // T(t0+4) -> E0 = t0 + 5.  Returns E0 in `E0`.
    localparam [15:0] DUMMY = 16'h6D93;     // throw-away word: +109, -109 (never to be heard)
    integer E0;
    task dma_start;
        input integer ch;
        input integer per;
        input integer vol;
        input integer t0;       // tick of the DMACON write
        begin
            W(t0,     A_DMACON, 16'h8200 | (16'h0001 << ch));
            W(t0 + 1, A_PER(ch), per);
            W(t0 + 2, A_VOL(ch), vol);
            W(t0 + 3, A_DAT(ch), DUMMY);
            W(t0 + 4, A_DAT(ch), WC[ch*16 + 0]);
            E0 = Wt + 1;
        end
    endtask

    // schedule AUDxDAT writes for words 1..nw-1 of ch, each one tick after the
    // previous word started (needs EW[] from exp_dma)
    task feed;
        input integer ch;
        input integer nw;
        integer k;
        begin
            for (k = 1; k < nw; k = k + 1) begin
                Wb(EW[ch*16 + k - 1] + 1, A_DAT(ch), WC[ch*16 + k]);
                if (Wt >= EW[ch*16 + k]) $display("TB BUG: word %0d of ch%0d fed too late", k, ch);
            end
        end
    endtask

    // fixed word lists
    task words_a;
        input integer ch;
        begin
            WC[ch*16+0] = 16'h7F81;   // +127, -127
            WC[ch*16+1] = 16'h8001;   // -128, +1
            WC[ch*16+2] = 16'hFF00;   // -1, 0
            WC[ch*16+3] = 16'h1234;   // 18, 52
            WC[ch*16+4] = 16'hEDCB;   // -19, -53
            WC[ch*16+5] = 16'h5AA5;   // 90, -91
            WC[ch*16+6] = 16'h0F8F;   // 15, -113
            WC[ch*16+7] = 16'hC03F;   // -64, 63
        end
    endtask

    // ===================================================================
    integer ch, i, k, v, P, nb, Eend, tt, side, link, mode;
    integer TY = 11;
    integer vol_list [0:12];
    reg [15:0] wmod [0:15];
    reg [8*120-1:0] nm;

    initial begin
        for (i = 0; i < NT; i = i + 1) begin TL[i] = 0; TR[i] = 0; end
        vol_list[0] = 0;  vol_list[1] = 1;  vol_list[2] = 2;   vol_list[3] = 17;  vol_list[4] = 31;
        vol_list[5] = 32; vol_list[6] = 33; vol_list[7] = 48;  vol_list[8] = 63;  vol_list[9] = 64;
        vol_list[10] = 65; vol_list[11] = 100; vol_list[12] = 127;
        clr;
        @(posedge clk);

        // =================================================================
        // T1  DMA playback of each channel alone: HRM "audio DMA": each byte
        //     of every word is output for AUDxPER colour clocks, high byte first.
        // =================================================================
        for (ch = 0; ch < 4; ch = ch + 1) begin
            clr; words_a(ch); P = 7;
            dma_start(ch, P, 64, 2);
            exp_dma(ch, E0, 8);                // 4 words
            feed(ch, 4);
            fill_vol(ch, E0 + 8*P + 6);
            mk_exp(E0 + 8*P);
            run_sched(E0 + 8*P + 4);
            case (ch)
                0: nm = "T1 DMA ch0 alone: left only, 8 bytes x 7 ticks, exact";
                1: nm = "T1 DMA ch1 alone: right only, 8 bytes x 7 ticks, exact";
                2: nm = "T1 DMA ch2 alone: right only, 8 bytes x 7 ticks, exact";
                default: nm = "T1 DMA ch3 alone: left only, 8 bytes x 7 ticks, exact";
            endcase
            cmp(nm, 0, E0 + 8*P);
        end

        // periods 1, 2, 3, 16 and a long one on ch0 (R2: byte length == AUDxPER)
        for (i = 0; i < 5; i = i + 1) begin
            clr; words_a(0);
            case (i) 0: P = 1; 1: P = 2; 2: P = 3; 3: P = 16; default: P = 40; endcase
            dma_start(0, P, 64, 2);
            exp_dma(0, E0, 8);
            feed(0, 4);
            fill_vol(0, NT);
            mk_exp(E0 + 8*P);
            run_sched(E0 + 8*P + 4);
            case (i)
                0: nm = "T1 period 1: each byte one tick";
                1: nm = "T1 period 2: each byte two ticks";
                2: nm = "T1 period 3: each byte three ticks";
                3: nm = "T1 period 16: each byte sixteen ticks";
                default: nm = "T1 period 40: each byte forty ticks";
            endcase
            cmp(nm, 0, E0 + 8*P);
        end

        // =================================================================
        // T2  Volume: output = sample x volume; 0 silences, 64 is full scale,
        //     register values 64..127 count as 64 (HRM: bit 6 forces maximum).
        // =================================================================
        for (i = 0; i < 13; i = i + 1) begin
            ch = i % 4; v = vol_list[i]; P = 3;
            clr; words_a(ch);
            dma_start(ch, P, v, 2);
            exp_dma(ch, E0, 8);
            feed(ch, 4);
            fill_vol(ch, NT);
            mk_exp(E0 + 8*P);
            run_sched(E0 + 8*P + 4);
            $sformat(nm, "T2 volume %0d on ch%0d: output = sample x min(vol,64) x 2", v, ch);
            cmp(nm, 0, E0 + 8*P);
        end

        // volume writes take effect in mid-byte, on the next tick
        clr; words_a(0); P = 12;
        dma_start(0, P, 64, 2);
        exp_dma(0, E0, 8); feed(0, 4);
        W(E0 + 3,  A_VOL(0), 10);      // inside the first high byte
        W(E0 + 15, A_VOL(0), 0);       // inside the first low byte
        W(E0 + 27, A_VOL(0), 1);
        W(E0 + 40, A_VOL(0), 64);
        fill_vol(0, NT);
        mk_exp(E0 + 8*P);
        run_sched(E0 + 8*P + 4);
        cmp("T2 volume changed in mid-byte: new volume from the next tick", 0, E0 + 8*P);

        // =================================================================
        // T3  Period changes in mid-stream (R3).  PER 6 -> 4 -> 9 -> 5 with writes
        //     inside a byte, one tick before a byte starts, and on the tick a
        //     byte starts.
        // =================================================================
        clr; words_a(1);
        dma_start(1, 6, 64, 2);
        // E0 = 7.  Byte 0 starts at 7 with the old period 6.
        W(E0 + 2, A_PER(1), 4);        // after T(9), inside byte 0: byte 0 stays 6 ticks (7..13)
        // byte 1: 13..17, byte 2: 17..21 (period 4)
        W(E0 + 13, A_PER(1), 9);       // after T(20): seen by the byte starting at edge 21 -> byte 3 is 21..30
        // byte 4 starts at edge 30
        W(E0 + 23, A_PER(1), 5);       // after T(30): NOT seen by the byte starting at edge 30 (30..39);
                                       // bytes 5, 6, 7 are 5 ticks: 39..44..49..54
        exp_dma(1, E0, 8);
        feed(1, 4);
        fill_vol(1, NT);
        mk_exp(EB[1]);
        run_sched(EB[1] + 4);
        flag("T3 byte durations follow PER sampled at each byte start (6,4,4,9,9,5,5,5)",
             (EB[1] - E0) == (6+4+4+9+9+5+5+5));
        cmp("T3 period changed mid-stream: byte lengths and boundary cases", 0, EB[1]);

        // =================================================================
        // T4  All four channels together: L = ch0 + ch3, R = ch1 + ch2.
        // =================================================================
        clr;
        words_a(0); words_a(1); words_a(2); words_a(3);
        WC[1*16+0] = 16'h2040; WC[1*16+1] = 16'hE0D0; WC[1*16+2] = 16'h0A0B; WC[1*16+3] = 16'h8F70;
        WC[2*16+0] = 16'h9C64; WC[2*16+1] = 16'h1BE5; WC[2*16+2] = 16'hF21E; WC[2*16+3] = 16'h7788;
        WC[3*16+0] = 16'h0102; WC[3*16+1] = 16'hFEFD; WC[3*16+2] = 16'h8E72; WC[3*16+3] = 16'h3C96;
        W(2, A_DMACON, 16'h820F);
        for (ch = 0; ch < 4; ch = ch + 1) begin
            W(3 + 3*ch, A_PER(ch), 5 + ch);
        end
        // volumes 64, 40, 27, 64 and first words, in free slots
        Wb(4, A_VOL(0), 64); Wb(4, A_VOL(1), 40); Wb(4, A_VOL(2), 27); Wb(4, A_VOL(3), 64);
        for (ch = 0; ch < 4; ch = ch + 1) Wb(17 + ch, A_DAT(ch), DUMMY);
        for (ch = 0; ch < 4; ch = ch + 1) begin
            Wb(21 + ch, A_DAT(ch), WC[ch*16]);
            EW[ch*16] = Wt + 1;
        end
        for (ch = 0; ch < 4; ch = ch + 1) begin
            exp_dma(ch, EW[ch*16], 8);
            feed(ch, 4);
            fill_vol(ch, NT);
        end
        Eend = EB[0]; for (ch = 1; ch < 4; ch = ch + 1) if (EB[ch] < Eend) Eend = EB[ch];
        mk_exp(Eend);
        run_sched(Eend + 4);
        cmp("T4 four channels at once, periods 5,6,7,8, volumes 64,40,27,64", 0, Eend);

        // extremes: two channels per side at full scale and opposite extremes
        for (side = 0; side < 2; side = side + 1) begin
            clr;
            for (k = 0; k < 2; k = k + 1) begin
                ch = (side == 0) ? (k ? 3 : 0) : (k ? 2 : 1);
                WC[ch*16+0] = 16'h8080; WC[ch*16+1] = 16'h7F7F; WC[ch*16+2] = 16'h807F; WC[ch*16+3] = 16'h7F80;
            end
            W(2, A_DMACON, 16'h820F);
            for (ch = 0; ch < 4; ch = ch + 1) begin
                if ((side == 0 && (ch == 0 || ch == 3)) || (side == 1 && (ch == 1 || ch == 2))) begin
                    Wb(3, A_PER(ch), 4); Wb(3, A_VOL(ch), 64);
                end
            end
            for (ch = 0; ch < 4; ch = ch + 1)
                if ((side == 0 && (ch == 0 || ch == 3)) || (side == 1 && (ch == 1 || ch == 2)))
                    Wb(8, A_DAT(ch), DUMMY);
            for (ch = 0; ch < 4; ch = ch + 1)
                if ((side == 0 && (ch == 0 || ch == 3)) || (side == 1 && (ch == 1 || ch == 2))) begin
                    Wb(11, A_DAT(ch), WC[ch*16]);
                    EW[ch*16] = Wt + 1;
                end
            for (ch = 0; ch < 4; ch = ch + 1)
                if ((side == 0 && (ch == 0 || ch == 3)) || (side == 1 && (ch == 1 || ch == 2))) begin
                    exp_dma(ch, EW[ch*16], 8);
                    feed(ch, 4);
                    fill_vol(ch, NT);
                end
            ch = (side == 0) ? 0 : 1;
            mk_exp(EB[ch]);
            run_sched(EB[ch] + 4);
            flag("T4 extremes reach -32768 and +32512 exactly",
                 (side == 0) ? (find_val(1, -32768) && find_val(1, 32512)) : (find_val(0, -32768) && find_val(0, 32512)));
            cmp((side == 0) ? "T4 left: ch0 + ch3 at -128/+127 x 64: -32768, +32512 (no clipping)"
                            : "T4 right: ch1 + ch2 at -128/+127 x 64: -32768, +32512 (no clipping)", 0, EB[ch]);
        end

        // =================================================================
        // T5  DMA off / on (R5).  DMA is switched off during the high byte of
        //     word 1: the word finishes (high and low byte), the output then
        //     holds the last sample; DMA on again restarts with a new first word.
        // =================================================================
        for (mode = 0; mode < 5; mode = mode + 1) begin
            clr; words_a(0); P = 6;
            dma_start(0, P, 64, 2);                 // E0 = 7, words 0.. fed below
            exp_dma(0, E0, 6);                      // (word start edges for the feeder)
            exp_dma(0, E0, 4);                      // expectation: w0, w1
            feed(0, 3);                             // w2 is fetched ahead of time, but never played
            case (mode)
                0: Wb(EW[1] + 3, A_DMACON, 16'h0001);          // AUD0EN cleared
                1: Wb(EW[1] + 3, A_DMACON, 16'h0200);          // DMAEN cleared
                2: Wb(EW[1] + 3, A_DMACON, 16'h000E);          // AUD1-3EN cleared: ch0 unaffected
                3: Wb(EW[1] + 3, A_DMACON, 16'h8002);          // a SET with other bits: ch0 unaffected
                default: begin
                    Wb(EW[1] + 3, A_DMACON, 16'h0001);         // DMA off ...
                    Wb(EW[1] + 4, A_INTREQ, 16'h0080);         // ... and the audio interrupt cleared
                end
            endcase
            if (mode == 2 || mode == 3) begin
                // channel keeps running: 4 words then it replays the last one; compare w0..w3
                exp_dma(0, E0, 8);
                feed(0, 4);
                Eend = EB[0];
            end else if (mode == 4) begin
                // DMA off but the interrupt serviced: the channel continues like an
                // interrupt-driven channel, taking the pending word w2 (documented assumption)
                exp_dma(0, E0, 6);
                exp_put(0, EB[0], NT, sbyte(WC[0*16+2][7:0]));
                Eend = EB[0] + 30;
            end else begin
                exp_put(0, EB[0], NT, sbyte(WC[0*16+1][7:0]));    // hold lo(w1)
                Eend = EB[0] + 30;
            end
            // second start (modes 0, 1, 4): new words, new first byte
            if (mode == 0 || mode == 1 || mode == 4) begin
                Eend = EB[0] + 30;
                WC[0*16+0] = 16'h66CC; WC[0*16+1] = 16'h99AA; WC[0*16+2] = 16'h4B2D;
                Wb(EB[0] + 10, A_DMACON, (mode == 1) ? 16'h8200 : 16'h8001);
                Wb(EB[0] + 11, A_DAT(0), DUMMY);         // two writes again after DMA on
                Wb(EB[0] + 12, A_DAT(0), WC[0*16+0]);
                k = Wt + 1;                              // first byte of the second run
                exp_dma(0, k, 6);                        // (word start edges)
                exp_dma(0, k, 4);                        // 66,CC then 99,AA
                Wb(EW[0] + 1, A_DAT(0), WC[0*16+1]);
                Eend = EB[0];
            end
            fill_vol(0, NT);
            mk_exp(Eend);
            run_sched(Eend + 4);
            case (mode)
                0: nm = "T5 DMA off (AUD0EN) in word 1: word finishes, output holds; DMA on restarts";
                1: nm = "T5 DMA off (DMAEN) in word 1: word finishes, output holds; DMA on restarts";
                2: nm = "T5 DMACON clear of AUD1-3EN leaves ch0 playing";
                3: nm = "T5 DMACON SET with other bits leaves ch0 playing";
                default: nm = "T5 DMA off + INTREQ cleared: pending word played, then stop (assumption)";
            endcase
            cmp(nm, 0, Eend);
        end

        // =================================================================
        // T6  A channel is in DMA mode only if DMAEN and its own AUDxEN are
        //     both set.  Otherwise AUDxDAT writes are interrupt-driven: one word
        //     plays, then the channel stops because the interrupt is not serviced.
        // =================================================================
        for (mode = 0; mode < 4; mode = mode + 1) begin
            clr; words_a(0); words_a(1); P = 5;
            ch = (mode == 3) ? 1 : 0;
            case (mode)
                0: W(2, A_DMACON, 16'h8001);       // AUD0EN, no DMAEN
                1: W(2, A_DMACON, 16'h8200);       // DMAEN, no AUDxEN
                2: W(2, A_DMACON, 16'h8202);       // DMAEN + AUD1EN, test ch0
                default: W(2, A_DMACON, 16'h8201); // DMAEN + AUD0EN, test ch1
            endcase
            W(3, A_PER(ch), P); W(4, A_VOL(ch), 64);
            W(5, A_DAT(ch), WC[ch*16+0]);
            E0 = 6;                                // non-DMA: the single write starts the word
            W(6, A_DAT(ch), WC[ch*16+1]);          // second word right behind it
            exp_dma(ch, E0, 2);
            exp_put(ch, EB[ch], NT, sbyte(WC[ch*16+0][7:0]));
            fill_vol(ch, NT);
            mk_exp(E0 + 40);
            run_sched(E0 + 44);
            case (mode)
                0: nm = "T6 AUD0EN without DMAEN: no DMA, one word then stop";
                1: nm = "T6 DMAEN without AUD0EN: no DMA, one word then stop";
                2: nm = "T6 DMAEN + AUD1EN does not put ch0 in DMA mode";
                default: nm = "T6 DMAEN + AUD0EN does not put ch1 in DMA mode";
            endcase
            cmp(nm, 0, E0 + 40);
        end

        // =================================================================
        // T7  Interrupt-driven playback (non-DMA), INTREQ handshake: the channel
        //     sets its audio INTREQ bit when it takes a word; software clears the
        //     bit and writes the next AUDxDAT; if the bit is still set when the
        //     low byte ends, the channel stops.
        // =================================================================
        for (ch = 0; ch < 4; ch = ch + 1) begin
            for (mode = 0; mode < 8; mode = mode + 1) begin
                clr; words_a(ch); P = 5;
                if (mode == 6) begin
                    // start is blocked while the interrupt bit is pending, released by clearing it
                    W(1, A_INTREQ, 16'h8000 | (16'h0080 << ch));
                    W(2, A_PER(ch), P); W(3, A_VOL(ch), 64); W(4, A_DAT(ch), WC[ch*16+0]);
                    W(20, A_INTREQ, 16'h0080 << ch);
                    E0 = 21;
                end else begin
                    W(1, A_INTREQ, 16'h0780);
                    W(2, A_PER(ch), P); W(3, A_VOL(ch), 64); W(4, A_DAT(ch), WC[ch*16+0]);
                    E0 = 5;
                end
                case (mode)
                    0: begin   // serviced: clear own bit, write next word
                        W(E0 + 1, A_INTREQ, 16'h0080 << ch); W(E0 + 2, A_DAT(ch), WC[ch*16+1]);
                        exp_dma(ch, E0, 4);
                        exp_put(ch, EB[ch], NT, sbyte(WC[ch*16+1][7:0]));
                    end
                    1: begin   // not serviced
                        exp_dma(ch, E0, 2);
                        exp_put(ch, EB[ch], NT, sbyte(WC[ch*16+0][7:0]));
                    end
                    2: begin   // new word written but interrupt not cleared
                        W(E0 + 2, A_DAT(ch), WC[ch*16+1]);
                        exp_dma(ch, E0, 2);
                        exp_put(ch, EB[ch], NT, sbyte(WC[ch*16+0][7:0]));
                    end
                    3: begin   // other channels' bits cleared, own bit left set
                        W(E0 + 1, A_INTREQ, 16'h0780 & ~(16'h0080 << ch)); W(E0 + 2, A_DAT(ch), WC[ch*16+1]);
                        exp_dma(ch, E0, 2);
                        exp_put(ch, EB[ch], NT, sbyte(WC[ch*16+0][7:0]));
                    end
                    4: begin   // interrupt cleared but no new word: AUDxDAT still holds w0, played again
                        W(E0 + 1, A_INTREQ, 16'h0080 << ch);
                        WC[ch*16+1] = WC[ch*16+0];
                        exp_dma(ch, E0, 4);
                        exp_put(ch, EB[ch], NT, sbyte(WC[ch*16+0][7:0]));
                    end
                    5: begin   // a SET write to INTREQ cannot clear the request
                        W(E0 + 1, A_INTREQ, 16'h8000 | (16'h0080 << ch)); W(E0 + 2, A_DAT(ch), WC[ch*16+1]);
                        exp_dma(ch, E0, 2);
                        exp_put(ch, EB[ch], NT, sbyte(WC[ch*16+0][7:0]));
                    end
                    6: begin   // blocked start
                        exp_dma(ch, E0, 2);
                        exp_put(ch, EB[ch], NT, sbyte(WC[ch*16+0][7:0]));
                    end
                    default: begin   // fully serviced stream of 4 words
                        for (k = 0; k < 3; k = k + 1) begin
                            W(E0 + 2*P*k + 1, A_INTREQ, 16'h0080 << ch);
                            W(E0 + 2*P*k + 2, A_DAT(ch), WC[ch*16+k+1]);
                        end
                        exp_dma(ch, E0, 8);
                        exp_put(ch, EB[ch], NT, sbyte(WC[ch*16+3][7:0]));
                    end
                endcase
                fill_vol(ch, NT);
                mk_exp(EB[ch] + 25);
                run_sched(EB[ch] + 28);
                case (mode)
                    0: $sformat(nm, "T7 ch%0d interrupt-driven: INTREQ cleared + next word written -> continues, then stops", ch);
                    1: $sformat(nm, "T7 ch%0d interrupt-driven: INTREQ left set -> stops after one word", ch);
                    2: $sformat(nm, "T7 ch%0d interrupt-driven: word written but INTREQ left set -> stops", ch);
                    3: $sformat(nm, "T7 ch%0d interrupt-driven: clearing the other three bits does not help", ch);
                    4: $sformat(nm, "T7 ch%0d interrupt-driven: INTREQ cleared, no new word -> same word again (assumption)", ch);
                    5: $sformat(nm, "T7 ch%0d interrupt-driven: INTREQ write with SET=1 does not clear", ch);
                    6: $sformat(nm, "T7 ch%0d interrupt-driven: start waits while INTREQ bit pending (assumption)", ch);
                    default: $sformat(nm, "T7 ch%0d interrupt-driven: serviced every word, 4 words then stop", ch);
                endcase
                cmp(nm, 0, EB[ch] + 25);
            end
        end

        // =================================================================
        // T8  ADKCON attach (modulation).  Channel x modulates channel x+1.
        //     Volume: the words the modulator plays become the target's AUDxVOL;
        //     period: they become AUDxPER; both: alternating, volume first
        //     (assumption).  The modulator itself is silent.
        // =================================================================
        for (link = 0; link < 3; link = link + 1) begin
            for (mode = 0; mode < 3; mode = mode + 1) begin
                clr;
                ch = link; // modulator; target = link + 1
                words_a(ch + 1);
                case (mode)
                    0: begin wmod[0]=16'h0014; wmod[1]=16'h0040; wmod[2]=16'h0000; wmod[3]=16'h002D; wmod[4]=16'h007F; wmod[5]=16'h0003; end
                    1: begin wmod[0]=16'h0004; wmod[1]=16'h0007; wmod[2]=16'h0003; wmod[3]=16'h0009; wmod[4]=16'h0005; wmod[5]=16'h0006; end
                    default: begin wmod[0]=16'h0020; wmod[1]=16'h0004; wmod[2]=16'h0010; wmod[3]=16'h0006; wmod[4]=16'h0040; wmod[5]=16'h0003; end
                endcase
                for (k = 0; k < 6; k = k + 1) WC[ch*16+k] = wmod[k];
                W(2, A_DMACON, 16'h8200 | (16'h0001 << ch) | (16'h0001 << (ch + 1)));
                W(3, A_ADKCON, 16'h8000 | ((mode == 0 || mode == 2) ? (16'h0001 << ch) : 16'h0000)
                                        | ((mode == 1 || mode == 2) ? (16'h0010 << ch) : 16'h0000));
                W(4, A_PER(ch), 6);
                W(5, A_PER(ch + 1), 7);
                W(6, A_VOL(ch + 1), 50);
                W(7, A_VOL(ch), 64);
                W(8, A_DAT(ch), DUMMY);         // throw-away words (never forwarded as modulation)
                W(9, A_DAT(ch), WC[ch*16+0]);   k = Wt + 1;      // modulator first word starts at edge 10
                W(TY, A_DAT(ch + 1), DUMMY);
                W(TY + 1, A_DAT(ch + 1), WC[(ch+1)*16+0]); E0 = Wt + 1;  // target first byte
                // modulator timeline (silent) and the modulation words it hands over
                exp_dma(ch, k, 12);
                exp_mute(ch, 3, NT);
                for (i = 0; i < 6; i = i + 1) begin
                    if (mode == 0)      mod_add(ch + 1, 0, EW[ch*16 + i], wmod[i]);
                    else if (mode == 1) mod_add(ch + 1, 1, EW[ch*16 + i], wmod[i]);
                    else                mod_add(ch + 1, (i % 2), EW[ch*16 + i], wmod[i]);   // volume first
                end
                feed(ch, 6);
                exp_dma(ch + 1, E0, 24);
                feed(ch + 1, 12);
                fill_vol(ch + 1, NT);
                Eend = EW[ch*16 + 5] + 11;            // end of the modulator's 6th word
                if (Eend > EB[ch + 1]) Eend = EB[ch + 1];
                // the target must not start a byte on the very tick a modulation word starts
                // (that would test an implementation detail, not the manual)
                for (i = 0; i < 6; i = i + 1) begin : coincide
                    integer bb, Ee;
                    Ee = E0;
                    if (mode == 1 || (mode == 2 && (i % 2) == 1))
                        for (bb = 0; bb < 24; bb = bb + 1) begin
                            if (Ee == EW[ch*16 + i]) $display("TB NOTE: byte start coincides with period modulation word start at %0d", Ee);
                            Ee = Ee + per_at(ch + 1, Ee);
                        end
                end
                mk_exp(Eend);
                run_sched(Eend + 4);
                case (mode)
                    0: $sformat(nm, "T8 USE%0dV%0d: ch%0d words become ch%0d volume, ch%0d silent", link, link+1, link, link+1, link);
                    1: $sformat(nm, "T8 USE%0dP%0d: ch%0d words become ch%0d period, ch%0d silent", link, link+1, link, link+1, link);
                    default: $sformat(nm, "T8 USE%0dV%0d + USE%0dP%0d: words alternate volume, period (volume first, assumption)", link, link+1, link, link+1);
                endcase
                cmp(nm, 0, Eend);
            end
        end

        // channel 3 "modulates nothing" (USE3VN / USE3PN): silent; clearing the bits restores it
        clr; words_a(3); P = 6;
        dma_start(3, P, 64, 2);
        exp_dma(3, E0, 16);
        feed(3, 8);
        W(12, A_ADKCON, 16'h8008);     // USE3VN
        W(40, A_ADKCON, 16'h0008);     // cleared again
        W(50, A_ADKCON, 16'h8080);     // USE3PN
        W(70, A_ADKCON, 16'h0080);
        exp_mute(3, 12, 40);
        exp_mute(3, 50, 70);
        fill_vol(3, NT);
        mk_exp(90);
        run_sched(94);
        cmp("T8 ch3 USE3VN / USE3PN silence channel 3; ADKCON CLR brings it back", 0, 90);

        // ADKCON SET/CLR: a CLR of other bits must not remove an attach, a SET with zero data changes nothing
        clr; words_a(1); words_a(2);
        WC[0*16+0] = 16'h0030; WC[0*16+1] = 16'h0010;
        W(2, A_DMACON, 16'h8207);
        W(3, A_ADKCON, 16'h8001);     // USE0V1
        W(4, A_ADKCON, 16'h00FE);     // CLR of everything except bit 0: attach stays
        W(5, A_ADKCON, 16'h8000);     // SET with no bits: no change
        W(6, A_PER(0), 5); W(7, A_PER(1), 5); W(8, A_VOL(1), 64);
        W(9, A_DAT(0), DUMMY); W(10, A_DAT(1), DUMMY);
        W(11, A_DAT(0), WC[0*16+0]); k = Wt + 1;
        W(12, A_DAT(1), WC[1*16+0]); E0 = Wt + 1;
        exp_dma(0, k, 4);
        exp_mute(0, 3, NT);
        mod_add(1, 0, EW[0*16+0], WC[0*16+0]);
        mod_add(1, 0, EW[0*16+1], WC[0*16+1]);
        feed(0, 2);
        exp_dma(1, E0, 8);
        feed(1, 4);
        fill_vol(1, NT);
        Eend = EB[0];
        mk_exp(Eend);
        run_sched(Eend + 4);
        cmp("T8 ADKCON SET/CLR semantics: CLR of other bits keeps USE0V1", 0, Eend);

        // =================================================================
        // T9  Only the real registers matter.  Writes to AUDxLCH/LCL/LEN, colour
        //     registers, other registers and addresses that share low address bits
        //     with the audio registers (disk DAT $026, bitplane pointers $0E6, colour
        //     $1A6 ...) arrive in every free slot with random data.
        // =================================================================
        for (mode = 0; mode < 2; mode = mode + 1) begin
            clr; words_a(mode); P = 6;
            ch = mode;
            dma_start(ch, P, 64, 2);
            exp_dma(ch, E0, 8);
            feed(ch, 4);
            fill_vol(ch, NT);
            Eend = E0 + 8*P;
            // fill free slots with noise
            begin : noise
                integer t, r;
                reg [8:0] na;
                for (t = 1; t <= Eend + 2; t = t + 1)
                    if (!wv[t]) begin
                        r = $random & 32'h7fffffff;
                        case (r % 40)
                            0: na = 9'h026;  1: na = 9'h028;  2: na = 9'h02A;  3: na = 9'h086;  4: na = 9'h088;
                            5: na = 9'h08A;  6: na = 9'h0E6;  7: na = 9'h0E8;  8: na = 9'h0EA;  9: na = 9'h1A6;
                            10: na = 9'h1A8; 11: na = 9'h1AA; 12: na = 9'h0A0; 13: na = 9'h0A2; 14: na = 9'h0A4;
                            15: na = 9'h0AC; 16: na = 9'h0AE; 17: na = 9'h0B0; 18: na = 9'h0B2; 19: na = 9'h0B4;
                            20: na = 9'h0BC; 21: na = 9'h0BE; 22: na = 9'h0D0; 23: na = 9'h0D2; 24: na = 9'h0D4;
                            25: na = 9'h0DC; 26: na = 9'h0DE; 27: na = 9'h016; 28: na = 9'h196; 29: na = 9'h01C;
                            30: na = 9'h19C; 31: na = 9'h01E; 32: na = 9'h19E; 33: na = 9'h09A; 34: na = 9'h1FE;
                            35: na = 9'h180; 36: na = 9'h038; 37: na = 9'h0C0; 38: na = 9'h0C4; default: na = 9'h0CC;
                        endcase
                        W(t, na, $random);
                    end
            end
            mk_exp(Eend);
            run_sched(Eend + 4);
            if (mode == 0) cmp("T9 ch0 DMA playback unaffected by 40 kinds of non-audio register writes", 0, Eend);
            else           cmp("T9 ch1 DMA playback unaffected by 40 kinds of non-audio register writes", 0, Eend);
        end

        // nothing at all happens from noise alone
        clr;
        begin : noise2
            integer t, r;
            reg [8:0] na;
            for (t = 1; t <= 100; t = t + 1) begin
                r = $random & 32'h7fffffff;
                case (r % 12)
                    0: na = 9'h026; 1: na = 9'h0E6; 2: na = 9'h1A6; 3: na = 9'h0A4; 4: na = 9'h0B4; 5: na = 9'h0C4;
                    6: na = 9'h0D4; 7: na = 9'h09A; 8: na = 9'h19E; 9: na = 9'h1FE; 10: na = 9'h0AC; default: na = 9'h0DE;
                endcase
                W(t, na, $random | 16'h8000);
            end
        end
        mk_exp(100);
        run_sched(104);
        cmp("T9 random non-audio writes alone leave both outputs at zero", 0, 100);

        // =================================================================
        // T10  DMA start sequence (HRM state diagram 000 -> 001 -> 101 -> 010).
        //      Two AUDxDAT writes after DMA on: the first only moves 001 -> 101
        //      (own INTREQ bit set, nothing played), the second one starts the
        //      high byte of ITS word one tick later.  DMA off in 001 or 101 goes
        //      back to idle.  The non-DMA start (000 -> 010) plays its one word.
        // =================================================================
        // one write only, however long we wait: silence
        clr; words_a(0); P = 6;
        W(2, A_DMACON, 16'h8201); W(3, A_PER(0), P); W(4, A_VOL(0), 64);
        W(5, A_DAT(0), DUMMY);
        fill_vol(0, NT);
        mk_exp(500);
        run_sched(500);
        cmp("T10 one AUDxDAT after DMA on: stays silent for 500 ticks", 0, 500);

        // the second write may come any time later: silent until it, then its word plays
        for (mode = 0; mode < 2; mode = mode + 1) begin
            clr; words_a(0); P = 6;
            W(2, A_DMACON, 16'h8201); W(3, A_PER(0), P); W(4, A_VOL(0), 64);
            if (mode == 0) begin
                W(5, A_DAT(0), DUMMY);                 // 001 -> 101 early, 101 waits
                W(300, A_DAT(0), WC[0*16+0]);
            end else begin
                W(200, A_DAT(0), DUMMY);               // 001 waits, then 101 waits
                W(260, A_DAT(0), WC[0*16+0]);
            end
            E0 = Wt + 1;
            exp_dma(0, E0, 4);
            feed(0, 2);
            fill_vol(0, NT);
            mk_exp(E0 + 4*P);
            run_sched(E0 + 4*P + 4);
            if (mode == 0) cmp("T10 first word at 5, second at 300: silence until the second, it plays 1 tick after its write", 0, E0 + 4*P);
            else           cmp("T10 DMA on at 2, words at 200 and 260: silence until the second, it plays 1 tick after its write", 0, E0 + 4*P);
        end

        // DMA switched off in 101: back to idle, a later DMA on needs two writes again
        clr; words_a(0); P = 6;
        W(2, A_DMACON, 16'h8201); W(3, A_PER(0), P); W(4, A_VOL(0), 64);
        W(5, A_DAT(0), DUMMY);                         // 001 -> 101
        W(8, A_DMACON, 16'h0001);                      // DMA off in 101 -> 000
        W(12, A_DMACON, 16'h8001);                     // DMA on again -> 001
        W(15, A_DAT(0), 16'h4C4C);                     // first write of the new start: 001 -> 101, silent
        W(30, A_DAT(0), WC[0*16+0]);                   // second write: plays
        E0 = 31;
        exp_dma(0, E0, 4);
        feed(0, 2);
        fill_vol(0, NT);
        mk_exp(E0 + 4*P);
        run_sched(E0 + 4*P + 4);
        cmp("T10 DMA off in 101: back to idle; DMA on again needs two writes (silent after the first)", 0, E0 + 4*P);

        // DMA switched off in 001: idle again, so a write plays as a non-DMA start; a
        // later DMA on then needs two writes again
        clr; words_a(0); P = 6;
        W(2, A_DMACON, 16'h8201); W(3, A_PER(0), P); W(4, A_VOL(0), 64);
        W(6, A_DMACON, 16'h0001);                      // DMA off while in 001 -> 000
        W(9, A_DAT(0), WC[0*16+0]);                    // idle, DMA off, INTREQ bit clear: plays this word
        E0 = 10;
        exp_dma(0, E0, 2);
        exp_put(0, EB[0], NT, sbyte(WC[0*16+0][7:0])); // then the own INTREQ bit stops it, output holds
        Eend = EB[0];
        Wb(Eend + 6, A_DMACON, 16'h8001);              // DMA on again -> 001
        Wb(Eend + 10, A_DAT(0), 16'h4C4C);             // 001 -> 101: silent, output keeps holding
        WC[0*16+0] = 16'h3C5A;
        Wb(Eend + 30, A_DAT(0), WC[0*16+0]);           // second write: plays
        E0 = Wt + 1;
        exp_dma(0, E0, 2);
        fill_vol(0, NT);
        mk_exp(EB[0]);
        run_sched(EB[0] + 4);
        cmp("T10 DMA off in 001: idle (a write is a non-DMA start); DMA on again needs two writes", 0, EB[0]);

        // the own INTREQ bit is set on 001 -> 101: DMA off right after the start and the
        // bit left set: the word in progress finishes and the channel stops; with the bit
        // cleared by software it takes the next word (as an interrupt-driven channel)
        for (mode = 0; mode < 3; mode = mode + 1) begin
            clr; words_a(0); P = 6;
            if (mode < 2) begin
                dma_start(0, P, 64, 2);
            end else begin
                // the bit is cleared while the channel waits in 101; the second write must
                // not set it again (it is set on 001 -> 101, not on 101 -> 010)
                W(2, A_DMACON, 16'h8201); W(3, A_PER(0), P); W(4, A_VOL(0), 64);
                W(5, A_DAT(0), DUMMY);
                W(8, A_INTREQ, 16'h0080);
                W(10, A_DAT(0), WC[0*16+0]);
                E0 = Wt + 1;
            end
            exp_dma(0, E0, 4);
            feed(0, 2);
            Wb(E0 + 2, A_DMACON, 16'h0001);
            if (mode == 1) Wb(E0 + 3, A_INTREQ, 16'h0080);
            if (mode == 0) exp_dma(0, E0, 2);
            exp_put(0, EB[0], NT, sbyte(WC[0*16+((mode == 0) ? 0 : 1)][7:0]));
            fill_vol(0, NT);
            mk_exp(EB[0] + 30);
            run_sched(EB[0] + 34);
            if (mode == 0)      cmp("T10 INTREQ set at 001 -> 101, not cleared: after DMA off the word finishes and stops", 0, EB[0] + 30);
            else if (mode == 1) cmp("T10 INTREQ cleared after the start: after DMA off the next word plays too, then stops", 0, EB[0] + 30);
            else                cmp("T10 INTREQ cleared in 101 (assumption: 101 -> 010 does not set it): next word plays too", 0, EB[0] + 30);
        end

        // an AUDxDAT write made before DMA was switched on (pending because the INTREQ
        // bit blocked a non-DMA start) is not a DMA word: two writes are still needed
        clr; words_a(0); P = 6;
        W(1, A_INTREQ, 16'h8080);                      // own INTREQ bit set: blocks the non-DMA start
        W(3, A_PER(0), P); W(4, A_VOL(0), 64);
        W(5, A_DAT(0), 16'h1111);                      // pending, nothing plays
        W(8, A_DMACON, 16'h8201);                      // DMA on
        W(12, A_DAT(0), DUMMY);                        // first DMA word
        W(20, A_DAT(0), WC[0*16+0]);                   // second: plays
        E0 = 21;
        exp_dma(0, E0, 4);
        feed(0, 2);
        fill_vol(0, NT);
        mk_exp(E0 + 4*P);
        run_sched(E0 + 4*P + 4);
        cmp("T10 an AUDxDAT write made before DMA on does not count as a DMA word", 0, E0 + 4*P);

        // non-DMA start: DMA off, one AUDxDAT write, its word plays from one tick later
        clr; words_a(2); P = 5; ch = 2;
        W(2, A_PER(ch), P); W(3, A_VOL(ch), 64);
        W(7, A_DAT(ch), WC[ch*16+0]);
        E0 = 8;
        exp_dma(ch, E0, 2);
        exp_put(ch, EB[ch], NT, sbyte(WC[ch*16+0][7:0]));
        fill_vol(ch, NT);
        mk_exp(EB[ch] + 10);
        run_sched(EB[ch] + 14);
        cmp("T10 non-DMA start: the single AUDxDAT write plays that word, first byte 1 tick after the write", 0, EB[ch] + 10);

        $display("tb_paula_audio: %0d checks passed, %0d failed", n_pass, n_fail);
        if (n_fail == 0) $display("PASS tb_paula_audio all");
        else             $display("FAIL tb_paula_audio");
        $finish;
    end

    // true if the trace (left=1 / right=0 selector `isleft`) contains the value
    function find_val;
        input integer isleft;
        input integer val;
        integer n;
        begin
            find_val = 1'b0;
            for (n = 0; n < NT; n = n + 1)
                if ((isleft ? TL[n] : TR[n]) === val) find_val = 1'b1;
        end
    endfunction
endmodule
