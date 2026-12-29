// cfg_regs - settings written from the Amiga (clk28).
//
// The board only listens to the chip bus, so settings are write-only: the Amiga
// writes words to one otherwise unused chip register (CFG_ADDR, default $1F0)
// and this block picks them out of the bus_snoop stream. Nothing can be read
// back; feedback to the user has to come from the picture.
//
// Protocol, all writes to CFG_ADDR:
//   1. MAGIC ($A1C0)                arms the block for exactly one more write
//   2. {index[7:0], value[7:0]}     writes one byte of the shadow set
// Any other access between the two is ignored (the bus carries DMA slots between
// CPU writes); a write to CFG_ADDR that is not MAGIC while unarmed is ignored.
// Index $FF with value $5A copies the whole shadow set to the live outputs in one
// clock, so multi-byte settings change together. Index $FE with value $A5 puts
// the shadow set back to the reset defaults (still needs a commit).
//
// Byte map (shadow):
//   $00 mode[2:0]
//   $01 {dat_tap[3:0], rga_tap[3:0]}
//   $02 h_start[7:0]     $03 h_start[10:8]
//   $04 h_width[7:0]     $05 h_width[10:8]
//   $06 v_start[7:0]     $07 v_start[9:8]
//   $08 v_rows[7:0]      $09 v_rows[9:8]
//   $0A flags: bit0 field_swap, bit1 force_prog, bit2 wide,
//              bit3 dvi (no HDMI packets, so no sound), bit4 audio_adc (sound
//              from the PCM1808 on the audio header instead of rebuilt Paula),
//              bit5 blank_inv (Lisa BLANK taken as high while blanked; bench only)
//   $0B lock_phase[7:0]  $0C lock_phase[15:8]
//   $0D cap_phase[3:0]   capture clock phase, 22.5 degree (2.2 ns) steps
//
// $1F0 is unassigned in the AGA register map (DIWHIGH $1E4 and FMODE $1FC are
// the nearest used ones). Idle bus slots show $1FE, so they cannot alias it.
module cfg_regs #(
    parameter [8:0]  CFG_ADDR    = 9'h1F0,
    parameter [15:0] MAGIC       = 16'hA1C0,
    parameter [2:0]  D_MODE      = 3'd0,
    parameter [3:0]  D_RGA_TAP   = 4'd0,
    parameter [3:0]  D_DAT_TAP   = 4'd4,
    parameter [10:0] D_H_START   = 11'd360,
    parameter [10:0] D_H_WIDTH   = 11'd1440,
    parameter [9:0]  D_V_START   = 10'd26,
    parameter [9:0]  D_V_ROWS    = 10'd286,
    parameter [15:0] D_LOCK_PHASE = 16'd0,
    parameter [3:0]  D_CAP_PHASE = 4'd15
) (
    input  wire        clk,
    input  wire        rst,
    input  wire        reg_stb,
    input  wire [8:0]  reg_addr,
    input  wire [15:0] reg_data,

    output reg  [2:0]  mode,
    output reg  [3:0]  cfg_rga_tap,
    output reg  [3:0]  cfg_dat_tap,
    output reg  [10:0] cfg_h_start,
    output reg  [10:0] cfg_h_width,
    output reg  [9:0]  cfg_v_start,
    output reg  [9:0]  cfg_v_rows,
    output reg         cfg_field_swap,
    output reg         cfg_force_prog,
    output reg         cfg_wide,
    output reg         cfg_dvi,
    output reg         cfg_audio_adc,
    output reg         cfg_blank_inv,
    output reg  [15:0] cfg_lock_phase,
    output reg  [3:0]  cfg_cap_phase,
    output reg         commit_stb       // one clock, on every commit
);
    reg        armed;
    reg [2:0]  s_mode;
    reg [3:0]  s_rga_tap, s_dat_tap;
    reg [10:0] s_h_start, s_h_width;
    reg [9:0]  s_v_start, s_v_rows;
    reg [5:0]  s_flags;
    reg [15:0] s_lock_phase;
    reg [3:0]  s_cap_phase;

    wire       hit = reg_stb && reg_addr == CFG_ADDR;
    wire [7:0] idx = reg_data[15:8];
    wire [7:0] val = reg_data[7:0];

    always @(posedge clk) begin
        commit_stb <= 1'b0;
        if (rst) begin
            armed <= 1'b0;
            s_mode <= D_MODE; s_rga_tap <= D_RGA_TAP; s_dat_tap <= D_DAT_TAP;
            s_h_start <= D_H_START; s_h_width <= D_H_WIDTH;
            s_v_start <= D_V_START; s_v_rows <= D_V_ROWS;
            s_flags <= 6'b000000; s_lock_phase <= D_LOCK_PHASE; s_cap_phase <= D_CAP_PHASE;
            cfg_cap_phase <= D_CAP_PHASE;
            mode <= D_MODE; cfg_rga_tap <= D_RGA_TAP; cfg_dat_tap <= D_DAT_TAP;
            cfg_h_start <= D_H_START; cfg_h_width <= D_H_WIDTH;
            cfg_v_start <= D_V_START; cfg_v_rows <= D_V_ROWS;
            cfg_field_swap <= 1'b0; cfg_force_prog <= 1'b0; cfg_wide <= 1'b0;
            cfg_dvi <= 1'b0; cfg_audio_adc <= 1'b0; cfg_blank_inv <= 1'b0;
            cfg_lock_phase <= D_LOCK_PHASE;
        end else if (hit && !armed) begin
            armed <= (reg_data == MAGIC);
        end else if (hit) begin
            armed <= 1'b0;
            case (idx)
                8'h00: s_mode <= val[2:0];
                8'h01: begin s_rga_tap <= val[3:0]; s_dat_tap <= val[7:4]; end
                8'h02: s_h_start[7:0]  <= val;
                8'h03: s_h_start[10:8] <= val[2:0];
                8'h04: s_h_width[7:0]  <= val;
                8'h05: s_h_width[10:8] <= val[2:0];
                8'h06: s_v_start[7:0]  <= val;
                8'h07: s_v_start[9:8]  <= val[1:0];
                8'h08: s_v_rows[7:0]   <= val;
                8'h09: s_v_rows[9:8]   <= val[1:0];
                8'h0A: s_flags         <= val[5:0];
                8'h0B: s_lock_phase[7:0]  <= val;
                8'h0C: s_lock_phase[15:8] <= val;
                8'h0D: s_cap_phase        <= val[3:0];
                8'hFE: if (val == 8'hA5) begin
                    s_mode <= D_MODE; s_rga_tap <= D_RGA_TAP; s_dat_tap <= D_DAT_TAP;
                    s_h_start <= D_H_START; s_h_width <= D_H_WIDTH;
                    s_v_start <= D_V_START; s_v_rows <= D_V_ROWS;
                    s_flags <= 6'b000000; s_lock_phase <= D_LOCK_PHASE; s_cap_phase <= D_CAP_PHASE;
                end
                8'hFF: if (val == 8'h5A) begin
                    mode <= s_mode; cfg_rga_tap <= s_rga_tap; cfg_dat_tap <= s_dat_tap;
                    cfg_h_start <= s_h_start; cfg_h_width <= s_h_width;
                    cfg_v_start <= s_v_start; cfg_v_rows <= s_v_rows;
                    cfg_field_swap <= s_flags[0]; cfg_force_prog <= s_flags[1];
                    cfg_wide <= s_flags[2]; cfg_lock_phase <= s_lock_phase;
                    cfg_dvi <= s_flags[3]; cfg_audio_adc <= s_flags[4];
                    cfg_blank_inv <= s_flags[5];
                    cfg_cap_phase <= s_cap_phase;
                    commit_stb <= 1'b1;
                end
                default: ;
            endcase
        end
    end
endmodule
