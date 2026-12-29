`timescale 1ns/1ps
// i2c_mon - I2C bus legality monitor.  Watches the wired-AND bus only.
//
// Checks (standard-mode minimums, times multiplied by SCALE for a faster
// simulation):
//   SCL low  >= 4.7 us      SCL high >= 4.0 us       data setup >= 250 ns
//   START hold >= 4.0 us    repeated START setup >= 4.7 us
//   STOP setup >= 4.0 us    bus free before START >= 4.7 us
//   SDA changes while SCL is high only as START or STOP, and START / STOP
//   only on a byte boundary (a multiple of 9 clocks since the START)
//   (the rising edge of SCL that precedes a START or STOP is part of that
//   condition, so the clock count before it is 9 per byte plus one)
// Counts transactions and measures the SCL period inside bytes.
// Any violation prints a line starting with FAIL and increments `errors`.

module i2c_mon #(
    parameter real SCALE = 1.0,
    parameter      NAME  = "mon"
) (
    input wire scl,
    input wire sda
);
    localparam real T_LOW = 4700.0 * SCALE, T_HIGH = 4000.0 * SCALE,
                    T_SU_DAT = 250.0 * SCALE, T_HD_STA = 4000.0 * SCALE,
                    T_SU_STA = 4700.0 * SCALE, T_SU_STO = 4000.0 * SCALE,
                    T_BUF = 4700.0 * SCALE;

    integer errors, n_start, n_stop, n_bytes, n_idle_clk;
    real    per_min, per_max, last_act;
    reg     in_tr;
    integer bits;
    real    t_rise, t_fall, t_sda, t_start, t_stop;
    reg     after_start;
    reg     scl_q, sda_q;
    reg     armed;
    initial begin
        errors = 0; n_start = 0; n_stop = 0; n_bytes = 0; n_idle_clk = 0;
        per_min = 1.0e12; per_max = 0.0; last_act = 0.0;
        in_tr = 1'b0; bits = 0;
        t_rise = -1.0e9; t_fall = -1.0e9; t_sda = -1.0e9; t_start = -1.0e9; t_stop = -1.0e9;
        after_start = 1'b0; armed = 1'b0;
    end
    // checking starts 1 us after the first time both lines are high
    always @(scl or sda) if (scl === 1'b1 && sda === 1'b1 && !armed) begin #1000.0; armed = 1'b1; end

    task bad;
        input [255:0] what;
        begin
            if (armed) begin
                errors = errors + 1;
                if (errors <= 20) $display("FAIL %0s at %0t: %0s", NAME, $time, what);
            end
        end
    endtask

    // START
    always @(negedge sda) begin
        t_sda = $realtime;
        last_act = $realtime;
        if (scl === 1'b1) begin
            n_start = n_start + 1;
            if (in_tr) begin
                if (bits % 9 != 1) bad("repeated START mid-byte");
                if ($realtime - t_rise < T_SU_STA) bad("repeated START setup time");
            end else begin
                if ($realtime - t_stop < T_BUF) bad("bus free time before START");
            end
            in_tr = 1'b1; bits = 0; t_start = $realtime; after_start = 1'b1;
        end else begin
            if ($realtime - t_fall < 0.0) bad("data hold");
        end
    end

    // STOP
    always @(posedge sda) begin
        t_sda = $realtime;
        last_act = $realtime;
        if (scl === 1'b1) begin
            n_stop = n_stop + 1;
            if (in_tr) begin
                if (bits % 9 != 1) bad("STOP mid-byte");
            end
            if ($realtime - t_rise < T_SU_STO) bad("STOP setup time");
            in_tr = 1'b0; t_stop = $realtime; after_start = 1'b0;
        end
    end

    always @(posedge scl) begin
        last_act = $realtime;
        if ($realtime - t_fall < T_LOW) bad("SCL low time");
        if ($realtime - t_sda < T_SU_DAT && scl_q === 1'b0 && t_sda > t_fall) bad("data setup time");
        if (in_tr) begin
            bits = bits + 1;
            if (bits % 9 == 0) n_bytes = n_bytes + 1;
            if (bits > 1) begin
                if ($realtime - t_rise < per_min) per_min = $realtime - t_rise;
                if ($realtime - t_rise > per_max) per_max = $realtime - t_rise;
            end
        end else begin
            n_idle_clk = n_idle_clk + 1;
        end
        t_rise = $realtime;
    end

    always @(negedge scl) begin
        last_act = $realtime;
        if ($realtime - t_rise < T_HIGH) bad("SCL high time");
        if (after_start) begin
            if ($realtime - t_start < T_HD_STA) bad("START hold time");
            after_start = 1'b0;
        end
        t_fall = $realtime;
    end

    always @(scl) scl_q <= scl;
    always @(sda) sda_q <= sda;

    // a data change in the middle of an SCL-high time that is not START/STOP cannot
    // be seen separately: any SDA edge with SCL high is classified above.

    // forget the transaction in progress and stay quiet until the bus is idle again;
    // used by test benches around a deliberate reset in the middle of a transaction
    task resync;
        begin
            armed = 1'b0; in_tr = 1'b0; bits = 0; after_start = 1'b0;
        end
    endtask

    task clear_stats;
        begin
            per_min = 1.0e12; per_max = 0.0;
        end
    endtask

    task report;
        begin
            $display("%0s: %0d starts, %0d stops, %0d bytes, %0d idle clocks; SCL period in bytes %0.1f..%0.1f ns (%0.1f..%0.1f kHz); %0d violations",
                     NAME, n_start, n_stop, n_bytes, n_idle_clk, per_min, per_max,
                     1.0e6 / per_max, 1.0e6 / per_min, errors);
        end
    endtask
endmodule
