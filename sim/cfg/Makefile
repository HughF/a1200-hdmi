test:
	@mkdir -p build
	iverilog -g2005 -Wall -o build/tb_cfg_regs tb_cfg_regs.v ../../rtl/cfg/cfg_regs.v
	@vvp -n build/tb_cfg_regs | tee build/tb_cfg_regs.log
	@! grep -q FAIL build/tb_cfg_regs.log
	@which verilator >/dev/null 2>&1 && verilator --lint-only -Wall ../../rtl/cfg/cfg_regs.v || true
.PHONY: test
