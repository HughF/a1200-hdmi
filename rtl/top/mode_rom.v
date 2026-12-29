// mode_rom - fixed output-mode settings for video_out, selected by `mode`.
// Stand-in for the control block until settings come from the Amiga / EDID.
//
// Timings are CEA-861. Scaling assumes a 1440-pixel capture and 576 (PAL) or
// 480 (NTSC) frame-store lines.
//
//   mode  format      source   scaling
//   0     720x576p50  PAL      2:1 horizontal decimation, lines 1:1 (pure line double)
//   1     720x480p60  NTSC     same
//   2     1280x720p50 PAL      1.125 : 1 horizontal, 0.8 lines per output line
//   3     1280x720p60 NTSC     1.125 : 1 horizontal, 0.667 lines per output line
//   4     1920x1080p50 PAL     1:1 horizontal in a 1440 window, each line shown twice,
//                              540 of the 576 lines visible (18 cropped top and bottom)
//   5     1920x1080p60 NTSC    1:1 horizontal in a 1440 window, each line shown twice,
//                              960 output lines centred
module mode_rom (
    input  wire [2:0]  mode,
    output reg  [11:0] h_active, h_fp, h_sync, h_bp,
    output reg  [11:0] v_active, v_fp, v_sync, v_bp,
    output reg         hs_pol, vs_pol,
    output reg  [11:0] win_x, win_y, win_w, win_h,
    output reg  [10:0] src_x,
    output reg  [9:0]  src_line,
    output reg  [15:0] h_step, v_step      // unsigned 4.12
);
    always @* begin
        src_x = 11'd0;
        src_line = 10'd0;
        win_x = 12'd0;
        win_y = 12'd0;
        case (mode)
        3'd1: begin // 720x480p60
            h_active = 12'd720;  h_fp = 12'd16;  h_sync = 12'd62; h_bp = 12'd60;
            v_active = 12'd480;  v_fp = 12'd9;   v_sync = 12'd6;  v_bp = 12'd30;
            hs_pol = 1'b0; vs_pol = 1'b0;
            win_w = 12'd720; win_h = 12'd480;
            h_step = 16'h2000; v_step = 16'h1000;
        end
        3'd2: begin // 1280x720p50
            h_active = 12'd1280; h_fp = 12'd440; h_sync = 12'd40; h_bp = 12'd220;
            v_active = 12'd720;  v_fp = 12'd5;   v_sync = 12'd5;  v_bp = 12'd20;
            hs_pol = 1'b1; vs_pol = 1'b1;
            win_w = 12'd1280; win_h = 12'd720;
            h_step = 16'h1200; v_step = 16'h0CCD;
        end
        3'd3: begin // 1280x720p60
            h_active = 12'd1280; h_fp = 12'd110; h_sync = 12'd40; h_bp = 12'd220;
            v_active = 12'd720;  v_fp = 12'd5;   v_sync = 12'd5;  v_bp = 12'd20;
            hs_pol = 1'b1; vs_pol = 1'b1;
            win_w = 12'd1280; win_h = 12'd720;
            h_step = 16'h1200; v_step = 16'h0AAB;
        end
        3'd4: begin // 1920x1080p50
            h_active = 12'd1920; h_fp = 12'd528; h_sync = 12'd44; h_bp = 12'd148;
            v_active = 12'd1080; v_fp = 12'd4;   v_sync = 12'd5;  v_bp = 12'd36;
            hs_pol = 1'b1; vs_pol = 1'b1;
            win_x = 12'd240; win_w = 12'd1440; win_h = 12'd1080;
            src_line = 10'd18;
            h_step = 16'h1000; v_step = 16'h0800;
        end
        3'd5: begin // 1920x1080p60
            h_active = 12'd1920; h_fp = 12'd88;  h_sync = 12'd44; h_bp = 12'd148;
            v_active = 12'd1080; v_fp = 12'd4;   v_sync = 12'd5;  v_bp = 12'd36;
            hs_pol = 1'b1; vs_pol = 1'b1;
            win_x = 12'd240; win_y = 12'd60; win_w = 12'd1440; win_h = 12'd960;
            h_step = 16'h1000; v_step = 16'h0800;
        end
        default: begin // 720x576p50
            h_active = 12'd720;  h_fp = 12'd12;  h_sync = 12'd64; h_bp = 12'd68;
            v_active = 12'd576;  v_fp = 12'd5;   v_sync = 12'd5;  v_bp = 12'd39;
            hs_pol = 1'b0; vs_pol = 1'b0;
            win_w = 12'd720; win_h = 12'd576;
            h_step = 16'h2000; v_step = 16'h1000;
        end
        endcase
    end
endmodule
