# Headless build: sh ../../scripts/gw_sh.sh build.tcl   (run from fpga/gowin)
set here [file dirname [file normalize [info script]]]
create_project -name a1200hdmi -dir $here/build -pn GW2A-LV18PG256C8/I7 -device_version C -force
foreach f [glob $here/../../rtl/*/*.v] { add_file [file normalize $f] }
add_file $here/a1200hdmi_top.v
add_file $here/a1200hdmi.sdc
add_file $here/a1200hdmi.cst
set_option -top_module a1200hdmi_top
set_option -verilog_std v2001
run all
