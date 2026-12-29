`timescale 1ns/1fs
// adv7513_model - the register behaviour of an ADV7513 main map that the control
// block depends on (I2C address 0x39 = 0x72 >> 1).
//
//   * registers 0x00..0x93 and 0xAF..0xCC go back to their defaults whenever
//     hot plug (input `hpd`) is low; 0x98..0xAE and 0xCD..0xFF are kept
//     (Programming Guide Rev B Table 74)
//   * 0x42 reads {1, HPD, 0, 1, 0000}: bit 6 is the hot-plug state
//   * 0x41 defaults to 0x50 (powered down)
//   * `irq` is high for IRQ_NS after every change of hpd (the real INT pin
//     polarity is not documented in the guides read, so the control block only
//     uses its edges)
// Checks, counted in `viol` (each prints FAIL):
//   * power-up (0x41[6] = 0) while hot plug is low
//   * any register other than 0x41 written while hot plug is low (the write
//     would be lost in the reset)

module adv7513_model #(
    parameter real IRQ_NS = 2000.0
) (
    inout  wire scl,
    inout  wire sda,
    input  wire hpd,
    output reg  irq
);
    i2c_slave #(.ADDR(7'h39)) u_s (.scl(scl), .sda(sda));

    integer viol;
    integer n_resets;
    integer i;

    task load_defaults;
        input all;
        begin
            for (i = 0; i < 256; i = i + 1) begin
                if (all || i <= 8'h93 || (i >= 8'hAF && i <= 8'hCC)) u_s.mem[i] = 8'h00;
            end
            u_s.mem[8'h0A] = 8'h01;                  // MCLK ratio 256 fs
            u_s.mem[8'h0B] = 8'h0E;
            u_s.mem[8'h0C] = 8'hBC;
            u_s.mem[8'h17] = 8'h00;
            u_s.mem[8'h18] = 8'h46;
            u_s.mem[8'h3B] = 8'h80;
            u_s.mem[8'h41] = 8'h50;
            u_s.mem[8'h44] = 8'h79;
            u_s.mem[8'hAF] = 8'h14;
            if (all) begin
                u_s.mem[8'h98] = 8'h0B; u_s.mem[8'h9A] = 8'h00; u_s.mem[8'h9C] = 8'h5A;
                u_s.mem[8'h9D] = 8'h60; u_s.mem[8'hA2] = 8'h80; u_s.mem[8'hA3] = 8'h80;
                u_s.mem[8'hE0] = 8'h80; u_s.mem[8'hF9] = 8'h7C;
            end
            u_s.mem[8'h42] = 8'h90 | (hpd ? 8'h40 : 8'h00);
        end
    endtask

    initial begin
        viol = 0; n_resets = 0; irq = 1'b0;
        load_defaults(1'b1);
    end

    always @(hpd) begin
        irq = 1'b1;
        if (hpd === 1'b0) begin
            load_defaults(1'b0);
            n_resets = n_resets + 1;
        end
        u_s.mem[8'h42] = 8'h90 | (hpd ? 8'h40 : 8'h00);
        #(IRQ_NS);
        irq = 1'b0;
    end

    always @(u_s.wr_ev) begin
        if (hpd !== 1'b1 && u_s.wr_reg != 8'h41) begin
            viol = viol + 1;
            $display("FAIL adv7513 model at %0t: write to 0x%02h while hot plug is low", $time, u_s.wr_reg);
        end
        if (u_s.wr_reg == 8'h41 && u_s.wr_val[6] == 1'b0 && hpd !== 1'b1) begin
            viol = viol + 1;
            $display("FAIL adv7513 model at %0t: power-up while hot plug is low", $time);
        end
        u_s.mem[8'h42] = 8'h90 | (hpd ? 8'h40 : 8'h00);   // read-only register
    end
endmodule
