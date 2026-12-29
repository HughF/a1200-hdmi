# Main board rev A (A1200 Lisa clip-on: FPGA, SDRAM, ADV7513 interface, clocks, power) - batch targets (run from hw/main)
#
#   make libs        - regenerate lib/main.kicad_sym and lib/main.pretty
#   make cst         - regenerate fpga/gowin/a1200hdmi.cst from balls.py
#   make capture     - regenerate main.kicad_sch + NN_*.kicad_sch from capture/ (OVERWRITES them; close KiCad)
#   make erc         - ERC, all severities (nonzero exit on errors)
#   make netlist     - KiCad netlist + compare with the generator's intended netlist
#   make footprints  - every footprint exists and its pads match the symbol pins; fields present
#   make socket      - prove the inverted PLCC-84 footprint puts pad n over Lisa pin n
#   make pinout      - compare lisa.py with docs/PINOUT.md and docs/DESIGN_PLAN.md
#   make parts       - per-part pin checks (data-sheet text, netlist, FPGA balls, UG111 power balls)
#   make bom         - build/main_bom.csv (and docs-grade BOM in bom/)
#   make pdf         - schematic PDF
#   make check       - everything above
#
# Outputs go to build/ (gitignored). No PCB layout in this directory yet.

KICAD_CLI ?= kicad-cli
PROJECT   := main
SCH       := $(PROJECT).kicad_sch
BUILD     := build

.PHONY: all check libs cst capture erc netlist footprints socket pinout parts bom pdf clean

all: check

check: libs cst capture erc netlist footprints socket pinout parts bom pdf

$(BUILD):
	mkdir -p $(BUILD)

libs:
	python3 gen_symbols.py
	python3 gen_footprints.py

cst:
	python3 gen_cst.py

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

socket:
	python3 tools/check_socket.py

pinout:
	python3 tools/check_pinout.py

parts: | $(BUILD)
	python3 -I tools/check_parts.py $(BUILD)/$(PROJECT).net

bom: | $(BUILD)
	python3 tools/make_bom.py $(BUILD)/$(PROJECT).net bom/$(PROJECT)_bom.csv

pdf: | $(BUILD)
	$(KICAD_CLI) sch export pdf -o $(BUILD)/$(PROJECT)-sch.pdf $(SCH) > /dev/null
	@echo "--- $(BUILD)/$(PROJECT)-sch.pdf"

clean:
	rm -rf $(BUILD)

include layout.mk
