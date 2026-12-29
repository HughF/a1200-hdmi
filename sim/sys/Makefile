# System simulation of sys_top (settings + control + picture path). One run at a time.
RTL := $(wildcard ../../rtl/*/*.v)
MODELS := ../video/sdram_model.v ../ctrl/si5351_model.v ../ctrl/adv7513_model.v ../ctrl/i2c_slave.v
BUILD := build
.PHONY: test clean
test:
	@mkdir -p $(BUILD)
	iverilog -g2005 -o $(BUILD)/tb_sys_top.vvp tb_sys_top.v $(MODELS) $(RTL)
	nice -n 19 vvp -n $(BUILD)/tb_sys_top.vvp > $(BUILD)/run.log 2>&1; grep -E "PASS|FAIL|frame|ready|slots" $(BUILD)/run.log
	@grep -q "PASS tb_sys_top" $(BUILD)/run.log && ! grep -q FAIL $(BUILD)/run.log
clean:
	rm -rf $(BUILD)
