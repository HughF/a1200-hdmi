# Simulation of rtl/snoop (bus_snoop, beam_sync, paula_audio, audio_out).
# Icarus Verilog, one simulation at a time, at the lowest CPU priority.
#
#   make test          lint + the five testbenches, one after the other (~35 s)
#   make lint          compile RTL and testbenches with -g2005 -Wall; any warning is an error
#   make run_<tb>      one testbench, e.g. make run_tb_beam_sync
#   make clean         remove simulator output
#
# Variables:  RTLDIR (default ../../rtl/snoop; point it at a copy to test a
#             mutated design), BUILD (default build), STOP=1 (stop at the first
#             failing testbench).
#
# A testbench fails if its output contains the string FAIL, or if it does not
# print its final "PASS <tb> all" line (e.g. it hung or crashed).  vvp's exit
# code is deliberately not trusted: $finish returns 0 even after failures.
# make test exits non-zero if any lint step or testbench failed.

IVERILOG ?= $(shell command -v iverilog 2>/dev/null || echo $(HOME)/.local/bin/iverilog)
VVP      ?= $(shell command -v vvp 2>/dev/null || echo $(HOME)/.local/bin/vvp)
RTLDIR   ?= ../../rtl/snoop
BUILD    ?= build
STOP     ?= 0
NICE     ?= nice -n 19

IVFLAGS  := -g2005 -Wall

SRC_tb_bus_snoop   := $(RTLDIR)/bus_snoop.v
SRC_tb_beam_sync   := $(RTLDIR)/beam_sync.v
SRC_tb_paula_audio := $(RTLDIR)/paula_audio.v $(RTLDIR)/paula_chan.v
SRC_tb_audio_out   := $(RTLDIR)/audio_out.v $(RTLDIR)/i2s_tx.v
SRC_tb_chain       := $(RTLDIR)/bus_snoop.v $(RTLDIR)/beam_sync.v $(RTLDIR)/paula_audio.v \
                      $(RTLDIR)/paula_chan.v $(RTLDIR)/audio_out.v $(RTLDIR)/i2s_tx.v

TBS      := tb_bus_snoop tb_beam_sync tb_paula_audio tb_audio_out tb_chain
ALLRTL   := $(sort $(foreach t,$(TBS),$(SRC_$(t))))

.PHONY: test lint clean $(addprefix run_,$(TBS))
.NOTPARALLEL:

test: lint
	@fail=0; \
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
define TBRULE
run_$(1):
	@mkdir -p $(BUILD)
	@rm -f $(BUILD)/$(1).result
	@echo "---- $(1)"
	@$(IVERILOG) $(IVFLAGS) -o $(BUILD)/$(1).vvp $(1).v $$(SRC_$(1)) > $(BUILD)/$(1).cc.log 2>&1; rc=$$$$?; \
	 cat $(BUILD)/$(1).cc.log; \
	 if [ $$$$rc -ne 0 ] || [ -s $(BUILD)/$(1).cc.log ]; then \
	   echo "FAIL $(1): does not compile cleanly" | tee $(BUILD)/$(1).result; exit 1; fi
	@start=$$$$(date +%s); \
	 $(NICE) $(VVP) $(BUILD)/$(1).vvp > $(BUILD)/$(1).log 2>&1; \
	 end=$$$$(date +%s); \
	 cat $(BUILD)/$(1).log; \
	 nf=$$$$(grep -c FAIL $(BUILD)/$(1).log); \
	 npass=$$$$(grep -c '^PASS' $(BUILD)/$(1).log); \
	 if [ $$$$nf -ne 0 ]; then \
	   echo "FAILED   $(1): $$$$nf line(s) containing FAIL ($$$$((end-start)) s)" | tee $(BUILD)/$(1).result; exit 1; \
	 elif ! grep -q '^PASS $(1) all' $(BUILD)/$(1).log; then \
	   echo "FAILED   $(1): no final 'PASS $(1) all' line (hung or crashed?) ($$$$((end-start)) s)" | tee $(BUILD)/$(1).result; exit 1; \
	 else \
	   echo "passed   $(1): $$$$(grep -E 'checks passed' $(BUILD)/$(1).log | tail -1) ($$$$((end-start)) s)" | tee $(BUILD)/$(1).result; \
	 fi
endef
$(foreach t,$(TBS),$(eval $(call TBRULE,$(t))))

clean:
	rm -rf $(BUILD)
