// paula_chan - one Paula audio channel (helper for paula_audio).
//
// Follows the Amiga Hardware Reference Manual audio state diagram, states
//   000 idle
//   001 DMA on, waiting for the first AUDxDAT word
//   101 DMA on, first word received, waiting for the second AUDxDAT word
//   010 high byte playing
//   011 low byte playing
// State changes happen only on cycles where `tick` (one per CCK) is high.
//
// Tick numbering: "tick edge T(n)" is the clock edge that ends the n-th cycle
// with tick high.  A register write (wr_*) processed between T(m) and T(m+1)
// is "after T(m)".  A write processed on the very edge T(m) counts as after T(m).
//
// Start sequences (a DAT write is a pulse on wr_dat; the word is remembered until
// the next tick):
//
//   DMA start    000 --DMA on--> 001
//                001 --AUDxDAT--> 101   own INTREQ bit set; the word is NOT played
//                101 --AUDxDAT--> 010   period counter and volume loaded, the word
//                                       written by THIS second write becomes the
//                                       output buffer, its high byte starts
//                (on the real machine the first word is a throw-away: the copy
//                follows the chip, so its first byte must start on the second write)
//   non-DMA      000 --AUDxDAT, DMA off, own INTREQ bit clear--> 010   (buffer loaded
//   start        from that word, own INTREQ bit set)
//   DMA off      001 or 101 with DMA off --> 000, a pending first-word write is
//                forgotten, so a later DMA start needs two writes again
//
// Trigger-to-first-byte delay: the triggering AUDxDAT write is after T(m); the
// high byte becomes the output sample on edge T(m+1), i.e. ONE tick after the
// write.  The same for the DMA start (second write) and the non-DMA start.
// (The HRM gives no absolute latency; one tick is the smallest this
// tick-synchronous structure allows.)
//
// Byte timing: from 010, each byte lasts exactly `per` ticks: 010 -> 011 -> 010 ...
// The period counter is loaded with AUDxPER when a byte starts and counts down on
// each tick; the byte ends on the tick where it equals 1.  AUDxPER = 0 behaves as
// 65536 by counter wrap.  A write to AUDxPER does not disturb the byte in
// progress; it is used at the next reload.  Volume is read continuously.
//
// End of the low byte (011): if DMA is on for this channel, or the channel's own
// INTREQ bit has been cleared by software, the next word is taken from AUDxDAT
// (the old word again if nothing new was written), the own INTREQ bit is set and
// play continues in 010.  Otherwise the channel goes idle (000) and the output
// sample holds its last value.
//
// Own INTREQ bit (irq_set pulse): set on 001 -> 101, on a non-DMA start, and each
// time a word is taken at the end of a low byte (also in DMA mode).  Not set on
// 101 -> 010.  NOT modelled: the real chip's end-of-block interrupt, which comes
// from the AUDxLEN count in Agnus and is not visible on the register bus.  The
// copy's bit is therefore set more often than the real one.  It is used only for
// the rule above, so the consequence is: after DMA is switched off, the copy may
// stop one word earlier or one word later than the real chip.
//
// Modulation: if att_vol / att_per is set the channel does not sound; each time
// a word starts to play (the tick that enters 010 with that word; not the
// throw-away first DMA word) the 16-bit word is passed to the next channel's
// AUDxVOL (att_vol) or AUDxPER (att_per) via mod_*_we/mod_data (registered pulse,
// effective one clock later).  If both are set, words alternate volume, period,
// volume, ... starting with volume at every start from idle.

