`timescale 1ns/1ps
// ctrl_i2c - I2C master, open drain, one register transaction at a time.
//
// scl_oe / sda_oe = 1 pulls the line low; 0 releases it (external pull-up).
// scl_i / sda_i are the pin levels; they are synchronised here.
//
// One transaction (start `go` for one clock while busy is low):
//   op 0  write:  S, dev+W, reg, data, P
//   op 1  read :  S, dev+W, reg, Sr, dev+R, data (NACKed by the master), P
//   op 2  bus clear: nine SCL pulses with SDA released, then P.  Frees a slave
//         that was left holding SDA low in the middle of a byte.
// `done` is one clock wide.  `nack` (valid with done) is 1 if a slave did not
// acknowledge, or if a slave held SCL low for longer than STRETCH_MAX clocks
// (the transaction is then abandoned and both lines are released).
//
// Timing.  A bit is four phases of DIV clocks.  SCL is low for the first two
// phases and high for the last two, so with DIV = 71 at 28.375 MHz one bit is
// about 10.2 us (98 kHz) including a few clocks of overhead, which is inside
// the 100 kHz standard-mode limit.  START and STOP take six phases so that
// tSU;STA, tHD;STA, tSU;STO (4.7 / 4.0 / 4.0 us) are met with the same DIV.
// SDA changes only while SCL is low, except for START and STOP.
//
// Clock stretching: whenever the master has released SCL it waits for the
// synchronised SCL input to be high before it counts the phase.

module ctrl_i2c #(
    parameter DIV         = 71,        // clk cycles per quarter bit (>= 4)
    parameter STRETCH_MAX = 567500     // clk cycles; 20 ms at 28.375 MHz (< 2^24)
) (
    input  wire       clk,
    input  wire       rst,

    output reg        scl_oe,
    output reg        sda_oe,
    input  wire       scl_i,
    input  wire       sda_i,

    input  wire       go,
    input  wire [1:0] op,
    input  wire [6:0] dev,
    input  wire [7:0] reg_a,
    input  wire [7:0] wdata,

    output wire       busy,
    output reg        done,
    output reg        nack,
    output reg  [7:0] rdata
);
    // ---------------------------------------------------------------- pin sync
    wire [1:0] bus_s;
    sync2 #(.W(2)) u_sync (.clk(clk), .d({scl_i, sda_i}), .q(bus_s));
    wire scl_s = bus_s[1];
    wire sda_s = bus_s[0];

    // ---------------------------------------------------------------- symbols
    localparam [1:0] Y_NONE = 2'd0, Y_START = 2'd1, Y_BIT = 2'd2, Y_STOP = 2'd3;

    reg [1:0]  sym;
    reg [2:0]  ph;
    reg        sbit;
    reg [7:0]  div;
    reg [23:0] swd;

    reg        sym_go;
    reg [1:0]  sym_req;
    reg        sym_bit;
    reg        sym_done;
    reg        sym_abort;
    reg        rbit;

    wire stall   = (sym != Y_NONE) & ~scl_oe & ~scl_s;
    wire last_ph = (sym == Y_BIT) ? (ph == 3'd3) : (ph == 3'd5);
    wire at_end  = (div == DIV - 1);
    wire [2:0] ph_n = ph + 3'd1;

    always @(posedge clk) begin
        sym_done  <= 1'b0;
        sym_abort <= 1'b0;
        if (rst) begin
            sym    <= Y_NONE;
            ph     <= 3'd0;
            div    <= 8'd0;
            swd    <= 24'd0;
            scl_oe <= 1'b0;
            sda_oe <= 1'b0;
            sbit   <= 1'b1;
            rbit   <= 1'b1;
        end else if (sym == Y_NONE) begin
            if (sym_go) begin
                sym    <= sym_req;
                sbit   <= sym_bit;
                ph     <= 3'd0;
                div    <= 8'd0;
                swd    <= 24'd0;
                scl_oe <= 1'b1;                     // phase 0: SCL low
            end
        end else if (stall) begin
            swd <= swd + 24'd1;
            if (swd >= STRETCH_MAX) begin           // slave holds SCL low: give up
                scl_oe    <= 1'b0;
                sda_oe    <= 1'b0;
                sym       <= Y_NONE;
                sym_abort <= 1'b1;
            end
        end else begin
            swd <= 24'd0;
            if (!at_end) begin
                div <= div + 8'd1;
            end else begin
                div <= 8'd0;
                if (last_ph) begin
                    if (sym == Y_BIT) rbit <= sda_s;   // sampled at the end of the SCL-high time
                    sym      <= Y_NONE;
                    sym_done <= 1'b1;
                end else begin
                    ph <= ph_n;
                    case (sym)
                    Y_START: case (ph_n)               // SCL low, SDA released, SCL up, SDA down
                             3'd1: sda_oe <= 1'b0;
                             3'd2: scl_oe <= 1'b0;
                             3'd4: sda_oe <= 1'b1;
                             default: ;
                             endcase
                    Y_BIT:   case (ph_n)               // SCL low, SDA set, SCL up, hold
                             3'd1: sda_oe <= ~sbit;
                             3'd2: scl_oe <= 1'b0;
                             default: ;
                             endcase
                    Y_STOP:  case (ph_n)               // SDA low, SCL up, SDA up
                             3'd1: sda_oe <= 1'b1;
                             3'd2: scl_oe <= 1'b0;
                             3'd4: sda_oe <= 1'b0;
                             default: ;
                             endcase
                    default: ;
                    endcase
                end
            end
        end
    end

    // ---------------------------------------------------------------- transaction
    localparam [2:0] K_START = 3'd0, K_TX = 3'd1, K_RX = 3'd2, K_STOP = 3'd3,
                     K_CLR = 3'd4, K_END = 3'd5;
    localparam [1:0] S_IDLE = 2'd0, S_ISSUE = 2'd1, S_WAIT = 2'd2;

    reg [1:0] st;
    reg [1:0] op_r;
    reg [6:0] dev_r;
    reg [7:0] reg_r;
    reg [7:0] wd_r;
    reg [2:0] pc;
    reg [3:0] nb;
    reg [7:0] sh;
    reg       nack_r;

    assign busy = (st != S_IDLE);

    reg [2:0] kind;
    always @* begin
        case (op_r)
        2'd0:    case (pc)
                 3'd0: kind = K_START;
                 3'd1, 3'd2, 3'd3: kind = K_TX;
                 3'd4: kind = K_STOP;
                 default: kind = K_END;
                 endcase
        2'd1:    case (pc)
                 3'd0, 3'd3: kind = K_START;
                 3'd1, 3'd2, 3'd4: kind = K_TX;
                 3'd5: kind = K_RX;
                 3'd6: kind = K_STOP;
                 default: kind = K_END;
                 endcase
        default: case (pc)
                 3'd0: kind = K_CLR;
                 3'd1: kind = K_STOP;
                 default: kind = K_END;
                 endcase
        endcase
    end

    wire [2:0] pc_inc  = pc + 3'd1;
    wire [2:0] pc_stop = (op_r == 2'd0) ? 3'd4 : 3'd6;

    // the byte to send at step p
    function [7:0] byte_at;
        input [1:0] o;
        input [2:0] p;
        begin
            byte_at = 8'h00;
            if (o == 2'd0) begin
                case (p)
                3'd1: byte_at = {dev_r, 1'b0};
                3'd2: byte_at = reg_r;
                3'd3: byte_at = wd_r;
                default: ;
                endcase
            end else begin
                case (p)
                3'd1: byte_at = {dev_r, 1'b0};
                3'd2: byte_at = reg_r;
                3'd4: byte_at = {dev_r, 1'b1};
                default: ;
                endcase
            end
        end
    endfunction

    always @(posedge clk) begin
        sym_go <= 1'b0;
        done   <= 1'b0;
        if (rst) begin
            st     <= S_IDLE;
            nack   <= 1'b0;
            nack_r <= 1'b0;
            rdata  <= 8'h00;
            pc     <= 3'd0;
            nb     <= 4'd0;
            sh     <= 8'h00;
            op_r   <= 2'd0;
            dev_r  <= 7'd0;
            reg_r  <= 8'd0;
            wd_r   <= 8'd0;
            sym_req <= Y_NONE;
            sym_bit <= 1'b1;
        end else begin
            case (st)
            S_IDLE: if (go) begin
                op_r   <= op;
                dev_r  <= dev;
                reg_r  <= reg_a;
                wd_r   <= wdata;
                pc     <= 3'd0;
                nb     <= 4'd0;
                nack_r <= 1'b0;
                st     <= S_ISSUE;
            end

            S_ISSUE: begin
                st <= S_WAIT;
                case (kind)
                K_START: begin sym_go <= 1'b1; sym_req <= Y_START; sym_bit <= 1'b1; end
                K_TX:    begin sym_go <= 1'b1; sym_req <= Y_BIT;   sym_bit <= (nb == 4'd8) ? 1'b1 : sh[7]; end
                K_RX:    begin sym_go <= 1'b1; sym_req <= Y_BIT;   sym_bit <= 1'b1; end
                K_CLR:   begin sym_go <= 1'b1; sym_req <= Y_BIT;   sym_bit <= 1'b1; end
                K_STOP:  begin sym_go <= 1'b1; sym_req <= Y_STOP;  sym_bit <= 1'b1; end
                default: begin                                       // K_END
                    done <= 1'b1;
                    nack <= nack_r;
                    st   <= S_IDLE;
                end
                endcase
            end

            S_WAIT: begin
                if (sym_abort) begin
                    done <= 1'b1;                       // lines already released
                    nack <= 1'b1;
                    st   <= S_IDLE;
                end else if (sym_done) begin
                    st <= S_ISSUE;
                    case (kind)
                    K_START, K_STOP: begin
                        pc <= pc_inc;
                        sh <= byte_at(op_r, pc_inc);
                    end
                    K_TX: begin
                        if (nb == 4'd8) begin           // acknowledge bit
                            nb <= 4'd0;
                            if (rbit) begin             // no ACK: stop the transaction
                                nack_r <= 1'b1;
                                pc     <= pc_stop;
                            end else begin
                                pc <= pc_inc;
                                sh <= byte_at(op_r, pc_inc);
                            end
                        end else begin
                            nb <= nb + 4'd1;
                            sh <= {sh[6:0], 1'b0};
                        end
                    end
                    K_RX: begin
                        if (nb == 4'd8) begin           // master NACK sent
                            nb    <= 4'd0;
                            rdata <= sh;
                            pc    <= pc_inc;
                        end else begin
                            nb <= nb + 4'd1;
                            sh <= {sh[6:0], rbit};
                        end
                    end
                    K_CLR: begin
                        if (nb == 4'd8) begin
                            nb <= 4'd0;
                            pc <= pc_inc;
                        end else begin
                            nb <= nb + 4'd1;
                        end
                    end
                    default: ;
                    endcase
                end
            end

            default: st <= S_IDLE;
            endcase
        end
    end
endmodule
