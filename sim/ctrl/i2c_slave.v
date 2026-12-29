`timescale 1ns/1ps
// i2c_slave - generic I2C slave model: 256-byte register file, one 7-bit
// address, auto-increment, write log in order.
//
// Wire scl and sda as `tri1` nets; this model pulls a line low or releases it.
//
// Controls (set from the testbench, hierarchically):
//   nack_addr    count of upcoming address bytes (own address) to NACK
//   nack_data    count of upcoming write data bytes to NACK
//   nack_reg     count of upcoming register-pointer bytes to NACK
//   stretch_ns   hold SCL low this long after the 8th clock of every byte
//   stuck        1 = holding SDA low in the middle of a byte until it has seen
//                9 more SCL pulses (a slave that lost sync); set stuck_req to
//                make it happen at the next byte instead
//   absent       1 = the device is not there: never answers
// Observables: mem[], the write log (log_reg / log_val / log_t), counters.

module i2c_slave #(
    parameter [6:0] ADDR = 7'h39,
    parameter       LOGN = 32768
) (
    inout wire scl,
    inout wire sda
);
    reg scl_pull, sda_pull;
    initial begin scl_pull = 1'b0; sda_pull = 1'b0; end
    assign scl = scl_pull ? 1'b0 : 1'bz;
    assign sda = sda_pull ? 1'b0 : 1'bz;

    reg [7:0] mem [0:255];
    integer i;
    initial for (i = 0; i < 256; i = i + 1) mem[i] = 8'h00;

    // controls
    integer nack_addr, nack_data, nack_reg;
    real    stretch_ns;
    reg     stuck, stuck_req, absent;
    integer stuck_cnt;
    initial begin
        nack_addr = 0; nack_data = 0; nack_reg = 0; stretch_ns = 0.0;
        stuck = 1'b0; stuck_req = 1'b0; absent = 1'b0; stuck_cnt = 0;
    end

    // log and counters
    reg [7:0] log_reg [0:LOGN-1];
    reg [7:0] log_val [0:LOGN-1];
    real      log_t   [0:LOGN-1];
    integer   n_log;
    integer   n_addr_seen, n_addr_nack, n_data_nack, n_rd, n_start, n_stop, n_mack;
    event     wr_ev;
    reg [7:0] wr_reg, wr_val;
    initial begin
        n_log = 0; n_addr_seen = 0; n_addr_nack = 0; n_data_nack = 0; n_rd = 0; n_mack = 0;
        n_start = 0; n_stop = 0;
    end

    localparam [2:0] ST_IDLE = 3'd0, ST_ADDR = 3'd1, ST_REG = 3'd2, ST_WR = 3'd3, ST_RD = 3'd4;
    reg [2:0] st;
    integer   nbit;
    reg [7:0] sh, tx, ptr;
    reg       rw, mack, acking;
    initial begin st = ST_IDLE; nbit = 0; sh = 8'h00; tx = 8'h00; ptr = 8'h00; rw = 1'b0;
                  mack = 1'b0; acking = 1'b0; end

    // START and repeated START
    always @(negedge sda) if (scl === 1'b1 && !absent) begin
        n_start = n_start + 1;
        st = ST_ADDR; nbit = 0; sh = 8'h00; sda_pull = 1'b0; acking = 1'b0;
    end

    // STOP
    always @(posedge sda) if (scl === 1'b1 && !absent) begin
        if (st != ST_IDLE) n_stop = n_stop + 1;
        st = ST_IDLE; sda_pull = 1'b0; acking = 1'b0; nbit = 0;
        if (stuck) begin stuck = 1'b0; stuck_req = 1'b0; end
    end

    // rising edge of SCL: sample
    always @(posedge scl) if (!absent) begin
        if (stuck) begin
            stuck_cnt = stuck_cnt + 1;
        end else if (st != ST_IDLE) begin
            if (nbit < 8) begin
                if (st != ST_RD) sh = {sh[6:0], (sda === 1'b0) ? 1'b0 : 1'b1};
                nbit = nbit + 1;
            end else if (nbit == 8) begin
                mack = (sda === 1'b0);        // master ACK of a byte we sent
                nbit = nbit + 1;
            end
        end
    end

    // falling edge of SCL: drive
    always @(negedge scl) if (!absent) begin : drv
        if (stuck) begin
            if (stuck_cnt >= 9) begin
                sda_pull = 1'b0; stuck = 1'b0; stuck_req = 1'b0; st = ST_IDLE; nbit = 0;
            end
        end else if (st != ST_IDLE) begin
            if (stuck_req && nbit == 3) begin
                stuck = 1'b1; stuck_cnt = 0; sda_pull = 1'b1;
            end else if (nbit == 8 && !acking) begin
                // byte complete: acknowledge it, or release for the master to ack
                case (st)
                ST_ADDR: begin
                    n_addr_seen = n_addr_seen + 1;
                    if (sh[7:1] == ADDR && nack_addr == 0) begin
                        rw = sh[0]; sda_pull = 1'b1; acking = 1'b1;
                    end else begin
                        if (sh[7:1] == ADDR) begin nack_addr = nack_addr - 1; n_addr_nack = n_addr_nack + 1; end
                        st = ST_IDLE; sda_pull = 1'b0;
                    end
                end
                ST_REG: begin
                    if (nack_reg == 0) begin ptr = sh; sda_pull = 1'b1; acking = 1'b1; end
                    else begin nack_reg = nack_reg - 1; n_data_nack = n_data_nack + 1; st = ST_IDLE; sda_pull = 1'b0; end
                end
                ST_WR: begin
                    if (nack_data == 0) begin
                        mem[ptr] = sh;
                        if (n_log < LOGN) begin log_reg[n_log] = ptr; log_val[n_log] = sh; log_t[n_log] = $realtime; n_log = n_log + 1; end
                        wr_reg = ptr; wr_val = sh;
                        ptr = ptr + 8'd1;
                        sda_pull = 1'b1; acking = 1'b1;
                        -> wr_ev;
                    end else begin
                        nack_data = nack_data - 1; n_data_nack = n_data_nack + 1; st = ST_IDLE; sda_pull = 1'b0;
                    end
                end
                ST_RD: begin
                    sda_pull = 1'b0;                  // release SDA for the master's ACK/NACK
                end
                default: ;
                endcase
                if (stretch_ns > 0.0) begin
                    scl_pull = 1'b1;
                    #(stretch_ns);
                    scl_pull = 1'b0;
                end
            end else if (nbit == 9) begin
                // end of the acknowledge bit
                sda_pull = 1'b0; acking = 1'b0; nbit = 0; sh = 8'h00;
                case (st)
                ST_ADDR: begin
                    if (rw) begin
                        st = ST_RD; tx = mem[ptr]; n_rd = n_rd + 1; sda_pull = ~tx[7];
                    end else st = ST_REG;
                end
                ST_REG: st = ST_WR;
                ST_RD: begin
                    if (mack) begin
                        n_mack = n_mack + 1;           // the master wants another byte
                        ptr = ptr + 8'd1; tx = mem[ptr]; sda_pull = ~tx[7];
                    end else st = ST_IDLE;
                end
                default: ;
                endcase
            end else if (st == ST_RD && nbit >= 1 && nbit <= 7) begin
                sda_pull = ~tx[7 - nbit];
            end
        end
    end
endmodule
