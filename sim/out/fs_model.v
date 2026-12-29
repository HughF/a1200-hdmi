// fs_model - behavioural model of the framestore READ side, for video_out tests.
//
// Implements the ports as written in docs/GATEWARE.md:
//   rd_req/rd_line/rd_bank  request: fill bank rd_bank with frame-store line rd_line
//   rd_ack                  pulse, one clock, when the fill has finished
//   rd_sel/rd_addr -> rd_data  one clk_pix later
//
// The pixel stored for (line, x) is {3'b101, line[9:0], x[10:0]}: never zero and
// it identifies exactly which line and column was read. A bank that is being
// filled (or has never been filled) returns 24'hBADBAD.
//
// Timing convention: rd_req is high in clock k. The model drives rd_ack high in
// clock k+D, where D (the "fill delay") is chosen by dmode:
//   0  D = dfix
//   1  D = uniform random 1..dmax
//   2  as 1, but every 4th request takes exactly dmax
//   3  D = dfirst if rd_line == dfirst_line, else dfix; the first dfirst_skip requests
//      for that line (counted from reset) still take dfix
//
// Rule checks (counted, never fatal):
//   viol_req   rd_req in a clock where the previous request has not yet been
//              acknowledged (including the clock in which rd_ack is high)
//   viol_read  rd_sel equal to the bank being filled in any clock from the one
//              holding rd_req up to and including the one holding rd_ack
//   viol_ack_pulse is not needed: rd_ack is generated here as a single clock.
module fs_model (
    input  wire        clk,
    input  wire        rst,
    input  wire        rd_req,
    input  wire [9:0]  rd_line,
    input  wire        rd_bank,
    output reg         rd_ack,
    input  wire        rd_sel,
    input  wire [10:0] rd_addr,
    output reg  [23:0] rd_data,

    input  wire [31:0] dmode,
    input  wire [31:0] dfix,
    input  wire [31:0] dmax,
    input  wire [31:0] dfirst,
    input  wire [31:0] dfirst_line,

    output reg  [31:0] n_req,
    output reg  [31:0] viol_req,
    output reg  [31:0] viol_read,
    output reg  [31:0] max_d       // largest delay actually used
);
    localparam [10:0] INV = 11'h7FF;

    reg [10:0] bl0, bl1;          // line held in each bank, INV if none / filling
    reg        busy;
    reg        fbank;
    reg [9:0]  fline;
    reg [31:0] cnt;
    integer    seed;
    integer    rnd;
    reg [31:0] d;
    reg [31:0] dfirst_skip = 32'd0;   // set by hierarchical reference from a test bench
    reg [31:0] nmatch;                // requests seen so far for line dfirst_line

    wire [10:0] cur_line = rd_sel ? bl1 : bl0;

    always @(posedge clk) begin
        if (rst) begin
            bl0       <= INV;
            bl1       <= INV;
            busy      <= 1'b0;
            rd_ack    <= 1'b0;
            cnt       <= 32'd0;
            n_req     <= 32'd0;
            viol_req  <= 32'd0;
            viol_read <= 32'd0;
            max_d     <= 32'd0;
            nmatch    <= 32'd0;
            seed      <= 32'h1234abcd;
            rd_data   <= 24'd0;
        end else begin
            rd_ack <= 1'b0;

            // data path: one clock after rd_sel / rd_addr
            rd_data <= (cur_line == INV) ? 24'hBADBAD : {3'b101, cur_line[9:0], rd_addr};

            // reading the bank that is being filled
            if ((busy && rd_sel == fbank) || (rd_req && rd_sel == rd_bank))
                viol_read <= viol_read + 32'd1;

            // fill completes: busy drops after the clock that carried rd_ack
            if (rd_ack) busy <= 1'b0;
            else if (busy && cnt != 32'd0) begin
                cnt <= cnt - 32'd1;
                if (cnt == 32'd1) begin
                    rd_ack <= 1'b1;
                    if (fbank) bl1 <= {1'b0, fline}; else bl0 <= {1'b0, fline};
                end
            end

            if (rd_req) begin
                n_req <= n_req + 32'd1;
                if ({22'd0, rd_line} == dfirst_line) nmatch <= nmatch + 32'd1;
                if (busy) viol_req <= viol_req + 32'd1;
                else begin
                    // choose the delay
                    rnd = $random(seed);
                    case (dmode)
                        32'd1:   d = 32'd1 + ({1'b0, rnd[30:0]} % dmax);
                        32'd2:   d = (n_req[1:0] == 2'd3) ? dmax : 32'd1 + ({1'b0, rnd[30:0]} % dmax);
                        32'd3:   d = ({22'd0, rd_line} == dfirst_line && nmatch >= dfirst_skip) ? dfirst : dfix;
                        default: d = dfix;
                    endcase
                    if (d == 32'd0) d = 32'd1;
                    if (d > max_d) max_d <= d;
                    busy   <= 1'b1;
                    fbank  <= rd_bank;
                    fline  <= rd_line;
                    if (rd_bank) bl1 <= INV; else bl0 <= INV;
                    if (d == 32'd1) begin
                        rd_ack <= 1'b1;
                        cnt    <= 32'd0;
                        if (rd_bank) bl1 <= {1'b0, rd_line}; else bl0 <= {1'b0, rd_line};
                    end else begin
                        cnt <= d - 32'd1;
                    end
                end
            end
        end
    end
endmodule
