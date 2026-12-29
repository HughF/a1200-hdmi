# End-to-end simulation of core_top (pins in, pixels out).
#   make test        all three configurations, one after another
#   make -j3 test    the same, side by side
IVERILOG ?= iverilog
VVP      ?= vvp
RTL := $(wildcard ../../rtl/*/*.v)
SRC := tb_core.v ../video/sdram_model.v $(RTL)
BUILD := build
CFGS := 1_5.0 0_28.0 1_17.0      # INTERLACE_PH

.PHONY: test clean $(addprefix run_,$(CFGS))
test: $(addprefix run_,$(CFGS))
	@echo "make test: all passed"

$(addprefix run_,$(CFGS)): run_%: | $(BUILD)
	@$(IVERILOG) -g2005 -Wall -o $(BUILD)/tb_core_$*.vvp -Ptb_core.INTERLACE=$(firstword $(subst _, ,$*)) \
	  -Ptb_core.PH=$(lastword $(subst _, ,$*)) $(SRC) 2>$(BUILD)/compile_$*.log || { cat $(BUILD)/compile_$*.log; exit 1; }
	@nice -n 19 $(VVP) -n $(BUILD)/tb_core_$*.vvp > $(BUILD)/run_$*.log 2>&1; \
	  grep -E "PASS|FAIL|frame |slots" $(BUILD)/run_$*.log | head -30; \
	  ! grep -q FAIL $(BUILD)/run_$*.log && grep -q "PASS tb_core" $(BUILD)/run_$*.log

$(BUILD):
	mkdir -p $(BUILD)
clean:
	rm -rf $(BUILD)
