# HDMI socket board rev A - batch targets (run from hw/hdmi)
#
#   make libs        - regenerate lib/hdmi.kicad_sym and lib/hdmi.pretty
#   make capture     - regenerate hdmi.kicad_sch + 01_hdmi.kicad_sch from capture/ (OVERWRITES them; close KiCad)
#   make erc         - ERC, all severities (nonzero exit on errors)
#   make netlist     - KiCad netlist + compare with the generator's intended netlist
#   make footprints  - every footprint exists and its pads match the symbol pins; fields present
#   make parts       - per-part pin checks (TPD12S016, HDMI socket, choke footprint, FFC connector) against the saved data sheets
#   make ffc         - FFC check: this netlist against hw/main/build/main.net and hw/main/ffc.py (needs `make -C ../main netlist`)
#   make bom         - bom/hdmi_bom.csv (+ JLC format)
#   make pdf         - schematic PDF
#   make check       - everything above
#
# Outputs go to build/ (gitignored). Board layout targets: see layout.mk.

KICAD_CLI ?= kicad-cli
PROJECT   := hdmi
SCH       := $(PROJECT).kicad_sch
BUILD     := build

.PHONY: all check libs capture erc netlist footprints parts ffc bom pdf clean

all: check

check: libs capture erc netlist footprints parts ffc bom pdf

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

parts: | $(BUILD)
	python3 -I tools/check_parts.py $(BUILD)/$(PROJECT).net

ffc: | $(BUILD)
	python3 -I tools/check_ffc.py ../main/build/main.net $(BUILD)/$(PROJECT).net

bom: | $(BUILD)
	python3 tools/make_bom.py $(BUILD)/$(PROJECT).net bom/$(PROJECT)_bom.csv

pdf: | $(BUILD)
	$(KICAD_CLI) sch export pdf -o $(BUILD)/$(PROJECT)-sch.pdf $(SCH) > /dev/null
	@echo "--- $(BUILD)/$(PROJECT)-sch.pdf"

clean:
	rm -rf $(BUILD)

include layout.mk
