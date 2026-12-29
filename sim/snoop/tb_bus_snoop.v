// Self-checking testbench for bus_snoop.
//
// Method: every scenario drives a pre-computed pin waveform (CCK, RGA, DRD) and
// records the DUT outputs cycle by cycle.  An offline reference model, written
// from the contract in docs/GATEWARE.md and the timing definition in the header
// of bus_snoop.v, then derives from the *pin history alone* the cycle in which
// each tick / phase / strobe must appear and which pin values must be paired.
// The expected values are therefore exact for any tap setting, any bus content
// (random garbage on every cycle) and any CCK waveform.
//
// Timing definition under test (cycle n = interval after clock edge n):
//   CCK pin first low in cycle f  ->  cck_tick = 1 and cck_ph = 0 in cycle f+3
//   cck_ph = k in cycle f+3+k (saturating at 15 if no new fall)
//   tap T samples the pin value of cycle f+3+T; reg_stb is high in cycle f+4+T_dat
//   the address paired is the latest one sampled strictly before the data sample
//   each tap fires at most once per fall; it fires only if cck_ph reaches T
//   before the next fall is detected

module tb_bus_snoop;
    localparam NMAX = 2048;

    reg clk = 1'b0;
    always #5 clk = ~clk;

    reg         rst;
    reg         cck_i;
    reg  [8:1]  rga_i;
    reg  [15:0] drd_i;
    reg  [3:0]  rtap, dtap;
    wire        cck_tick;
    wire [3:0]  cck_ph;
    wire        reg_stb;
    wire [8:0]  reg_addr;
    wire [15:0] reg_data;

    bus_snoop dut (
        .clk28(clk), .rst(rst), .cck_i(cck_i), .rga_i(rga_i), .drd_i(drd_i),
        .cfg_rga_tap(rtap), .cfg_dat_tap(dtap),
        .cck_tick(cck_tick), .cck_ph(cck_ph), .reg_stb(reg_stb),
        .reg_addr(reg_addr), .reg_data(reg_data));

    // pin waveforms by cycle
    reg         p_rst  [0:NMAX-1];
    reg         p_cck  [0:NMAX-1];
    reg  [8:1]  p_rga  [0:NMAX-1];
    reg  [15:0] p_drd  [0:NMAX-1];
    // observed DUT outputs by cycle
    reg         o_tick [0:NMAX-1];
    reg  [3:0]  o_ph   [0:NMAX-1];
    reg         o_stb  [0:NMAX-1];
    reg  [8:0]  o_addr [0:NMAX-1];
    reg  [15:0] o_data [0:NMAX-1];
    // expected
    reg         e_tick [0:NMAX-1];
    reg  [3:0]  e_ph   [0:NMAX-1];
    reg         e_stb  [0:NMAX-1];
    reg  [8:0]  e_addr [0:NMAX-1];
    reg  [15:0] e_data [0:NMAX-1];
    integer     fall_c [0:NMAX-1];

    integer seed;
    reg verbose;
    integer fail_before;
    integer n_pass, n_fail;
    integer ncyc;

    // ---- waveform builders -------------------------------------------
    // kind 0 regular, 1 regular with idle slots, 2 CCK stops high, 3 CCK stops
    // low, 4 irregular slot lengths, 5 CCK never runs, 6 CCK stops high for
    // good after 12 slots (tap-15 / saturation case)
    task build;
        input integer kind;
        integer c, k, len, lowlen, state_, j;
        begin
            ncyc = 8*60 + 80;
            for (c = 0; c < NMAX; c = c + 1) begin
                p_rst[c] = (c < 6);
                p_cck[c] = 1'b1;
                p_rga[c] = $random(seed);
                p_drd[c] = $random(seed);
            end
            if (kind != 5) begin
                // first fall at cycle 10
                c = 10;
                k = 0;
                while (c < ncyc - 1) begin
                    len = 8;
                    if (kind == 4) len = 5 + (($random(seed) & 32'h7fffffff) % 7);
                    lowlen = len / 2;
                    if (kind == 2 && k == 20) begin
                        // CCK stuck high for 60 cycles: this slot is long, high
                        len = 8 + 60;
                        lowlen = 4;
                    end
                    if (kind == 3 && k == 20) begin
                        // CCK stuck low for 60 cycles
                        len = 8 + 60;
                        lowlen = 4 + 60;
                    end
                    if (kind == 6 && k == 12) begin
                        len = 1000;
                        lowlen = 4;
                    end
                    for (j = 0; j < len; j = j + 1)
                        if (c + j < NMAX) p_cck[c + j] = (j < lowlen) ? 1'b0 : 1'b1;
                    c = c + len;
                    k = k + 1;
                end
            end
            if (kind == 1) begin
                // every 4th slot an idle address, plus extremes
                for (c = 10; c < ncyc; c = c + 32) begin
                    for (j = 0; j < 8; j = j + 1) p_rga[c + j] = 8'hFF;
                end
            end
            if (kind == 7) begin
                // dense: all cycles carry an address that changes every cycle
                for (c = 0; c < NMAX; c = c + 1) begin
                    p_rga[c] = c[7:0];
                    p_drd[c] = {c[7:0], ~c[7:0]};
                end
            end
        end
    endtask

    // ---- reference model ---------------------------------------------
    task model;
        integer c, i, nf, f, endc, L, cR, cD;
        reg     fireR, fireD;
        reg [8:1] lat;
        integer rt, dt;
        begin
            rt = rtap; dt = dtap;
            for (c = 0; c < NMAX; c = c + 1) begin
                e_tick[c] = 1'b0; e_ph[c] = 4'd15; e_stb[c] = 1'b0;
                e_addr[c] = 9'd0; e_data[c] = 16'd0;
            end
            nf = 0;
            for (c = 1; c < ncyc; c = c + 1)
                if (p_cck[c-1] === 1'b1 && p_cck[c] === 1'b0) begin
                    fall_c[nf] = c; nf = nf + 1;
                end
            lat = 8'hFF;
            for (i = 0; i < nf; i = i + 1) begin
                f = fall_c[i];
                if (i + 1 < nf) begin
                    endc = fall_c[i+1] + 3;
                    L = fall_c[i+1] - f;
                end else begin
                    endc = ncyc;
                    L = 100000;
                end
                if (f + 3 < ncyc) e_tick[f+3] = 1'b1;
                for (c = f + 3; c < endc && c < ncyc; c = c + 1)
                    e_ph[c] = ((c - (f + 3)) > 15) ? 4'd15 : (c - (f + 3));
                cR = f + 3 + rt;
                cD = f + 3 + dt;
                // taps beyond 7 are reached only if the slot is long enough;
                // a tap value T fires iff cck_ph reaches T before the next fall
                fireR = (rt <= L - 1);
                fireD = (dt <= L - 1);
                if (fireD && cD + 1 < ncyc) begin
                    if (fireR && cR < cD) lat = p_rga[cR];
                    e_stb[cD+1]  = 1'b1;
                    e_addr[cD+1] = {lat, 1'b0};
                    e_data[cD+1] = p_drd[cD];
                    if (fireR && cR >= cD) lat = p_rga[cR];
                end else if (fireR && cR < ncyc) begin
                    lat = p_rga[cR];
                end
            end
        end
    endtask

    // ---- playback + compare -------------------------------------------
    integer mism;
    reg [8*48-1:0] why;

    task play_and_check;
        input [8*40-1:0] name;
        integer e, c;
        reg [8:0] ha; reg [15:0] hd; reg have_stb;
        reg bad;
        begin
            model;
            // initial pin state for cycle 0
            rst   = p_rst[0]; cck_i = p_cck[0]; rga_i = p_rga[0]; drd_i = p_drd[0];
            for (e = 0; e < ncyc; e = e + 1) begin
                @(posedge clk);
                o_tick[e] = cck_tick; o_ph[e] = cck_ph; o_stb[e] = reg_stb;
                o_addr[e] = reg_addr; o_data[e] = reg_data;
                rst <= p_rst[e+1]; cck_i <= p_cck[e+1];
                rga_i <= p_rga[e+1]; drd_i <= p_drd[e+1];
            end
            mism = 0; have_stb = 1'b0; ha = 9'd0; hd = 16'd0;
            for (c = 9; c < ncyc - 1; c = c + 1) begin
                bad = 1'b0;
                if (o_tick[c] !== e_tick[c]) begin bad = 1'b1; why = "cck_tick"; end
                if (o_ph[c]   !== e_ph[c])   begin bad = 1'b1; why = "cck_ph"; end
                if (o_stb[c]  !== e_stb[c])  begin bad = 1'b1; why = "reg_stb"; end
                if (e_stb[c]) begin
                    have_stb = 1'b1; ha = e_addr[c]; hd = e_data[c];
                end
                if (have_stb && (o_addr[c] !== ha || o_data[c] !== hd)) begin
                    bad = 1'b1; why = "addr/data";
                end
                if (bad) begin
                    if (mism == 0)
                        $display("  first mismatch (%0s) at cycle %0d: tick %b/%b ph %0d/%0d stb %b/%b addr %h/%h data %h/%h",
                                 why, c, o_tick[c], e_tick[c], o_ph[c], e_ph[c], o_stb[c], e_stb[c],
                                 o_addr[c], e_addr[c], o_data[c], e_data[c]);
                    mism = mism + 1;
                end
            end
            if (mism == 0) begin
                n_pass = n_pass + 1;
                if (verbose) $display("PASS %0s rga_tap=%0d dat_tap=%0d", name, rtap, dtap);
            end else begin
                $display("FAIL %0s rga_tap=%0d dat_tap=%0d (%0d mismatching cycles)", name, rtap, dtap, mism);
                n_fail = n_fail + 1;
            end
        end
    endtask

    // count how many strobes the reference expects, to make sure scenarios
    // are not trivially empty
    integer n_exp_stb;
    task count_exp;
        integer c;
        begin
            n_exp_stb = 0;
            for (c = 0; c < ncyc; c = c + 1) if (e_stb[c]) n_exp_stb = n_exp_stb + 1;
        end
    endtask

    task nonempty_check;
        input [8*40-1:0] name;
        input integer min_stb;
        begin
            count_exp;
            if (n_exp_stb >= min_stb) begin
                n_pass = n_pass + 1;
            end else begin
                $display("FAIL %0s: scenario produced only %0d expected strobes", name, n_exp_stb);
                n_fail = n_fail + 1;
            end
        end
    endtask

    integer ti, ki;
    reg [3:0] tl_r [0:15];
    reg [3:0] tl_d [0:15];

    initial begin
        verbose = 1'b0; n_pass = 0; n_fail = 0; seed = 32'h1234abcd;
        tl_r[0]=0;  tl_d[0]=4;    // contract defaults
        tl_r[1]=0;  tl_d[1]=0;    // equal taps: address is from the previous slot
        tl_r[2]=1;  tl_d[2]=5;
        tl_r[3]=2;  tl_d[3]=3;
        tl_r[4]=3;  tl_d[4]=7;
        tl_r[5]=5;  tl_d[5]=2;    // reversed
        tl_r[6]=7;  tl_d[6]=7;
        tl_r[7]=4;  tl_d[7]=4;
        tl_r[8]=0;  tl_d[8]=7;
        tl_r[9]=6;  tl_d[9]=1;
        tl_r[10]=0; tl_d[10]=8;   // data tap beyond the slot: never fires
        tl_r[11]=8; tl_d[11]=3;   // rga tap beyond the slot: address stays idle
        tl_r[12]=15; tl_d[12]=15; // reached only if CCK stops
        tl_r[13]=0; tl_d[13]=1;
        tl_r[14]=2; tl_d[14]=6;
        tl_r[15]=1; tl_d[15]=0;

        rst = 1'b1; cck_i = 1'b1; rga_i = 8'hFF; drd_i = 16'h0;
        rtap = 0; dtap = 4;

        // kind 0/1/4/7 for every tap pair; the stop scenarios for each pair too
        for (ti = 0; ti < 16; ti = ti + 1) begin
            rtap = tl_r[ti]; dtap = tl_d[ti];
            fail_before = n_fail;
            build(0); play_and_check("regular CCK, random bus");
            build(1); play_and_check("regular CCK, idle slots");
            build(7); play_and_check("regular CCK, counting bus");
            build(4); play_and_check("irregular CCK slot lengths");
            build(2); play_and_check("CCK stops high 60 cycles");
            build(3); play_and_check("CCK stops low 60 cycles");
            build(6); play_and_check("CCK stops high for good");
            build(5); play_and_check("CCK never runs");
            if (n_fail == fail_before)
                $display("PASS taps rga=%0d dat=%0d: 8 CCK/bus waveforms match the reference model", rtap, dtap);
        end

        // sanity: with regular CCK and default taps the reference expects one
        // strobe per slot (guards against an empty reference model)
        rtap = 0; dtap = 4;
        build(0); model; nonempty_check("reference model produces strobes", 55);

        // default taps recover exactly the values that were on the bus in the
        // windows the contract describes: the address in the cycle 3 after
        // the CCK fall, the data 7 cycles after it
        begin : window_test
            integer c, k, okc, f;
            reg [8:1] a_k; reg [15:0] d_k;
            rtap = 0; dtap = 4;
            build(0);
            // plant known values at the contract sample cycles of every slot
            for (k = 0; k < 50; k = k + 1) begin
                f = 10 + 8*k;
                p_rga[f+3] = (k % 5 == 4) ? 8'hFF : (8'h20 + k);
                p_drd[f+7] = 16'hA000 + 16'h0111 * k;
            end
            model;
            okc = 0;
            for (k = 1; k < 49; k = k + 1) begin
                f = 10 + 8*k;
                a_k = (k % 5 == 4) ? 8'hFF : (8'h20 + k);
                d_k = 16'hA000 + 16'h0111 * k;
                if (e_stb[f+8] && e_addr[f+8] == {a_k,1'b0} && e_data[f+8] == d_k) okc = okc + 1;
            end
            if (okc == 48) begin
                $display("PASS reference pairs planted address/data in default window");
                n_pass = n_pass + 1;
            end else begin
                $display("FAIL reference pairs planted address/data in default window (%0d/48)", okc);
                n_fail = n_fail + 1;
            end
            play_and_check("planted values, default taps");
        end

        // reset in the middle of operation
        begin : rst_mid
            integer e, c, kk;
            reg bad;
            rtap = 0; dtap = 4;
            build(0);
            for (c = 200; c < 210; c = c + 1) p_rst[c] = 1'b1;
            ncyc = 400;
            rst = p_rst[0]; cck_i = p_cck[0]; rga_i = p_rga[0]; drd_i = p_drd[0];
            for (e = 0; e < ncyc; e = e + 1) begin
                @(posedge clk);
                o_tick[e] = cck_tick; o_ph[e] = cck_ph; o_stb[e] = reg_stb;
                o_addr[e] = reg_addr; o_data[e] = reg_data;
                rst <= p_rst[e+1]; cck_i <= p_cck[e+1];
                rga_i <= p_rga[e+1]; drd_i <= p_drd[e+1];
            end
            bad = 1'b0;
            // while in reset (cycles 202..210 visible state after the first reset edge)
            for (c = 202; c < 211; c = c + 1)
                if (o_tick[c] !== 1'b0 || o_stb[c] !== 1'b0 || o_ph[c] !== 4'd15) bad = 1'b1;
            // after reset: strobes resume with the next fall
            kk = 0;
            for (c = 211; c < 300; c = c + 1) if (o_stb[c]) kk = kk + 1;
            if (kk < 8) bad = 1'b1;
            if (!bad) begin
                $display("PASS reset mid-stream: outputs idle in reset, resume afterwards");
                n_pass = n_pass + 1;
            end else begin
                $display("FAIL reset mid-stream (strobes after reset: %0d)", kk);
                n_fail = n_fail + 1;
            end
        end

        $display("bus_snoop: %0d checks passed, %0d failed", n_pass, n_fail);
        if (n_fail == 0) $display("PASS tb_bus_snoop all");
        else             $display("FAIL tb_bus_snoop");
        $finish;
    end
endmodule
