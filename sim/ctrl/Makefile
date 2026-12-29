# Simulation of rtl/ctrl (I2C master, Si5351A / ADV7513 programming, frame lock).
# Icarus Verilog, one simulation at a time, at the lowest CPU priority.
#
#   make test          lint + the five testbenches, one after the other (about 16 min at nice 19; it was
#                      14.5 min before the cfg_dvi / cfg_audio_adc tests were added)
#   make lint          compile RTL and testbenches with -g2005 -Wall; any warning is an error
#   make run_<tb>      one testbench, e.g. make run_tb_seq
#   make full          real-size frame lock (no frame-size scaling, real I2C speed): one case,
#                      about 40 minutes (38 min measured); not part of `make test`
#   make mutants       mutation test (python3 mutants.py), one mutant at a time
#   make clean         remove simulator output
#
# Testbenches (cheapest first):
#   tb_i2c    I2C engine against the slave model and the bus monitor, real timing
#   tb_modes  all modes, mode changes, hot plug, reset, I2C failure, cfg_dvi / cfg_audio_adc (fast I2C)
#   tb_seq    power-up at the real I2C timing, 200 ms / 1 s waits, NACK retries, stretching
#   tb_lock   frame-lock loop against an ideal plant (frame sizes / 32)
#   tb_sys    frame lock through the Si5351A model with real I2C writes (frame sizes / 32),
#             also with the audio clock on CLK1
#
# Variables:  RTLDIR (default ../../rtl/ctrl; point it at a copy to test a mutated design),
#             BUILD (default build), STOP=1 (stop at the first failing testbench),
#             TBS (testbenches to run and their order, default all five),
#             VVPARGS (extra simulator arguments, e.g. +failfast: stop at the first failed check).
#
# A testbench fails if its output contains the string FAIL, or if it does not print its
# final "PASS <tb> all" line (hung or crashed).  vvp's exit code is deliberately not
# trusted: $finish returns 0 even after failures.  make test exits non-zero if any lint
# step or testbench failed.

IVERILOG ?= $(shell command -v iverilog 2>/dev/null || echo $(HOME)/.local/bin/iverilog)
VVP      ?= $(shell command -v vvp 2>/dev/null || echo $(HOME)/.local/bin/vvp)
RTLDIR   ?= ../../rtl/ctrl
COMMON   ?= ../../rtl/common
BUILD    ?= build
STOP     ?= 0
NICE     ?= nice -n 19

IVFLAGS  := -g2005 -Wall -I.

CTRL_RTL := $(RTLDIR)/ctrl.v $(RTLDIR)/ctrl_i2c.v $(RTLDIR)/ctrl_lock.v $(RTLDIR)/ctrl_rom.v \
            $(COMMON)/pulse_xing.v $(COMMON)/sync2.v $(COMMON)/rst_sync.v
MODELS   := i2c_slave.v i2c_mon.v si5351_model.v adv7513_model.v ctrl_env.v

SRC_tb_i2c   := $(RTLDIR)/ctrl_i2c.v $(COMMON)/sync2.v i2c_slave.v i2c_mon.v
SRC_tb_modes := $(CTRL_RTL) $(MODELS)
SRC_tb_seq   := $(CTRL_RTL) $(MODELS)
SRC_tb_lock  := $(RTLDIR)/ctrl_lock.v
SRC_tb_sys   := $(CTRL_RTL) $(MODELS)

ALLTBS   := tb_i2c tb_modes tb_seq tb_lock tb_sys
TBS      ?= $(ALLTBS)
VVPARGS  ?=
ALLRTL   := $(sort $(CTRL_RTL))

.PHONY: test lint clean full mutants $(addprefix run_,$(ALLTBS)) run_tb_sys_full
.NOTPARALLEL:

test: lint
	@rm -f $(BUILD)/*.result; \
	 fail=0; \
	 for tb in $(TBS); do \
	   $(MAKE) --no-print-directory run_$$tb || { fail=1; [ "$(STOP)" = 1 ] && break; }; \
	 done; \
	 echo; \
	 for tb in $(TBS); do \
	   if [ -f $(BUILD)/$$tb.result ]; then cat $(BUILD)/$$tb.result; else echo "NOT RUN  $$tb"; fi; \
	 done; \
	 if [ $$fail -ne 0 ]; then echo "make test: FAILED"; exit 1; fi; \
	 echo "make test: all passed"

lint:
	@mkdir -p $(BUILD)
	@rc=0; \
	 $(IVERILOG) $(IVFLAGS) -o $(BUILD)/lint_rtl.vvp $(ALLRTL) > $(BUILD)/lint.log 2>&1 || rc=1; \
	 cat $(BUILD)/lint.log; \
	 if [ $$rc -ne 0 ] || [ -s $(BUILD)/lint.log ]; then echo "FAIL lint: RTL does not compile cleanly with -g2005 -Wall"; exit 1; fi; \
	 echo "PASS lint: $(RTLDIR) compiles with -g2005 -Wall, no warnings"

# One testbench: compile (warnings are errors), run, then decide on the text.
# $(1) = testbench, $(2) = extra iverilog flags (parameter overrides), $(3) = name suffix
define TBRULE
run_$(1)$(3):
	@mkdir -p $(BUILD)
	@rm -f $(BUILD)/$(1)$(3).result
	@echo "---- $(1)$(3)"
	@$(IVERILOG) $(IVFLAGS) $(2) -o $(BUILD)/$(1)$(3).vvp $(1).v $$(SRC_$(1)) > $(BUILD)/$(1)$(3).cc.log 2>&1; rc=$$$$?; \
	 cat $(BUILD)/$(1)$(3).cc.log; \
	 if [ $$$$rc -ne 0 ] || [ -s $(BUILD)/$(1)$(3).cc.log ]; then \
	   echo "FAIL $(1)$(3): does not compile cleanly" | tee $(BUILD)/$(1)$(3).result; exit 1; fi
	@start=$$$$(date +%s); \
	 $(NICE) $(VVP) $(BUILD)/$(1)$(3).vvp $(VVPARGS) > $(BUILD)/$(1)$(3).log 2>&1; \
	 end=$$$$(date +%s); \
	 cat $(BUILD)/$(1)$(3).log; \
	 nf=$$$$(grep -c FAIL $(BUILD)/$(1)$(3).log); \
	 if [ $$$$nf -ne 0 ]; then \
	   echo "FAILED   $(1)$(3): $$$$nf line(s) containing FAIL ($$$$((end-start)) s)" | tee $(BUILD)/$(1)$(3).result; exit 1; \
	 elif ! grep -q '^PASS $(1) all' $(BUILD)/$(1)$(3).log; then \
	   echo "FAILED   $(1)$(3): no final 'PASS $(1) all' line (hung or crashed?) ($$$$((end-start)) s)" | tee $(BUILD)/$(1)$(3).result; exit 1; \
	 else \
	   echo "passed   $(1)$(3): $$$$(grep -E 'checks passed' $(BUILD)/$(1)$(3).log | tail -1) ($$$$((end-start)) s)" | tee $(BUILD)/$(1)$(3).result; \
	 fi
endef
$(foreach t,$(ALLTBS),$(eval $(call TBRULE,$(t),,)))
$(eval $(call TBRULE,tb_sys,-Ptb_sys.S=1 -Ptb_sys.GS=0 -Ptb_sys.DIV=71 -Ptb_sys.MSD=2000 -Ptb_sys.FULL=1 -Ptb_sys.NF=330,_full))

full: lint run_tb_sys_full

mutants:
	python3 mutants.py

clean:
	rm -rf $(BUILD)
