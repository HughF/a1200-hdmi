# Simulation of rtl/out (video_out). Icarus Verilog, one simulation at a time.
#
#   make test     lint + tb_pic + tb_fetch + tb_prog + tb_timing (a couple of minutes)
#   make full     the same plus six complete CEA modes (2 frames each), and full
#                 720p50 / 1080p60 picture frames (about 20 minutes)
#   make lint     compile the RTL alone with -Wall; any warning is an error
#   make clean    remove simulator output
#
# Variables:  RTLDIR (default ../../rtl/out), BUILD (default build),
#             VVPARGS (extra plusargs, e.g. +failfast), STOP=1 (stop at the first
#             failing testbench).
#
# A run fails if any line of simulator output contains FAIL, if a testbench does
# not reach its final "DONE" line, or if the simulator exits non-zero.

IVERILOG ?= $(shell command -v iverilog 2>/dev/null || echo $(HOME)/.local/bin/iverilog)
VVP      ?= $(shell command -v vvp 2>/dev/null || echo $(HOME)/.local/bin/vvp)
RTLDIR   ?= ../../rtl/out
BUILD    ?= build
VVPARGS  ?=
STOP     ?= 0

RTL   := $(RTLDIR)/video_timing.v $(RTLDIR)/video_fetch.v $(RTLDIR)/video_xdda.v $(RTLDIR)/video_out.v
MODEL := fs_model.v vout_env.v
TBS   := tb_pic tb_fetch tb_prog tb_timing

.PHONY: test full lint run clean

test: lint
	@$(MAKE) --no-print-directory run VVPARGS="$(VVPARGS)"

full: lint
	@$(MAKE) --no-print-directory run VVPARGS="$(VVPARGS) +full +big"

lint:
	@mkdir -p $(BUILD)
	@$(IVERILOG) -g2005 -Wall -o $(BUILD)/lint.vvp $(RTL) > $(BUILD)/lint.log 2>&1; rc=$$?; \
	 cat $(BUILD)/lint.log; \
	 if [ $$rc -ne 0 ] || [ -s $(BUILD)/lint.log ]; then echo "FAIL lint: RTL does not compile cleanly with -g2005 -Wall"; exit 1; fi; \
	 echo "PASS lint: rtl/out compiles with -g2005 -Wall, no warnings"

run:
	@mkdir -p $(BUILD)
	@rc=0; \
	for t in $(TBS); do \
	  echo "== $$t"; \
	  if ! $(IVERILOG) -g2005 -Wall -I. -o $(BUILD)/$$t.vvp $(RTL) $(MODEL) $$t.v > $(BUILD)/$$t.cc 2>&1; then \
	    cat $(BUILD)/$$t.cc; echo "FAIL $$t: compile error"; rc=1; \
	    if [ "$(STOP)" = "1" ]; then break; fi; continue; \
	  fi; \
	  cat $(BUILD)/$$t.cc; \
	  s=$$(date +%s); \
	  nice -n 19 $(VVP) -n $(BUILD)/$$t.vvp $(VVPARGS) > $(BUILD)/$$t.log 2>&1; vrc=$$?; \
	  e=$$(date +%s); \
	  cat $(BUILD)/$$t.log; \
	  bad=0; \
	  if grep -q FAIL $(BUILD)/$$t.log; then bad=1; fi; \
	  if ! grep -q '^DONE' $(BUILD)/$$t.log; then echo "FAIL $$t: did not reach DONE"; bad=1; fi; \
	  if [ $$vrc -ne 0 ]; then echo "FAIL $$t: simulator exit status $$vrc"; bad=1; fi; \
	  echo "$$t: $$((e-s)) s"; \
	  if [ $$bad -ne 0 ]; then rc=1; if [ "$(STOP)" = "1" ]; then break; fi; fi; \
	done; \
	if [ $$rc -ne 0 ]; then echo "make test: FAILED"; exit 1; fi; \
	echo "make test: all testbenches passed"

clean:
	rm -f $(BUILD)/*.vvp $(BUILD)/*.log $(BUILD)/*.cc
