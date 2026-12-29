`timescale 1ns/1ps
// tb_i2c - the I2C engine (ctrl_i2c) against the generic slave model and the bus
// legality monitor, at the real timing (DIV = 71 at 28.375 MHz).
//
//   write and read transactions, two slaves on one bus, 300 random transactions
//   NACK of the address, the register byte and the data byte; absent device
//   clock stretching (legal and longer than the watchdog)
//   a slave left holding SDA low, cleared by the bus-clear operation
//   bus timing: SCL period inside bytes <= 100 kHz, all standard-mode times
module tb_i2c;
    `include "tb_ctrl.vh"

    reg clk = 1'b0;
    always #17.6211 clk = ~clk;
    reg rst = 1'b1;

    tri1 scl, sda;
    wire scl_oe, sda_oe;
    assign scl = scl_oe ? 1'b0 : 1'bz;
    assign sda = sda_oe ? 1'b0 : 1'bz;

    reg        go = 1'b0;
    reg [1:0]  op = 2'd0;
    reg [6:0]  dev = 7'h39;
    reg [7:0]  reg_a = 8'h00, wdata = 8'h00;
    wire       busy, done, nack;
    wire [7:0] rdata;

    ctrl_i2c #(.DIV(71), .STRETCH_MAX(100000)) dut (
        .clk(clk), .rst(rst), .scl_oe(scl_oe), .sda_oe(sda_oe), .scl_i(scl), .sda_i(sda),
        .go(go), .op(op), .dev(dev), .reg_a(reg_a), .wdata(wdata),
        .busy(busy), .done(done), .nack(nack), .rdata(rdata)
    );

    i2c_slave #(.ADDR(7'h39)) sa (.scl(scl), .sda(sda));
    i2c_slave #(.ADDR(7'h60)) sb (.scl(scl), .sda(sda));
    i2c_mon   #(.SCALE(1.0), .NAME("tb_i2c bus")) mon (.scl(scl), .sda(sda));

    reg        r_nack;
    reg [7:0]  r_data;

    task xact;
        input [1:0] o;
        input [6:0] d;
        input [7:0] r;
        input [7:0] w;
        begin
            @(posedge clk);
            op <= o; dev <= d; reg_a <= r; wdata <= w; go <= 1'b1;
            @(posedge clk);
            go <= 1'b0;
            while (!done) @(posedge clk);
            r_nack = nack; r_data = rdata;
            @(posedge clk);
        end
    endtask

    integer i, seed, nxt;
    reg [7:0] rr, vv;
    reg [6:0] dd;
    real t0, t1;
    integer n_before;

    initial begin
        #(2000000000.0);
        $display("FAIL tb_i2c: watchdog");
        $finish;
    end

    initial begin
        seed = 12345;
        repeat (10) @(posedge clk);
        rst = 1'b0;
        #(20000.0);

        // ---- basic write / read
        xact(2'd0, 7'h39, 8'h41, 8'h5A);
        check(!r_nack, "write acked");
        check(sa.mem[8'h41] === 8'h5A, "write lands in the register file");
        check(sa.n_log === 1 && sa.log_reg[0] === 8'h41 && sa.log_val[0] === 8'h5A, "write log entry");
        xact(2'd1, 7'h39, 8'h41, 8'h00);
        check(!r_nack, "read acked");
        check(r_data === 8'h5A, "read returns the register");
        xact(2'd0, 7'h60, 8'hB7, 8'hD2);
        check(sb.mem[8'hB7] === 8'hD2 && sa.mem[8'hB7] === 8'h00, "second slave addressed alone");
        xact(2'd1, 7'h60, 8'hB7, 8'h00);
        check(r_data === 8'hD2, "second slave read");
        sa.mem[8'h42] = 8'hD0;
        xact(2'd1, 7'h39, 8'h42, 8'h00);
        check(r_data === 8'hD0, "read of a status register");
        // extreme values
        xact(2'd0, 7'h39, 8'hFF, 8'hFF);
        xact(2'd1, 7'h39, 8'hFF, 8'h00);
        check(r_data === 8'hFF && sa.mem[8'hFF] === 8'hFF, "0xFF register, 0xFF data");
        xact(2'd0, 7'h39, 8'h00, 8'h00);
        xact(2'd1, 7'h39, 8'h00, 8'h00);
        check(r_data === 8'h00, "register 0, data 0");
        check(sa.n_mack === 0 && sb.n_mack === 0, "the master NACKs the byte it reads (never asks for a second one)");

        // ---- random
        for (i = 0; i < 300; i = i + 1) begin
            nxt = $random(seed);
            rr = nxt[7:0]; vv = nxt[15:8]; dd = nxt[16] ? 7'h39 : 7'h60;
            xact(2'd0, dd, rr, vv);
            if (r_nack) check(1'b0, "random write NACK");
            if (nxt[17]) begin
                xact(2'd1, dd, rr, 8'h00);
                if (r_nack || r_data !== vv) check(1'b0, "random read-back");
                else check(1'b1, "random read-back");
            end
        end
        check(1'b1, "300 random transactions done");

        // ---- NACKs
        n_before = sa.n_log;
        sa.nack_addr = 1;
        xact(2'd0, 7'h39, 8'h10, 8'h11);
        check(r_nack, "address NACK reported");
        check(sa.n_log === n_before, "nothing written after an address NACK");
        xact(2'd0, 7'h39, 8'h10, 8'h11);
        check(!r_nack && sa.mem[8'h10] === 8'h11, "next transaction fine after a NACK");
        sa.nack_reg = 1;
        xact(2'd0, 7'h39, 8'h12, 8'h13);
        check(r_nack, "register-byte NACK reported");
        check(sa.mem[8'h12] !== 8'h13, "no write after register NACK");
        sa.nack_data = 1;
        xact(2'd0, 7'h39, 8'h14, 8'h15);
        check(r_nack, "data-byte NACK reported");
        check(sa.mem[8'h14] !== 8'h15, "data byte not stored");
        sa.nack_addr = 1;
        xact(2'd1, 7'h39, 8'h41, 8'h00);
        check(r_nack, "NACK on read address");
        sa.absent = 1'b1;
        xact(2'd0, 7'h39, 8'h20, 8'h21);
        check(r_nack, "absent device NACKs");
        xact(2'd1, 7'h39, 8'h20, 8'h00);
        check(r_nack, "absent device NACKs a read");
        sa.absent = 1'b0;
        xact(2'd0, 7'h39, 8'h20, 8'h21);
        check(!r_nack && sa.mem[8'h20] === 8'h21, "device back");
        check(scl === 1'b1 && sda === 1'b1, "bus idle high after the NACKs");

        // ---- timing, before anything is stretched
        mon.report;
        check(mon.errors === 0, "no bus-timing or protocol violations so far");
        check(mon.per_min >= 10000.0, "SCL period inside bytes is at least 10 us (<= 100 kHz)");
        check(mon.per_max < 11000.0, "SCL period inside bytes no more than 11 us");
        $display("SCL period measured: min %0.0f ns, max %0.0f ns", mon.per_min, mon.per_max);

        // ---- clock stretching: legal
        sa.stretch_ns = 30000.0;
        t0 = $realtime;
        xact(2'd0, 7'h39, 8'h30, 8'h31);
        t1 = $realtime;
        check(!r_nack && sa.mem[8'h30] === 8'h31, "write through 30 us stretches");
        check((t1 - t0) > 3.0 * 30000.0, "the stretches were really waited for");
        xact(2'd1, 7'h39, 8'h30, 8'h00);
        check(!r_nack && r_data === 8'h31, "read through stretches");
        sa.stretch_ns = 0.0;

        // ---- stretch longer than the watchdog (100000 clocks = 3.5 ms)
        sa.stretch_ns = 8000000.0;
        xact(2'd0, 7'h39, 8'h32, 8'h33);
        check(r_nack, "stretch beyond the watchdog gives NACK");
        check(scl_oe === 1'b0 && sda_oe === 1'b0, "lines released after the watchdog");
        sa.stretch_ns = 0.0;
        #(9000000.0);
        xact(2'd0, 7'h39, 8'h34, 8'h35);
        check(!r_nack && sa.mem[8'h34] === 8'h35, "works again after a stretch timeout");

        // ---- slave stuck holding SDA
        sa.stuck_req = 1'b1;
        xact(2'd0, 7'h39, 8'h40, 8'h41);
        check(sa.stuck === 1'b1 || r_nack, "slave got stuck during the byte");
        xact(2'd2, 7'h39, 8'h00, 8'h00);
        check(sa.stuck === 1'b0, "bus clear released the slave");
        check(sda === 1'b1 && scl === 1'b1, "bus idle after the bus clear");
        xact(2'd0, 7'h39, 8'h40, 8'h41);
        check(!r_nack && sa.mem[8'h40] === 8'h41, "transaction works after the bus clear");
        xact(2'd2, 7'h39, 8'h00, 8'h00);
        check(1'b1, "bus clear on a free bus");
        xact(2'd0, 7'h39, 8'h42, 8'h43);
        check(!r_nack && sa.mem[8'h42] === 8'h43, "write after bus clear on a free bus");

        check(mon.errors === 0, "no bus-timing or protocol violations (whole run)");
        finish_tb("tb_i2c");
    end
endmodule
