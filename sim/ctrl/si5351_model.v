`timescale 1ns/1fs
// si5351_model - behavioural model of an Si5351A (10-MSOP, 25 MHz crystal):
// I2C register file (i2c_slave, address 0x60), the CLK0 output frequency
// computed from the registers as they are at every moment, and a clock
// generator that produces CLK0 with that frequency.
//
// The frequency arithmetic is written from AN619 Rev 0.8 section 3 and 4
// (Msynth: a + b/c = (P1 + 512 + P2/P3) / 128), not from the RTL.
//
// What it checks (counted in `viol`, each prints a line starting FAIL):
//   * PLL feedback or MS0 registers written while CLK0 is running, except the
//     four PLLA numerator registers 30..33 (the trim)
//   * PLL soft reset while CLK0 is running
//   * VCO outside 600..900 MHz while the output is enabled
//   * MS0 integer mode with an odd or fractional ratio, or ratio below 4
// Status register 0: SYS_INIT is set for SYSINIT_NS after power-on, LOL_A is
// set from power-on until LOCK_NS after a PLLA soft reset (and again if the VCO
// leaves 600..900 MHz), LOL_B is always set (PLLB unused), LOS_XTAL = 0.
//
// freq_hz is the present CLK0 frequency (0 when the output is off or the PLL
// is not locked).  The clock edges use absolute scheduling so that the mean
// frequency is exact to better than 1e-7.
//
// CLK1 (added for the 12.288 MHz audio clock; no behaviour of CLK0 changed):
// PLLB (registers 34..41), multisynth 1 (registers 50..57), CLK1 control
// (register 17), CLK1 enable (register 3 bit 1) and the PLLB soft reset
// (register 177 bit 7) are modelled the same way as PLLA / CLK0, again from
// AN619 and from the register values as they are written.  freq1_hz is the present
// CLK1 frequency (0 when off, not enabled or its PLL is not locked).  There is no
// CLK1 pin; the frequency value is what the testbenches look at.  LOL_B (status
// register 0 bit 6) is set from power-on until LOCKB_NS after a PLLB soft reset (it
// was constant 1 before).  PLLB takes LOCKB_NS, much longer than PLLA's LOCK_NS, so
// that a sequence that does not wait for LOL_B enables CLK1 too early and is caught.
// Extra checks, counted in `viol`:
//   * PLLB or multisynth 1 registers, or a change of register 17, while CLK1 runs
//   * PLLB soft reset while CLK1 runs from PLLB
//   * CLK1 enabled before the PLL it uses has locked
//   * VCO of PLLB outside 600..900 MHz while CLK1 is enabled from it
//   * MS1 integer mode with an odd or fractional ratio, or ratio below 4

module si5351_model #(
    parameter real XTAL_HZ    = 25.0e6,
    parameter real SYSINIT_NS = 100000.0,
    parameter real LOCK_NS    = 200000.0,
    parameter real LOCKB_NS   = 1000000.0
) (
    inout  wire scl,
    inout  wire sda,
    output reg  clk0
);
    i2c_slave #(.ADDR(7'h60)) u_s (.scl(scl), .sda(sda));

    real    freq_hz;
    real    vco_hz, fb_ratio, ms_ratio;
    integer viol;
    integer n_trim_writes, n_pll_resets;
    reg     sys_init, lol_a, locked;
    event   freq_ev;
    reg     running;                 // output enabled and PLL locked
    reg [7:0] old16, old17;
    // CLK1 / PLLB
    real    freq1_hz;
    real    vco_b_hz, fbb_ratio, ms1_ratio;
    integer n_pllb_resets;
    reg     lol_b, lockedb, running1;

    initial begin
        freq_hz = 0.0; viol = 0; n_trim_writes = 0; n_pll_resets = 0;
        sys_init = 1'b1; lol_a = 1'b1; locked = 1'b0; running = 1'b0; clk0 = 1'b0; old16 = 8'h00;
        vco_hz = 0.0; fb_ratio = 0.0; ms_ratio = 0.0;
        freq1_hz = 0.0; vco_b_hz = 0.0; fbb_ratio = 0.0; ms1_ratio = 0.0; n_pllb_resets = 0;
        lol_b = 1'b1; lockedb = 1'b0; running1 = 1'b0; old17 = 8'h00;
    end

    task status_update;
        begin
            u_s.mem[0] = {sys_init, lol_b, lol_a, 1'b0, 1'b0, 3'b000};
        end
    endtask

    initial begin
        status_update;
        #(SYSINIT_NS);
        sys_init = 1'b0;
        status_update;
    end

    task flag;
        input [511:0] what;
        begin
            viol = viol + 1;
            $display("FAIL si5351 model at %0t: %0s", $time, what);
        end
    endtask

    // ---- frequency from the registers
    integer p1a, p2a, p3a, p1m, p2m, p3m, r_div;
    reg     out_en, pdn, ms_int, divby4;
    task recalc;
        real f;
        begin
            p1a = {u_s.mem[28][1:0], u_s.mem[29], u_s.mem[30]};
            p2a = {u_s.mem[31][3:0], u_s.mem[32], u_s.mem[33]};
            p3a = {u_s.mem[31][7:4], u_s.mem[26], u_s.mem[27]};
            p1m = {u_s.mem[44][1:0], u_s.mem[45], u_s.mem[46]};
            p2m = {u_s.mem[47][3:0], u_s.mem[48], u_s.mem[49]};
            p3m = {u_s.mem[47][7:4], u_s.mem[42], u_s.mem[43]};
            r_div  = 1 << u_s.mem[44][6:4];
            divby4 = (u_s.mem[44][3:2] == 2'b11);
            pdn    = u_s.mem[16][7];
            ms_int = u_s.mem[16][6];
            out_en = ~u_s.mem[3][0] & ~pdn & (u_s.mem[16][3:2] == 2'b11) & ~u_s.mem[16][5];
            f = 0.0;
            if (p3a != 0 && p3m != 0) begin
                fb_ratio = (p1a + 512.0 + (p2a * 1.0) / p3a) / 128.0;
                vco_hz   = XTAL_HZ * fb_ratio;
                ms_ratio = divby4 ? 4.0 : (p1m + 512.0 + (p2m * 1.0) / p3m) / 128.0;
                if (locked && (vco_hz < 600.0e6 || vco_hz > 900.0e6)) begin
                    locked = 1'b0; lol_a = 1'b1; status_update;
                    if (out_en) flag("VCO outside 600..900 MHz");
                end
                if (out_en) begin
                    if (ms_int && (ms_ratio != $floor(ms_ratio) || ($rtoi(ms_ratio) % 2) != 0))
                        flag("MS0_INT set with an odd or fractional ratio");
                    if (ms_ratio < 4.0) flag("MS0 ratio below 4");
                    if (fb_ratio < 15.0 || fb_ratio > 90.0) flag("PLL feedback ratio outside 15..90");
                end
                f = vco_hz / ms_ratio / r_div;
            end
            running = out_en & locked;
            if (running) begin
                if (freq_hz == 0.0) begin freq_hz = f; -> freq_ev; end
                else freq_hz = f;
            end else begin
                freq_hz = 0.0;
            end
        end
    endtask

    // ---- CLK1 frequency from the registers
    integer p1b, p2b, p3b, p1m1, p2m1, p3m1, r1_div;
    reg     out_en1, pdn1, ms1_int, divby4_1, ms1_srcb, pll1_ok, was_en1;
    initial begin out_en1 = 1'b0; ms1_srcb = 1'b0; end
    task recalc1;
        real f1;
        begin
            p1b  = {u_s.mem[36][1:0], u_s.mem[37], u_s.mem[38]};
            p2b  = {u_s.mem[39][3:0], u_s.mem[40], u_s.mem[41]};
            p3b  = {u_s.mem[39][7:4], u_s.mem[34], u_s.mem[35]};
            p1m1 = {u_s.mem[52][1:0], u_s.mem[53], u_s.mem[54]};
            p2m1 = {u_s.mem[55][3:0], u_s.mem[56], u_s.mem[57]};
            p3m1 = {u_s.mem[55][7:4], u_s.mem[50], u_s.mem[51]};
            r1_div   = 1 << u_s.mem[52][6:4];
            divby4_1 = (u_s.mem[52][3:2] == 2'b11);
            pdn1     = u_s.mem[17][7];
            ms1_int  = u_s.mem[17][6];
            ms1_srcb = u_s.mem[17][5];
            was_en1  = out_en1;
            out_en1  = ~u_s.mem[3][1] & ~pdn1 & (u_s.mem[17][3:2] == 2'b11);
            f1 = 0.0;
            if (p3b != 0) begin
                fbb_ratio = (p1b + 512.0 + (p2b * 1.0) / p3b) / 128.0;
                vco_b_hz  = XTAL_HZ * fbb_ratio;
                if (lockedb && (vco_b_hz < 600.0e6 || vco_b_hz > 900.0e6)) begin
                    lockedb = 1'b0; lol_b = 1'b1; status_update;
                    if (out_en1 && ms1_srcb) flag("VCO of PLLB outside 600..900 MHz");
                end
            end
            pll1_ok = ms1_srcb ? lockedb : locked;
            if (p3m1 != 0 && (ms1_srcb ? (p3b != 0) : (p3a != 0))) begin
                ms1_ratio = divby4_1 ? 4.0 : (p1m1 + 512.0 + (p2m1 * 1.0) / p3m1) / 128.0;
                if (out_en1) begin
                    if (ms1_int && (ms1_ratio != $floor(ms1_ratio) || ($rtoi(ms1_ratio) % 2) != 0))
                        flag("MS1_INT set with an odd or fractional ratio");
                    if (ms1_ratio < 4.0) flag("MS1 ratio below 4");
                    if (ms1_srcb && (fbb_ratio < 15.0 || fbb_ratio > 90.0)) flag("PLLB feedback ratio outside 15..90");
                end
                f1 = (ms1_srcb ? vco_b_hz : vco_hz) / ms1_ratio / r1_div;
            end
            if (out_en1 && !was_en1 && !pll1_ok) flag("CLK1 enabled before its PLL has locked");
            running1 = out_en1 & pll1_ok;
            freq1_hz = running1 ? f1 : 0.0;
        end
    endtask

    // ---- register writes
    always @(u_s.wr_ev) begin
        // running as it was BEFORE this write is what matters for the checks
        if (running) begin
            if ((u_s.wr_reg >= 8'd15 && u_s.wr_reg <= 8'd29) || (u_s.wr_reg >= 8'd42 && u_s.wr_reg <= 8'd49)
                || (u_s.wr_reg == 8'd16 && u_s.wr_val != old16))
                flag("PLL / multisynth register written while CLK0 is running");
            if (u_s.wr_reg == 8'd177 && u_s.wr_val[5]) flag("PLLA soft reset while CLK0 is running");
        end
        if (running1) begin
            if ((u_s.wr_reg >= 8'd34 && u_s.wr_reg <= 8'd41) || (u_s.wr_reg >= 8'd50 && u_s.wr_reg <= 8'd57)
                || (u_s.wr_reg == 8'd17 && u_s.wr_val != old17))
                flag("PLLB / multisynth 1 register written while CLK1 is running");
            if (u_s.wr_reg == 8'd177 && u_s.wr_val[7] && ms1_srcb) flag("PLLB soft reset while CLK1 is running");
        end
        if (u_s.wr_reg >= 8'd30 && u_s.wr_reg <= 8'd33) n_trim_writes = n_trim_writes + 1;
        if (u_s.wr_reg == 8'd177 && u_s.wr_val[5]) begin
            n_pll_resets = n_pll_resets + 1;
            lol_a = 1'b1; locked = 1'b0; status_update;
            -> pll_rst_ev;
        end
        if (u_s.wr_reg == 8'd177 && u_s.wr_val[7]) begin
            n_pllb_resets = n_pllb_resets + 1;
            lol_b = 1'b1; lockedb = 1'b0; status_update;
            -> pllb_rst_ev;
        end
        recalc;
        recalc1;
        old16 = u_s.mem[16];
        old17 = u_s.mem[17];
    end

    // PLL lock, a fixed time after a soft reset
    event pll_rst_ev;
    always @(pll_rst_ev) begin
        #(LOCK_NS);
        if (p3a != 0) begin locked = 1'b1; lol_a = 1'b0; status_update; recalc; recalc1; end
    end

    // PLLB lock, a fixed (longer) time after a PLLB soft reset
    event pllb_rst_ev;
    always @(pllb_rst_ev) begin
        #(LOCKB_NS);
        if (p3b != 0) begin lockedb = 1'b1; lol_b = 1'b0; status_update; recalc; recalc1; end
    end

    // ---- clock generator, absolute time scheduling
    real t_edge, half_ns;
    always begin
        if (freq_hz > 0.0) begin
            half_ns = 0.5e9 / freq_hz;
            if (t_edge < 0.0) t_edge = $realtime;
            t_edge = t_edge + half_ns;
            #(t_edge - $realtime);
            clk0 = ~clk0;
        end else begin
            clk0 = 1'b0;
            t_edge = -1.0;
            @(freq_ev);
        end
    end
    initial t_edge = -1.0;
endmodule
