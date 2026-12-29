`timescale 1ns/1ps
// ctrl_rom - the register program of the control block, as a table.
//
// One entry per program counter value: {kind, device, register, value}.  The
// entries that depend on the video mode (PLL numerator, multisynth, VIC,
// aspect ratio) are chosen here from `mode` and `wide`.  `b` is the PLL
// feedback numerator to program (nominal for the mode plus the current trim).
// Two more inputs change single entries only:
//   dvi    1 = DVI output: register 0xAF is written 0x14 instead of 0x16
//   audio  1 = the 12.288 MHz audio clock on CLK1 is wanted: register 17 is
//          0x6F (powered up) instead of 0x80, register 3 is 0xFC instead of
//          0xFE, and the lock poll also waits for LOL_B (0xE8 instead of 0xA8).
//          The PLLB and multisynth 1 registers are written in both cases; with
//          audio = 0 CLK1 stays powered down and disabled.
// Sources of every value are in the header of ctrl.v.
//
// kind:  0 WR    write `value` to `register`
//        1 POLL  read `register` until (read & value) == 0     (value = mask)
//        2 CLKW  wait for the clock to settle, then release pix_rst_req
//        3 HPDW  wait for the ADV7513 to report hot plug
//        4 RUN   program done; keep polling
//        5 RET   end of the trim sub-program
// device: 0 ADV7513 (7-bit 0x39), 1 Si5351A (7-bit 0x60)

module ctrl_rom #(
    parameter [1:0] XTAL_CL = 2'b10      // Si5351 internal crystal load: 10 = 8 pF
) (
    input  wire [2:0]  mode,             // 0..5 (the caller maps 6, 7 to 0)
    input  wire        wide,             // 16:9 for the 480p / 576p modes
    input  wire        dvi,              // DVI output (register 0xAF = 0x14)
    input  wire        audio,            // CLK1 = 12.288 MHz for the audio ADC
    input  wire [18:0] b,                // PLL numerator to write (nominal + trim)
    input  wire [6:0]  pc,
    output reg  [2:0]  kind,
    output reg         dev,
    output reg  [7:0]  r,
    output reg  [7:0]  v,
    output reg  [18:0] b_nom,            // nominal numerator of this mode
    output wire [6:0]  pc_trim,          // first entry of the trim sub-program
    output wire [6:0]  pc_hpd            // entry used after hot plug is lost
);
    localparam [2:0] K_WR = 3'd0, K_POLL = 3'd1, K_CLKW = 3'd2, K_HPDW = 3'd3,
                     K_RUN = 3'd4, K_RET = 3'd5;
    localparam       D_ADV = 1'b0, D_SI = 1'b1;

    assign pc_trim = 7'd85;
    assign pc_hpd  = 7'd53;

    // ---- per-mode data
    reg        a35;                      // PLL integer part 35 (else 34)
    reg [7:0]  ms_p1;                    // multisynth 0 P1[15:8]
    reg [5:0]  vic;
    reg        a169;                     // aspect ratio 16:9
    always @* begin
        a35   = 1'b1;
        b_nom = 19'd335544;              // 25 MHz * 35.64 = 891 MHz
        ms_p1 = 8'h04;                   // /12 -> 74.25 MHz
        vic   = 6'd4;
        a169  = 1'b1;
        case (mode)
        3'd1: begin                      // 480p60, 27 MHz
            a35 = 1'b0; b_nom = 19'd293601; ms_p1 = 8'h0E;    // 25 MHz * 34.56 = 864 MHz, /32
            vic = wide ? 6'd3 : 6'd2;    a169 = wide;
        end
        3'd2: begin                      // 720p50, 74.25 MHz
            vic = 6'd19;
        end
        3'd3: begin                      // 720p60, 74.25 MHz
            vic = 6'd4;
        end
        3'd4: begin                      // 1080p50, 148.5 MHz
            ms_p1 = 8'h01; vic = 6'd31;  // /6
        end
        3'd5: begin                      // 1080p60, 148.5 MHz
            ms_p1 = 8'h01; vic = 6'd16;
        end
        default: begin                   // 576p50, 27 MHz
            a35 = 1'b0; b_nom = 19'd293601; ms_p1 = 8'h0E;
            vic = wide ? 6'd18 : 6'd17;  a169 = wide;
        end
        endcase
    end

    // ---- the table
    reg [19:0] ent;                      // {kind[2:0], dev, r[7:0], v[7:0]}
    always @* begin
        ent = {K_WR, D_ADV, 8'h00, 8'h00};
        case (pc)
        // Power down the ADV7513 while the clock changes
        7'd0:  ent = {K_WR,   D_ADV, 8'h41, 8'h50};
        // Si5351A: Data sheet Rev 1.3 Fig 10 order
        7'd1:  ent = {K_POLL, D_SI,  8'h00, 8'h80};      // wait SYS_INIT = 0
        7'd2:  ent = {K_WR,   D_SI,  8'h03, 8'hFF};      // all outputs disabled
        7'd3:  ent = {K_WR,   D_SI,  8'h10, 8'h80};      // CLK0..7 powered down
        7'd4:  ent = {K_WR,   D_SI,  8'h11, 8'h80};
        7'd5:  ent = {K_WR,   D_SI,  8'h12, 8'h80};
        7'd6:  ent = {K_WR,   D_SI,  8'h13, 8'h80};
        7'd7:  ent = {K_WR,   D_SI,  8'h14, 8'h80};
        7'd8:  ent = {K_WR,   D_SI,  8'h15, 8'h80};
        7'd9:  ent = {K_WR,   D_SI,  8'h16, 8'h80};
        7'd10: ent = {K_WR,   D_SI,  8'h17, 8'h80};
        7'd11: ent = {K_WR,   D_SI,  8'h0F, 8'h00};      // PLLA and PLLB from the crystal
        // PLLA feedback multisynth: a + b/c, c = 2^19 (AN619 section 3.2)
        7'd12: ent = {K_WR,   D_SI,  8'h1A, 8'h00};      // P3[15:8]
        7'd13: ent = {K_WR,   D_SI,  8'h1B, 8'h00};      // P3[7:0]
        7'd14: ent = {K_WR,   D_SI,  8'h1C, 8'h00};      // P1[17:16]
        7'd15: ent = {K_WR,   D_SI,  8'h1D, 8'h0F};      // P1[15:8]
        7'd16: ent = {K_WR,   D_SI,  8'h1E, a35, b[18:12]};   // P1[7:0]
        7'd17: ent = {K_WR,   D_SI,  8'h1F, 4'h8, 1'b0, b[11:9]};   // P3[19:16], P2[19:16]
        7'd18: ent = {K_WR,   D_SI,  8'h20, b[8:1]};     // P2[15:8]
        7'd19: ent = {K_WR,   D_SI,  8'h21, b[0], 7'h00};     // P2[7:0]
        // PLLB feedback multisynth for the audio clock: 25 MHz * (35 + 1217/3125)
        // = 884.736 MHz.  P1 = 128*35 + floor(128*1217/3125) - 512 = 4017 = 0x00FB1,
        // P2 = 128*1217 - 3125*49 = 2651 = 0x00A5B, P3 = 3125 = 0x00C35
        // (AN619 section 3.2, registers 34-41)
        7'd20: ent = {K_WR,   D_SI,  8'h22, 8'h0C};      // P3[15:8]
        7'd21: ent = {K_WR,   D_SI,  8'h23, 8'h35};      // P3[7:0]
        7'd22: ent = {K_WR,   D_SI,  8'h24, 8'h00};      // P1[17:16]
        7'd23: ent = {K_WR,   D_SI,  8'h25, 8'h0F};      // P1[15:8]
        7'd24: ent = {K_WR,   D_SI,  8'h26, 8'hB1};      // P1[7:0]
        7'd25: ent = {K_WR,   D_SI,  8'h27, 8'h00};      // P3[19:16], P2[19:16]
        7'd26: ent = {K_WR,   D_SI,  8'h28, 8'h0A};      // P2[15:8]
        7'd27: ent = {K_WR,   D_SI,  8'h29, 8'h5B};      // P2[7:0]
        // Multisynth 0: even integer divider, P3 = 1, P2 = 0
        7'd28: ent = {K_WR,   D_SI,  8'h2A, 8'h00};
        7'd29: ent = {K_WR,   D_SI,  8'h2B, 8'h01};
        7'd30: ent = {K_WR,   D_SI,  8'h2C, 8'h00};      // R0 /1, no DIVBY4, P1[17:16]
        7'd31: ent = {K_WR,   D_SI,  8'h2D, ms_p1};      // P1[15:8]
        7'd32: ent = {K_WR,   D_SI,  8'h2E, 8'h00};      // P1[7:0]
        7'd33: ent = {K_WR,   D_SI,  8'h2F, 8'h00};
        7'd34: ent = {K_WR,   D_SI,  8'h30, 8'h00};
        7'd35: ent = {K_WR,   D_SI,  8'h31, 8'h00};
        // Multisynth 1: integer divider 72, P1 = 128*72 - 512 = 8704 = 0x02200, P3 = 1,
        // P2 = 0, R1 = 1: 884.736 MHz / 72 = 12.288 MHz (AN619 section 4.1.2, registers 50-57)
        7'd36: ent = {K_WR,   D_SI,  8'h32, 8'h00};      // P3[15:8]
        7'd37: ent = {K_WR,   D_SI,  8'h33, 8'h01};      // P3[7:0]
        7'd38: ent = {K_WR,   D_SI,  8'h34, 8'h00};      // R1 /1, no DIVBY4, P1[17:16]
        7'd39: ent = {K_WR,   D_SI,  8'h35, 8'h22};      // P1[15:8]
        7'd40: ent = {K_WR,   D_SI,  8'h36, 8'h00};      // P1[7:0]
        7'd41: ent = {K_WR,   D_SI,  8'h37, 8'h00};
        7'd42: ent = {K_WR,   D_SI,  8'h38, 8'h00};
        7'd43: ent = {K_WR,   D_SI,  8'h39, 8'h00};
        7'd44: ent = {K_WR,   D_SI,  8'h10, 8'h4F};      // CLK0: on, integer MS0, PLLA, 8 mA
        // CLK1: powered down (0x80), or on, integer MS1, PLLB, not inverted, MS1, 8 mA (0x6F)
        7'd45: ent = {K_WR,   D_SI,  8'h11, audio ? 8'h6F : 8'h80};
        7'd46: ent = {K_WR,   D_SI,  8'h95, 8'h00};      // 149: spread spectrum off
        7'd47: ent = {K_WR,   D_SI,  8'hB7, XTAL_CL, 6'b010010};   // 183: crystal load
        7'd48: ent = {K_WR,   D_SI,  8'hBB, 8'hD0};      // 187: fanout bits
        7'd49: ent = {K_WR,   D_SI,  8'hB1, 8'hAC};      // 177: PLLA and PLLB soft reset
        // SYS_INIT, LOL_A, LOS_XTAL = 0 (and LOL_B = 0 when CLK1 is in use)
        7'd50: ent = {K_POLL, D_SI,  8'h00, audio ? 8'hE8 : 8'hA8};
        7'd51: ent = {K_WR,   D_SI,  8'h03, audio ? 8'hFC : 8'hFE};   // enable CLK0 (and CLK1)
        7'd52: ent = {K_CLKW, D_SI,  8'h00, 8'h00};
        // ADV7513
        7'd53: ent = {K_WR,   D_ADV, 8'h41, 8'h50};      // power down (entry after HPD loss)
        7'd54: ent = {K_HPDW, D_ADV, 8'h42, 8'h40};
        7'd55: ent = {K_WR,   D_ADV, 8'h41, 8'h10};      // power up
        7'd56: ent = {K_WR,   D_ADV, 8'h98, 8'h03};
        7'd57: ent = {K_WR,   D_ADV, 8'h9A, 8'hE0};
        7'd58: ent = {K_WR,   D_ADV, 8'h9C, 8'h30};
        7'd59: ent = {K_WR,   D_ADV, 8'h9D, 8'h61};
        7'd60: ent = {K_WR,   D_ADV, 8'hA2, 8'hA4};
        7'd61: ent = {K_WR,   D_ADV, 8'hA3, 8'hA4};
        7'd62: ent = {K_WR,   D_ADV, 8'hE0, 8'hD0};
        7'd63: ent = {K_WR,   D_ADV, 8'hF9, 8'h00};
        7'd64: ent = {K_WR,   D_ADV, 8'h15, 8'h20};      // 24-bit RGB, separate syncs; 48 kHz
        7'd65: ent = {K_WR,   D_ADV, 8'h16, 8'h30};      // 4:4:4 out, 8 bit
        7'd66: ent = {K_WR,   D_ADV, 8'h17, 6'b000000, a169, 1'b0};
        7'd67: ent = {K_WR,   D_ADV, 8'h18, 8'h46};      // CSC off
        7'd68: ent = {K_WR,   D_ADV, 8'h3B, 8'hC0};      // manual VIC
        7'd69: ent = {K_WR,   D_ADV, 8'h3C, 2'b00, vic};
        7'd70: ent = {K_WR,   D_ADV, 8'h55, 8'h02};      // RGB, underscan
        7'd71: ent = {K_WR,   D_ADV, 8'h56, 2'b00, (a169 ? 2'b10 : 2'b01), 4'h0};
        7'd72: ent = {K_WR,   D_ADV, 8'h57, 8'h08};      // full-range RGB
        7'd73: ent = {K_WR,   D_ADV, 8'hAF, dvi ? 8'h14 : 8'h16};   // DVI (reset value) / HDMI mode
        7'd74: ent = {K_WR,   D_ADV, 8'h01, 8'h00};      // N = 6144
        7'd75: ent = {K_WR,   D_ADV, 8'h02, 8'h18};
        7'd76: ent = {K_WR,   D_ADV, 8'h03, 8'h00};
        7'd77: ent = {K_WR,   D_ADV, 8'h0A, 8'h01};      // I2S, auto CTS
        7'd78: ent = {K_WR,   D_ADV, 8'h0B, 8'h0E};      // internal MCLK
        7'd79: ent = {K_WR,   D_ADV, 8'h0C, 8'hBC};      // I2S inputs on, rate from register
        7'd80: ent = {K_WR,   D_ADV, 8'h14, 8'h02};      // 16-bit words
        7'd81: ent = {K_WR,   D_ADV, 8'h73, 8'h01};      // 2 channels
        7'd82: ent = {K_WR,   D_ADV, 8'hBA, 8'h70};      // input clock delay: no delay (011), rest as reset
        7'd83: ent = {K_RUN,  D_ADV, 8'h42, 8'h40};
        // Trim sub-program: the four PLL numerator registers
        7'd85: ent = {K_WR,   D_SI,  8'h1E, a35, b[18:12]};
        7'd86: ent = {K_WR,   D_SI,  8'h1F, 4'h8, 1'b0, b[11:9]};
        7'd87: ent = {K_WR,   D_SI,  8'h20, b[8:1]};
        7'd88: ent = {K_WR,   D_SI,  8'h21, b[0], 7'h00};
        7'd89: ent = {K_RET,  D_SI,  8'h00, 8'h00};
        default: ent = {K_RET, D_ADV, 8'h00, 8'h00};
        endcase
        kind = ent[19:17];
        dev  = ent[16];
        r    = ent[15:8];
        v    = ent[7:0];
    end
endmodule
