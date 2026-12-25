source scripts/00_common_design_settings.tcl

# Preflight before creating a database. Never delete an existing checkpoint.
foreach input [list $tech_tf $import_netlist $import_sdc $icc2rc_tech(cmax) $icc2rc_tech(cmin) $itf_tluplus_map] {
    if {![file isfile $input] || ![file readable $input] || ![file size $input]} {
        error "Missing or empty ICC2 input: $input"
    }
}
foreach lib $ndm_files {
    if {![file readable $lib]} {error "Missing NDM: $lib"}
}
if {[info exists ::env(PR_CHECK_ONLY)] && $::env(PR_CHECK_ONLY) eq "1"} {
    puts "ICC2 inputs: $import_netlist $import_sdc, [llength $ndm_files] reference libraries"
    return
}
set_app_var sh_continue_on_error false
file mkdir $nlib_dir
set target_lib ${nlib_dir}/${design}_01_import_netlist.nlib
if {[file exists $target_lib]} {error "Move existing import checkpoint before rerunning: $target_lib"}
# ICC2 T-2022.03 解析 CRLF 工艺文件时会报 TECH-006。仅转换临时副本。
set tech_fd [open $tech_tf r]
fconfigure $tech_fd -translation binary
set tech_bytes [read $tech_fd]
close $tech_fd
set import_tf $tech_tf
if {[string first "\r\n" $tech_bytes] >= 0} {
    file mkdir ../tmp
    set import_tf [file join ../tmp "icc2_[pid]_[clock clicks].tf"]
    set tech_fd [open $import_tf {WRONLY CREAT EXCL}]
    fconfigure $tech_fd -translation binary
    puts -nonewline $tech_fd [string map [list "\r\n" "\n"] $tech_bytes]
    close $tech_fd
}
unset tech_bytes
create_lib -technology $import_tf -ref_libs $ndm_files $target_lib
get_libs
read_verilog -library ${design}_01_import_netlist.nlib -design $design -top $design $import_netlist
link_block

source scripts/initialization_settings.tcl

### load upf
# set_app_options -name mv.upf.enable_golden_upf -value true
# reset_upf
# load_load $golden_upf
# commit_upf

### connect_pg
connect_pg_net -net VDD [get_pins */VNW -hierarchical]
connect_pg_net -net VSS [get_pins */VPW -hierarchical]
# 纯寄存器实现无 SRAM 电源脚，禁止对空集合执行 connect_pg_net。
foreach {pin supply} {VDDCE VDD VDDPE VDD VSSE VSS} {
    set pg_pins [get_pins -quiet -hierarchical */$pin]
    if {[sizeof_collection $pg_pins]} {
        connect_pg_net -net $supply $pg_pins
    } else {
        puts "No $pin pins. Check SRAM mapping if macros are expected."
    }
}
connect_pg_net  -all_blocks -automatic

### save
save_block
save_lib -all
