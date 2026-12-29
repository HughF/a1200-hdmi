// i2s_tx - standard I2S transmitter slaved to the 48 kHz phase accumulator in
// audio_out.
//
// `phase` is the top 7 bits of the 32-bit accumulator that wraps once per
// 48 kHz frame: phase[6:1] is the bit slot 0..63 (so SCLK = 64 x fs), phase[0]
// is the half of the slot.  `frame_start` is high in the first cycle of each
// frame (phase == 0).
//
//   sclk   = phase[0]      low in the first half of a slot, high in the second:
//                          data and LRCLK change on the falling edge (slot start),
//                          the receiver samples on the rising edge
//   lrclk  = phase[6]      low = left (slots 0-31), high = right (slots 32-63)
//   sdata  : in slot j (0-31) of each half: j = 0 is the pad bit of the previous
//            word (always 0), j = 1..16 are bits 15..0 of the 16-bit word, j =
//            17..31 are 0.  So the MSB is one SCLK after the LRCLK edge.
//
// The words are taken from pcm_l/pcm_r at frame_start, so the I2S frame that
// starts at a 48 kHz boundary carries the average computed for the period that
// ended at the previous boundary.  Outputs are registered (one cycle behind
// `phase`; the sclk edges and data edges stay aligned with each other).
//
// Slot lengths are 9 or 10 clk28 cycles (the slots are not equal in clk28
// terms; the average bit clock is exactly 64 x the average fs).

module i2s_tx (
    input  wire        clk28,
    input  wire        rst,
    input  wire        frame_start,
    input  wire [6:0]  phase,
    input  wire [15:0] pcm_l,
    input  wire [15:0] pcm_r,
    output reg         sclk,
    output reg         lrclk,
    output reg         sdata
);

    reg [15:0] wl, wr;

    wire [4:0]  j    = phase[5:1];
    wire [15:0] word = phase[6] ? wr : wl;
    wire        bitv = (j >= 5'd1 && j <= 5'd16) ? word[5'd16 - j] : 1'b0;

    always @(posedge clk28) begin
        if (rst) begin
            wl    <= 16'd0;
            wr    <= 16'd0;
            sclk  <= 1'b0;
            lrclk <= 1'b0;
            sdata <= 1'b0;
        end else begin
            if (frame_start) begin
                wl <= pcm_l;
                wr <= pcm_r;
            end
            sclk  <= phase[0];
            lrclk <= phase[6];
            sdata <= bitv;
        end
    end

endmodule
