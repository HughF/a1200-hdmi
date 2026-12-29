# Stage-0 clip breakout — batch targets (run from hw/clip)
#
#   make libs        — regenerate lib/clip.kicad_sym and lib/clip.pretty
#   make capture     — regenerate clip.kicad_sch + 01_clip.kicad_sch from capture/ (OVERWRITES them; close KiCad)
#   make erc         — ERC, all severities, JSON + per-rule summary (nonzero exit on errors)
#   make netlist     — KiCad netlist + compare with the generator's intended netlist
#   make chain       — build/signal_chain.csv: Lisa pin -> buffer in -> buffer out -> resistor -> header pin (from the netlist)
#   make footprints  — every footprint exists and its pads match the symbol pins (ERC does not check this)
#   make socket      — prove the inverted PLCC-84 footprint puts pad n over Lisa pin n (and that the stock one fails)
#   make pinout      — compare lisa.py with docs/PINOUT.md and docs/DESIGN_PLAN.md
#   make pdf         — schematic PDF
#   make check       — libs + capture + erc + netlist + footprints + chain + socket + pinout + pdf
#
# Outputs go to build/ (gitignored). The board layout targets (place, route, layout, drc, fab, cost) are in layout.mk.

KICAD_CLI ?= kicad-cli
PROJECT   := clip
SCH       := $(PROJECT).kicad_sch
BUILD     := build

.PHONY: all check libs capture erc netlist footprints chain socket pinout pdf clean

all: check

check: libs capture erc netlist footprints chain socket pinout pdf

$(BUILD):
	mkdir -p $(BUILD)

libs:
	python3 gen_symbols.py
	python3 gen_footprints.py

capture: | $(BUILD)
	python3 gen_capture.py

erc: | $(BUILD)
	$(KICAD_CLI) sch erc --severity-all --format json -o $(BUILD)/erc.json $(SCH) > /dev/null
	@python3 -c "import json,collections,sys; d=json.load(open('$(BUILD)/erc.json')); \
	c=collections.Counter((v['severity'],v['type']) for s in d['sheets'] for v in s['violations']); \
	print('ERC:', sum(c.values()), 'violations', dict(c)); \
	sys.exit(1 if any(k[0]=='error' for k in c) else 0)"

netlist: | $(BUILD)
	$(KICAD_CLI) sch export netlist --format kicadsexpr -o $(BUILD)/$(PROJECT).net $(SCH) > /dev/null
	python3 tools/check_netlist.py $(BUILD)/$(PROJECT).net $(BUILD)/intended_nets.json

footprints: | $(BUILD)
	python3 tools/check_footprints.py $(BUILD)/$(PROJECT).net

chain: | $(BUILD)
	python3 tools/signal_chain.py $(BUILD)/$(PROJECT).net $(BUILD)/signal_chain.csv

socket:
	python3 tools/check_socket.py

pinout:
	python3 tools/check_pinout.py

pdf: | $(BUILD)
	$(KICAD_CLI) sch export pdf -o $(BUILD)/$(PROJECT)-sch.pdf $(SCH) > /dev/null
	@echo "--- $(BUILD)/$(PROJECT)-sch.pdf"

clean:
	rm -rf $(BUILD)

include layout.mk
