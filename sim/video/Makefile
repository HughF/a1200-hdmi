# Simulation of rtl/video and rtl/common with Icarus Verilog.
#   make test      lint + every simulation; exits non-zero if any test prints FAIL
#                  or a simulation does not reach its final "ALL TESTS PASSED" line
#   make mutate    mutation tests: plant bugs one at a time, expect the tests to
#                  fail (slow, see mutate.py)
#
# One thing at a time on a shared machine: every command runs under nice.

IVERILOG ?= $(HOME)/.local/bin/iverilog
VVP      ?= $(HOME)/.local/bin/vvp
IVFLAGS  := -g2005 -Wall
NICE     := nice -n 19

# RTL directory and build directory (mutate.py points these at a mutated copy)
RTL      ?= ../../rtl
BUILD    ?= build
VVPARGS  ?=

COMMON   := $(RTL)/common/sync2.v $(RTL)/common/pulse_xing.v $(RTL)/common/rst_sync.v \
            $(RTL)/common/dp_ram_dc.v
VIDEO    := $(RTL)/video/lisa_capture.v $(RTL)/video/sdram_ctrl.v $(RTL)/video/framestore.v
FSSRC    := $(COMMON) $(VIDEO) sdram_model.v tb_framestore.v

.PHONY: test lint model capture fs fs_a fs_b fs_c fs_d fsq fsb fsc mutate clean

test: clean lint model capture fs
	@fail=0; \
	for f in model capture fs_a fs_b fs_c fs_d; do \
	    if ! grep -q "ALL TESTS PASSED" $(BUILD)/$$f.log; then \
	        echo "FAIL: simulation $$f did not finish with ALL TESTS PASSED"; fail=1; fi; \
	done; \
	if grep -h "^FAIL" $(BUILD)/*.log; then fail=1; fi; \
	if [ $$fail -ne 0 ]; then echo "=== SUMMARY: FAIL ==="; exit 1; fi; \
	echo "=== SUMMARY: all tests passed, `cat $(BUILD)/*.log | grep -c '^PASS'` PASS lines ==="

$(BUILD):
	mkdir -p $(BUILD)

# --- structural CDC check ---------------------------------------------------
lint: $(BUILD)
	@$(NICE) python3 -I cdc_lint.py $(RTL)/video/framestore.v > $(BUILD)/lint.log 2>&1 ; \
	  rc=$$? ; cat $(BUILD)/lint.log ; \
	  if [ $$rc -ne 0 ]; then echo "FAIL: cdc_lint" | tee -a $(BUILD)/lint.log; \
	  else echo "PASS: cdc_lint" | tee -a $(BUILD)/lint.log; fi

# --- SDRAM model self-test ---------------------------------------------------
model: $(BUILD)
	$(NICE) $(IVERILOG) $(IVFLAGS) -o $(BUILD)/model.vvp sdram_model.v tb_sdram_model.v
	@$(NICE) $(VVP) $(BUILD)/model.vvp > $(BUILD)/model.log 2>&1 ; cat $(BUILD)/model.log

# --- lisa_capture --------------------------------------------------------------
capture: $(BUILD)
	$(NICE) $(IVERILOG) $(IVFLAGS) -o $(BUILD)/capture.vvp $(RTL)/video/lisa_capture.v tb_lisa_capture.v
	@$(NICE) $(VVP) $(BUILD)/capture.vvp $(VVPARGS) > $(BUILD)/capture.log 2>&1 ; cat $(BUILD)/capture.log

# --- framestore + sdram_ctrl end to end ----------------------------------------
# a: clk_pix 148.5 MHz (short streams)
# b: clk_pix 27 MHz, metastability injection in sync2, full-length streams
# c: one write buffer (the literal reading of the contract), clk_pix 74.25 MHz
# d: memory clock 142.857 MHz instead of 113.5 MHz (checks the cycle counts derived
#    from CLK_HZ: every timing is still checked in ns by the model)
fs: fs_a fs_b fs_c fs_d

fs_a: $(BUILD)
	$(NICE) $(IVERILOG) $(IVFLAGS) -DPPIX=6.734 -DCASE_NAME='"pix6.734"' -o $(BUILD)/fs_a.vvp $(FSSRC)
	@$(NICE) $(VVP) $(BUILD)/fs_a.vvp +fast > $(BUILD)/fs_a.log 2>&1 ; cat $(BUILD)/fs_a.log

fs_b: $(BUILD)
	$(NICE) $(IVERILOG) $(IVFLAGS) -DSIM_META -DPPIX=37.04 -DCASE_NAME='"pix37.04_meta"' -o $(BUILD)/fs_b.vvp $(FSSRC)
	@$(NICE) $(VVP) $(BUILD)/fs_b.vvp > $(BUILD)/fs_b.log 2>&1 ; cat $(BUILD)/fs_b.log

fs_c: $(BUILD)
	$(NICE) $(IVERILOG) $(IVFLAGS) -DWRBUFS=1 -DPPIX=13.468 -DCASE_NAME='"single_buffer"' -o $(BUILD)/fs_c.vvp $(FSSRC)
	@$(NICE) $(VVP) $(BUILD)/fs_c.vvp +fast > $(BUILD)/fs_c.log 2>&1 ; cat $(BUILD)/fs_c.log

fs_d: $(BUILD)
	$(NICE) $(IVERILOG) $(IVFLAGS) -DPMEM=7.0 -DCLKHZ=142_857_143 -DPPIX=7.4 -DCASE_NAME='"mem142.857"' -o $(BUILD)/fs_d.vvp $(FSSRC)
	@$(NICE) $(VVP) $(BUILD)/fs_d.vvp +fast $(VVPARGS) > $(BUILD)/fs_d.log 2>&1 ; cat $(BUILD)/fs_d.log

# quick variants for mutate.py: stop at the first FAIL
fsq: $(BUILD)
	$(IVERILOG) $(IVFLAGS) -DPPIX=6.734 -DCASE_NAME='"quick"' -o $(BUILD)/fsq.vvp $(FSSRC)
	@$(NICE) $(VVP) $(BUILD)/fsq.vvp +fast +abort +maxms=25 > $(BUILD)/fsq.log 2>&1 ; cat $(BUILD)/fsq.log

fsb: $(BUILD)
	$(IVERILOG) $(IVFLAGS) -DSIM_META -DPPIX=37.04 -DCASE_NAME='"quick_meta"' -o $(BUILD)/fsb.vvp $(FSSRC)
	@$(NICE) $(VVP) $(BUILD)/fsb.vvp +abort +maxms=40 > $(BUILD)/fsb.log 2>&1 ; cat $(BUILD)/fsb.log

fsc: $(BUILD)
	$(IVERILOG) $(IVFLAGS) -DWRBUFS=1 -DPPIX=13.468 -DCASE_NAME='"quick_single"' -o $(BUILD)/fsc.vvp $(FSSRC)
	@$(NICE) $(VVP) $(BUILD)/fsc.vvp +fast +abort +maxms=25 > $(BUILD)/fsc.log 2>&1 ; cat $(BUILD)/fsc.log

mutate:
	python3 -I mutate.py

clean:
	rm -rf $(BUILD)
