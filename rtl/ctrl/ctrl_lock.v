`timescale 1ns/1ps
// ctrl_lock - frame-lock loop: steers the output pixel clock so that the output
// frame rate equals the Amiga frame rate and the output frame starts a fixed
// time after the input frame.
//
// Everything runs in the clk (28 MHz) domain, in ticks of that clock.
//   in_stb    one pulse per input frame (a field when the Amiga is interlaced)
//   out_stb   one pulse per output frame, already in the clk domain (through
//             pulse_xing); its fixed few-tick latency is absorbed in lock_phase
//   in_ok     the input is valid (beam_sync is locked)
//   lock_phase  wanted time from in_stb to out_stb, in ticks
// Result: `u`, the trim of the PLL feedback numerator in steps of 1/2^19 of the
// feedback ratio (0.055 ppm per step, positive = faster pixel clock), and the
// flags `free` (running at the nominal clock) and `locked`.
//
// One update per output frame, made when out_stb arrives.  Nothing is divided:
// every term is an add, a shift or a clamp.
//
// Measurements at an output event (all in ticks):
//   ph     time since the last in_stb
//   tout   time since the previous out_stb
//   tl,tp  the last two input frame periods (tin_sum = tl + tp, so interlaced
//          fields of 312 and 313 lines cancel in every term that uses it)
//   e      phase error = wrap(ph - lock_phase) to +-tin_avg/2
//   e2     e + previous e (twice the two-event average)
//   fd2    2*tout - tin_sum (twice the frequency error, in ticks per frame)
//
// Tracking (velocity form), each event:
//   tgt  = clamp(-e2 / 8, +-tout_nom / 128)       wanted fd2, from the phase error
//   d    = clamp(fd2 - tgt, +-(SLEW*8 >> KF)) << KF
//   u_fx = clamp(u_fx + d, +-TRIM_MAX*8)           u = u_fx / 8
// i.e. the trim is an integrator driven by (frequency error - phase-derived
// frequency target).  When the frequency error equals the target the trim stops
// moving, which at phase error 0 means frequency error 0.  The target is
// clamped to +-0.78 % of the frame in these units (fd2 is twice the period error),
// so a large phase error cannot drive the clock more than 0.39 % away from nominal
// (pull-in speed limit).  The trim slews at most SLEW steps (about 226 ppm) per
// frame.
//
// Linearised loop (per frame): G = change of the output frame period, in ticks of
// clk, per trim step.  Real values are 0.0255 to 0.0313 (0.055 ppm per step times
// 477k to 568k ticks per frame); the closed-loop poles were computed for G from
// 0.012 to 0.033 and lie at |z| <= 0.91 for every mode and clock (sim/ctrl/py/eig.py).
//
// Free running: u ramps to 0 at SLEW per frame; the nominal output period is
// measured whenever u has been 0 for two events.  TRACK is entered after 8
// consecutive events with the input valid and the nominal output period within
// 0.39 % of the input period (|fdn| <= tout_nom/128, fdn being twice the period
// difference); it is left when the input becomes invalid or the difference exceeds
// 0.59 %.  The trim clamp (+-0.5 %) lies between the two, and a PAL Amiga with a
// 60 Hz output mode (17 % apart) stays free running.
//
// GS scales the loop gain for simulation with frames 2^GS times shorter than
// real (the ratio of tick counts per trim step shrinks by that factor).  The
// real design uses GS = 0.

module ctrl_lock #(
    parameter GS       = 0,
    parameter TRIM_MAX = 90112,      // trim limit in steps (0.5 %)
    parameter SLEW     = 4096        // largest trim change per frame in steps
) (
    input  wire               clk,
    input  wire               clr,           // hold in reset (u = 0, free running)
    input  wire               in_stb,
    input  wire               out_stb,
    input  wire               in_ok,
    input  wire        [20:0] lock_phase,
    output wire signed [17:0] u,
    output reg                free,
    output reg                locked
);
    localparam KF     = 6 + GS;
    localparam [23:0] SL   = SLEW * 8;
    localparam [23:0] TM   = TRIM_MAX * 8;
    localparam [23:0] DMAX = (SLEW * 8) >> KF;
    localparam [20:0] CSAT = 21'h1FFFFF;

    // -------------------------------------------------- strobe measurements
    reg [20:0] c_in, c_out;
    reg [1:0]  in_cnt;
    reg        out_seen;
    reg [20:0] tin_last, tin_prev;

    wire in_sat  = (c_in  == CSAT);
    wire out_sat = (c_out == CSAT);

    // latched at an output event
    reg [21:0] l_ph, l_tout;
    reg [20:0] l_tl, l_tp;
    reg        l_inok;
    reg [3:0]  step;

    // -------------------------------------------------- loop state
    reg signed [23:0] u_fx;
    reg signed [23:0] e_prev;
    reg [21:0]        tout_nom;
    reg               nom_valid;
    reg               u0prev;
    reg [3:0]         q;
    reg [7:0]         lockcnt;

    // -------------------------------------------------- pipeline registers
    reg signed [23:0] tin_sum, tin_avg, half, e0, e, e2, fd2, fdn;
    reg signed [23:0] tgt0, tgt, dd, dc, lim, thr_hi, a_fdn, a_e2;
    reg        [21:0] tn_eff;
    reg               capt;

    assign u = u_fx[20:3];

    function signed [23:0] sat;
        input signed [23:0] x;
        input signed [23:0] l;
        begin
            if (x > l)       sat = l;
            else if (x < -l) sat = -l;
            else             sat = x;
        end
    endfunction

    function signed [23:0] absv;
        input signed [23:0] x;
        begin
            absv = (x < 0) ? -x : x;
        end
    endfunction

    wire signed [23:0] sl_s   = SL;
    wire signed [23:0] tm_s   = TM;
    wire signed [23:0] dmax_s = DMAX;

    // u ramped one step toward 0
    wire signed [23:0] u_ramp = (u_fx >  sl_s) ? (u_fx - sl_s) :
                                (u_fx < -sl_s) ? (u_fx + sl_s) : 24'sd0;

    wire [3:0] q_nx = (q == 4'd15) ? q : q + 4'd1;

    always @(posedge clk) begin
        if (clr) begin
            c_in      <= 21'd0;
            c_out     <= 21'd0;
            in_cnt    <= 2'd0;
            out_seen  <= 1'b0;
            tin_last  <= 21'd0;
            tin_prev  <= 21'd0;
            step      <= 4'd0;
            u_fx      <= 24'sd0;
            e_prev    <= 24'sd0;
            tout_nom  <= 22'd0;
            nom_valid <= 1'b0;
            u0prev    <= 1'b1;
            q         <= 4'd0;
            lockcnt   <= 8'd0;
            free      <= 1'b1;
            locked    <= 1'b0;
        end else begin
            // ---------------- input strobe
            if (in_stb) begin
                c_in     <= 21'd0;
                tin_prev <= tin_last;
                tin_last <= c_in + 21'd1;
                if (in_cnt != 2'd3) in_cnt <= in_cnt + 2'd1;
            end else if (!in_sat) begin
                c_in <= c_in + 21'd1;
            end else begin
                in_cnt <= 2'd0;                      // strobes stopped
            end

            // ---------------- output strobe
            if (out_stb) begin
                c_out    <= 21'd0;
                out_seen <= 1'b1;
                if (out_seen && !out_sat) begin
                    l_ph   <= {1'b0, c_in} + 22'd1;
                    l_tout <= {1'b0, c_out} + 22'd1;
                    l_tl   <= tin_last;
                    l_tp   <= tin_prev;
                    l_inok <= in_ok && (in_cnt == 2'd3) && !in_sat;
                    step   <= 4'd1;
                end
            end else if (!out_sat) begin
                c_out <= c_out + 21'd1;
            end else begin
                out_seen <= 1'b0;                    // output strobes stopped
                free     <= 1'b1;
                q        <= 4'd0;
                locked   <= 1'b0;
            end

            // ---------------- update, one small step per clock
            case (step)
            4'd1: begin
                tin_sum <= $signed({2'b00, l_tl}) + $signed({2'b00, l_tp});
                e0      <= $signed({2'b00, l_ph}) - $signed({3'b000, lock_phase});
                capt    <= free && (u_fx == 24'sd0) && u0prev;
                step    <= 4'd2;
            end
            4'd2: begin
                tin_avg <= tin_sum >>> 1;
                fd2     <= $signed({1'b0, l_tout, 1'b0}) - tin_sum;
                tn_eff  <= capt ? l_tout : tout_nom;
                step    <= 4'd3;
            end
            4'd3: begin
                half     <= tin_avg >>> 1;
                fdn      <= $signed({1'b0, tn_eff, 1'b0}) - tin_sum;
                tout_nom <= tn_eff;
                if (capt) nom_valid <= 1'b1;
                lim      <= $signed({2'b00, tn_eff[21:7]});
                thr_hi   <= $signed({2'b00, tn_eff[21:7]}) + $signed({3'b000, tn_eff[21:8]});
                step     <= 4'd4;
            end
            4'd4: begin
                if (e0 >= half)       e <= e0 - tin_avg;
                else if (e0 < -half)  e <= e0 + tin_avg;
                else                  e <= e0;
                a_fdn <= absv(fdn);
                step  <= 4'd5;
            end
            4'd5: begin
                e2     <= e + e_prev;
                e_prev <= e;
                step   <= 4'd6;
            end
            4'd6: begin
                tgt0 <= -(e2 >>> 3);
                a_e2 <= absv(e2);
                step <= 4'd7;
            end
            4'd7: begin
                tgt  <= sat(tgt0, lim);
                step <= 4'd8;
            end
            4'd8: begin
                dd   <= fd2 - tgt;
                step <= 4'd9;
            end
            4'd9: begin
                dc   <= sat(dd, dmax_s);
                step <= 4'd10;
            end
            4'd10: begin
                step <= 4'd0;
                if (free) begin
                    u0prev <= (u_fx == 24'sd0);
                    u_fx   <= u_ramp;
                    if (l_inok && nom_valid && (a_fdn <= lim)) begin
                        q <= q_nx;
                        if (q_nx >= 4'd8 && u_ramp == 24'sd0) begin
                            free    <= 1'b0;
                            lockcnt <= 8'd0;
                            locked  <= 1'b0;
                        end
                    end else begin
                        q <= 4'd0;
                    end
                end else begin
                    if (!l_inok || (a_fdn > thr_hi)) begin
                        free   <= 1'b1;
                        q      <= 4'd0;
                        locked <= 1'b0;
                        u0prev <= 1'b0;
                    end else begin
                        u_fx <= sat(u_fx + (dc <<< KF), tm_s);
                        if (a_e2 <= lim) begin
                            if (lockcnt != 8'd255) lockcnt <= lockcnt + 8'd1;
                            if (lockcnt >= 8'd15) locked <= 1'b1;
                        end else if (a_e2 > (lim <<< 1)) begin
                            lockcnt <= 8'd0;
                            locked  <= 1'b0;
                        end
                    end
                end
            end
            default: ;
            endcase
        end
    end
endmodule