module paula_chan (
    input  wire        clk28,
    input  wire        rst,
    input  wire        tick,

    input  wire        wr_per,
    input  wire        wr_vol,
    input  wire        wr_dat,
    input  wire [15:0] wdata,

    input  wire        dma_on,
    input  wire        irq_pend,
    input  wire        att_vol,
    input  wire        att_per,

    input  wire        m_vol_we,
    input  wire        m_per_we,
    input  wire [15:0] m_data,

    output reg         irq_set,
    output reg         mod_vol_we,
    output reg         mod_per_we,
    output reg  [15:0] mod_data,

    output wire signed [14:0] prod     // sample * volume (0 while modulating)
);

    localparam [2:0] S_IDLE = 3'b000,
                     S_DMA1 = 3'b001,
                     S_DMA2 = 3'b101,
                     S_HI   = 3'b010,
                     S_LO   = 3'b011;

    reg  [2:0]  state;
    reg  [15:0] per;
    reg  [6:0]  vol;
    reg  [15:0] dat;
    reg         dat_wr;
    reg  [15:0] word;
    reg  [15:0] percnt;
    reg  [7:0]  smp;
    reg         to_per;      // next modulation word goes to the period register

    wire modulating = att_vol | att_per;

    // A word starts to play at this tick (entering 010 with the word in `dat`).
    wire idle_start  = (state == S_IDLE) && !dma_on && dat_wr && !irq_pend;
    wire dma_start   = (state == S_DMA2) && dma_on && dat_wr;
    wire lo_continue = (state == S_LO) && (percnt == 16'd1) && (dma_on || !irq_pend);
    wire start_word  = tick && (idle_start || dma_start || lo_continue);

    always @(posedge clk28) begin
        if (rst) begin
            state      <= S_IDLE;
            per        <= 16'd0;
            vol        <= 7'd0;
            dat        <= 16'd0;
            dat_wr     <= 1'b0;
            word       <= 16'd0;
            percnt     <= 16'd0;
            smp        <= 8'd0;
            to_per     <= 1'b0;
            irq_set    <= 1'b0;
            mod_vol_we <= 1'b0;
            mod_per_we <= 1'b0;
            mod_data   <= 16'd0;
        end else begin
            irq_set    <= 1'b0;
            mod_vol_we <= 1'b0;
            mod_per_we <= 1'b0;

            if (tick) begin
                case (state)
                    S_IDLE: begin
                        if (dma_on) begin
                            state  <= S_DMA1;
                            dat_wr <= 1'b0;
                        end else if (idle_start) begin
                            state   <= S_HI;
                            word    <= dat;
                            smp     <= dat[15:8];
                            percnt  <= per;
                            dat_wr  <= 1'b0;
                            irq_set <= 1'b1;
                            to_per  <= 1'b0;
                        end
                    end
                    S_DMA1: begin
                        if (!dma_on) begin
                            state  <= S_IDLE;
                            dat_wr <= 1'b0;
                        end else if (dat_wr) begin
                            state   <= S_DMA2;
                            dat_wr  <= 1'b0;
                            irq_set <= 1'b1;
                        end
                    end
                    S_DMA2: begin
                        if (!dma_on) begin
                            state  <= S_IDLE;
                            dat_wr <= 1'b0;
                        end else if (dma_start) begin
                            state   <= S_HI;
                            word    <= dat;
                            smp     <= dat[15:8];
                            percnt  <= per;
                            dat_wr  <= 1'b0;
                            to_per  <= 1'b0;
                        end
                    end
                    S_HI: begin
                        if (percnt == 16'd1) begin
                            state  <= S_LO;
                            percnt <= per;
                            smp    <= word[7:0];
                        end else begin
                            percnt <= percnt - 16'd1;
                        end
                    end
                    S_LO: begin
                        if (percnt == 16'd1) begin
                            if (dma_on || !irq_pend) begin
                                state   <= S_HI;
                                word    <= dat;
                                dat_wr  <= 1'b0;
                                irq_set <= 1'b1;
                                percnt  <= per;
                                smp     <= dat[15:8];
                            end else begin
                                state <= S_IDLE;
                            end
                        end else begin
                            percnt <= percnt - 16'd1;
                        end
                    end
                    default: state <= S_IDLE;
                endcase
            end

            if (start_word) begin
                if (att_vol && att_per) begin
                    if (to_per) mod_per_we <= 1'b1;
                    else        mod_vol_we <= 1'b1;
                    to_per <= ~to_per;
                end else if (att_vol) begin
                    mod_vol_we <= 1'b1;
                end else if (att_per) begin
                    mod_per_we <= 1'b1;
                end
                mod_data <= dat;
            end

            // Register writes (after the tick logic so a write coinciding with
            // a tick wins for the registers it touches).
            if (wr_per) per <= wdata;
            if (wr_vol) vol <= wdata[6:0];
            if (wr_dat) begin
                dat    <= wdata;
                dat_wr <= 1'b1;
            end
            if (m_vol_we) vol <= m_data[6:0];
            if (m_per_we) per <= m_data;
        end
    end

    wire [6:0] vol_eff = vol[6] ? 7'd64 : {1'b0, vol[5:0]};
    wire signed [15:0] prod_full = $signed(smp) * $signed({1'b0, vol_eff});
    assign prod = modulating ? 15'sd0 : prod_full[14:0];

endmodule
