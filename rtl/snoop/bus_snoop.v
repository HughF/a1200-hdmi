// bus_snoop - recover chip register accesses from the tapped Lisa pins.
//
// Contract: docs/GATEWARE.md, section "bus_snoop".
//
// Timing, in clk28 cycles.  "Cycle n" is the interval between clock edge n
// and clock edge n+1; a register that changes at edge n is visible in cycle n.
//
//   cycle c0     cck_i (already registered at the I/O) is first seen low
//   cycle c0+1   s1 low
//   cycle c0+2   s2 low, s3 still high  -> "fall" is true in this cycle
//   cycle c0+3   cck_ph == 0, cck_tick == 1                 (detected fall + 1)
//   cycle c0+3+k cck_ph == k
//
// A sample point T (cfg_rga_tap / cfg_dat_tap) means: the pin value is taken
// at the clock edge that ends the cycle with cck_ph == T, i.e. the value that
// rga_i / drd_i had in cycle c0+3+T.  The pin-to-cck_ph==0 latency (3 cycles:
// two synchroniser flops plus one edge-detect flop) is therefore part of the
// meaning of the tap values.
//
// reg_stb is a registered pulse, high in the cycle after the data latch (cycle
// c0+4+dat_tap).  In that cycle reg_addr/reg_data hold the pair and they hold
// until the next data latch.  The address paired with the data is the one
// latched most recently *before* the data-latch clock edge: if
// cfg_rga_tap < cfg_dat_tap that is this slot's address; if the taps are equal
// or reversed it is the previous slot's address.
//
// Each sample point fires at most once per detected CCK fall.  While CCK is
// running cck_ph only reaches 0..7, so tap values 8..15 never fire.  If CCK
// stops, cck_ph saturates at 15 and nothing further is produced, even for a
// tap value of 15.  After reset nothing is produced until the first fall.

module bus_snoop (
    input  wire        clk28,
    input  wire        rst,

    input  wire        cck_i,
    input  wire [8:1]  rga_i,
    input  wire [15:0] drd_i,

    input  wire [3:0]  cfg_rga_tap,
    input  wire [3:0]  cfg_dat_tap,

    output reg         cck_tick,
    output reg  [3:0]  cck_ph,
    output reg         reg_stb,
    output reg  [8:0]  reg_addr,
    output reg  [15:0] reg_data
);

    // Synchroniser (s1, s2) plus the edge-detect flop (s3).  No reset: they
    // just follow the pin.
    reg s1, s2, s3;
    always @(posedge clk28) begin
        s1 <= cck_i;
        s2 <= s1;
        s3 <= s2;
    end

    wire fall = s3 & ~s2;

    reg [8:1] rga_lat;
    reg       rga_done;
    reg       dat_done;

    wire take_rga = !rga_done && (cck_ph == cfg_rga_tap);
    wire take_dat = !dat_done && (cck_ph == cfg_dat_tap);

    always @(posedge clk28) begin
        if (rst) begin
            cck_tick <= 1'b0;
            cck_ph   <= 4'd15;
            reg_stb  <= 1'b0;
            reg_addr <= 9'h1FE;
            reg_data <= 16'h0000;
            rga_lat  <= 8'hFF;
            rga_done <= 1'b1;
            dat_done <= 1'b1;
        end else begin
            cck_tick <= fall;
            reg_stb  <= 1'b0;

            if (fall)
                cck_ph <= 4'd0;
            else if (cck_ph != 4'd15)
                cck_ph <= cck_ph + 4'd1;

            // A sample at the very cycle a new fall is detected still belongs
            // to the old slot; the flags are re-armed for the new one.
            if (fall)          rga_done <= 1'b0;
            else if (take_rga) rga_done <= 1'b1;
            if (take_rga)      rga_lat  <= rga_i;

            if (fall)          dat_done <= 1'b0;
            else if (take_dat) dat_done <= 1'b1;
            if (take_dat) begin
                reg_addr <= {rga_lat, 1'b0};   // old rga_lat: latched before this edge
                reg_data <= drd_i;
                reg_stb  <= 1'b1;
            end
        end
    end

endmodule
