# 从 02_pr/ 的新会话运行。先验收正式 08，旧库、报告和输出需成套归档。
set_app_var sh_continue_on_error false
### load setting
source scripts/00_common_design_settings.tcl

### open database
set prev_lib ${nlib_dir}/${design}_08_route_opt.nlib
set target_lib ${nlib_dir}/${design}_09_chipfinish.nlib
set start_dir [pwd]
set work $start_dir
if {[info exists ::env(PR_ROUTE_WORK)]} {set work [file normalize $::env(PR_ROUTE_WORK)]}
if {![file isdirectory $work]} {error "Missing work directory: $work"}
set output_dir [file normalize outputs]
set report_dir [file normalize ./rpts/chipfinish]
# 小于 1 fF 或 1 ps 的违例在三位小数下可能显示为 -0.000。
proc chipfinish_constraints {report_dir} {
    foreach_in_collection scenario [all_scenarios] {
        set sce_name [get_attribute $scenario name]
        report_constraints -scenarios $sce_name -max_transition -all_violators -significant_digits 6 -verbose > $report_dir/report_constraint.max_transition.${sce_name}.rpt
        report_constraints -scenarios $sce_name -max_capacitance -all_violators -significant_digits 6 -verbose > $report_dir/report_constraint.max_capacitance.${sce_name}.rpt
        report_constraints -scenarios $sce_name -min_capacitance -all_violators -significant_digits 6 -verbose > $report_dir/report_constraint.min_capacitance.${sce_name}.rpt
    }
}

# 在新 ICC2 会话中指定 PR_CHIPFINISH_READBACK 为不存在的报告目录。
# 只读打开已保存的 09，不插入单元，不重新布线，不改交付目录。
if {[info exists ::env(PR_CHIPFINISH_READBACK)]} {
    if {$::env(PR_CHIPFINISH_READBACK) eq ""} {error "Empty PR_CHIPFINISH_READBACK"}
    set dir [file normalize $::env(PR_CHIPFINISH_READBACK)]
    if {[file exists $dir]} {error "Archive existing readback first: $dir"}
    if {![file isfile $target_lib/$design/design.ndm]} {error "Missing 09 library"}
    open_lib $target_lib
    open_block $design -read
    pr_routed_io
    cd $work
    file mkdir $dir
    current_scenario $setup_scenario
    set_app_options -name time.si_enable_analysis -value true
    set_app_options -name time.enable_ccs_rcv_cap -value true
    report_scenarios > $dir/scenarios.rpt
    update_timing -full
    puts "CLOCKS [sizeof_collection [all_clocks]]"
    report_qor -summary -significant_digits 6 > $dir/qor.rpt
    foreach t {min max} {
        report_timing -delay_type $t -max_paths 5000 -nworst 1 -slack_lesser_than 0 -nosplit -significant_digits 6 > $dir/all.$t.rpt
        report_timing -delay_type $t -max_paths 10 -nworst 1 -path_type full_clock_expanded -nosplit -significant_digits 6 > $dir/worst.$t.rpt
        foreach clk {ref_clk sys_clk cpu_clk} {
            report_timing -from [get_clocks $clk] -delay_type $t -max_paths 3 -nosplit -significant_digits 6 > $dir/$clk.$t.rpt
        }
    }
    check_legality -verbose > $dir/legality.rpt
    check_pg_connectivity -check_std_cell_pins all -check_pad_pins one > $dir/pg.rpt
    chipfinish_constraints $dir
    foreach pattern {FDCAP*_12TH40 F_FILL*_12TH40} {
        puts "FILL_COUNT $pattern [sizeof_collection [get_cells -hierarchical -filter "ref_name =~ $pattern && name =~ xofiller*"]]"
    }
    cd $start_dir
    puts CHIPFINISH_READ_DONE
    return
}

set mapping_file [file normalize $mapping_file]
if {![file isfile $mapping_file] || ![file readable $mapping_file] || ![file size $mapping_file]} {error "Missing stream map: $mapping_file"}
foreach f [list $prev_lib/lib.ndm $prev_lib/$design/design.ndm] {
    if {![file isfile $f] || ![file readable $f] || ![file size $f]} {error "Missing 08 input: $f"}
}
foreach target [list $target_lib $output_dir $report_dir] {
    if {[file exists $target]} {error "Archive existing $target before rerun"}
}
copy_lib -from_lib $prev_lib -to_lib $target_lib
current_lib ${design}_09_chipfinish.nlib
open_block ${design}

### initialize setting
source scripts/initialization_settings.tcl  
pr_routed_io
set_app_options -name time.si_enable_analysis -value true
set_app_options -name time.enable_ccs_rcv_cap -value true

cd $work
# 避免通配符误选不同库的同名单元。配置中的每种宽度均需有唯一物理视图。
foreach ref [concat $decap_ref $fillers_ref] {
    if {[sizeof_collection [get_lib_cells -quiet $ref]] != 1} {error "Check filler master: $ref"}
}
### insert decap/filler
#GDCAP/ECOCAP

# remove_stdcell_fillers_with_violation
# route_eco

#DECAP
# 本设计先连 PG 后检查，删除数量从 273902 降至 1137（总计 279129）。
# 日志只列前 50 个实例，按 Deleted 汇总和最终 DEF 核对，仍需验收开短路和 PG。
create_stdcell_fillers -lib_cells $decap_ref -continue_on_error
# 对新插入的 Decap 先建立 PG 连接，再检查与已有布线的冲突。
connect_pg_net -all_blocks -automatic
remove_stdcell_fillers_with_violation
route_eco
#FILLER
create_stdcell_fillers -lib_cells $fillers_ref -continue_on_error
# remove_stdcell_fillers_with_violation


### connect pg 
# 07、08 同一供电映射。当前寄存器版没有 SRAM 电源脚，空集合传入会触发 SEL-005。
# 保留可选脚计数，换用 SRAM 时须与宏清单逐项核对，不能用跳过空集合代替 PG 验收。
foreach {pin net} {VNW VDD VPW VSS VDDCE VDD VDDPE VDD VSSE VSS} {
    set pins [get_pins -quiet -hierarchical */$pin]
    puts "PG_PIN $pin $net [sizeof_collection $pins]"
    if {[sizeof_collection $pins]} {connect_pg_net -net $net $pins}
}
connect_pg_net -all_blocks -automatic

# 插入填充和 ECO 布线后重新计算延迟，PT 使用本阶段网表、SDC 和重新提取的 SPEF。
file mkdir $report_dir
update_timing -full
compute_clock_latency -verbose
write_sdc -scenario $setup_scenario -nosplit -output $report_dir/ss.sdc
write_sdc -scenario $hold_scenario -nosplit -output $report_dir/ff.sdc

### save & quit
save_block
save_lib -all


### write data
# T-2022.03 遇到层映射表末尾的 CRLF 空行会报 GDS-017，但仍可能写出文件。
# 仅规范化行尾并去掉末尾空白，保留原厂文件及映射顺序。两种流格式共用同一份。
set map_in [open $mapping_file r]
set map_text [string trimright [read $map_in]]
close $map_in
if {$map_text eq ""} {error "Empty layer map"}
set map_work [file normalize [file join $start_dir .. tmp]]
file mkdir $map_work
set mapping_file [file join $map_work stream_out_[pid]_[clock clicks].map]
set map_out [open $mapping_file {WRONLY CREAT EXCL}]
fconfigure $map_out -translation lf
puts $map_out $map_text
close $map_out
puts "STREAM_MAP $mapping_file"
file mkdir $output_dir
# gds/oasis

if { [get_routing_blockages * -quiet] != "" } {
    remove_routing_blockages *
}
set gds_file "${output_dir}/${design}.gds"
set_app_options -name file.gds.contact_prefix -value "${design}_"

write_gds -layer_map $mapping_file -long_names -design $design -hierarchy design_lib -compress -lib_cell_view frame -keep_data_type -fill include $gds_file

set oasis_file "${output_dir}/${design}.oasis"
set_app_options -name file.oasis.contact_prefix -value "${design}_"
# maybe need map -layer_map 
write_oasis -layer_map $mapping_file -design $design -hierarchy design_lib -compress 9 -lib_cell_view frame -keep_data_type -fill include $oasis_file

# netlist
set netlist_file "${output_dir}/${design}.v.gz"
# write_verilog -compress gzip $netlist_file -exclude { all_physical_cells analog_pg corner_cells cover_cells diode_cells empty_modules end_cap_cells physical_only_cells filler_cells pg_objects well_tap_cells leaf_module_declarations }
write_verilog -compress gzip $netlist_file -hierarchy all -exclude { scalar_wire_declarations pad_spacer_cells empty_modules filler_cells pg_objects end_cap_cells well_tap_cells physical_only_cells cover_cells leaf_module_declarations } 

# # lvs netlist
# set lvs_netlist_file "${output_dir}/${design}.lvs.v.gz"
# write_verilog -compress gzip $lvs_netlist_file -exclude { empty_modules end_cap_cells well_tap_cells supply_statements }

# pg netlist 如果有些库文件(gds)没有 要先删掉对应的cell

# set ports [get_object_name [get_ports *]]
# foreach port $ports {
#     set x [lindex [lindex [get_attribute [get_port $port] bbox] 0] 0]
#     set y [lindex [lindex [get_attribute [get_port $port] bbox] 0] 1]
#     echo "LAYOUT TEXT ${port} ${x} ${y} 64"
# }
# LAYOUT TEXT FILE "../XX.text"加在lvs.cmd里 
set pg_netlist_file "${output_dir}/${design}.pg.v.gz"
write_verilog -compress gzip $pg_netlist_file -exclude { empty_modules flip_chip_pad_cells pad_spacer_cells leaf_module_declarations } -force_no_reference {*/PFILL* */PCORNER*} -split_bus -hierarchy all

# def
set def_file "${output_dir}/${design}.def.gz"
# 显式导出 PAD 所属端子的层和坐标，供 DEF 提取使用。
write_def -include_pad_owned_terminals -design $design -compress gzip -include_tech_via_definitions -include { blockages bounds cells nets ports routing_rules rows_tracks specialnets vias } $def_file
# or -include_tech_via_definitions   -version 5.8

# lef
set lef_file "${output_dir}/${design}.lef"
# create_frame
create_frame -block_all auto -hierarchical true -merge_metal_blockage true 
# write_lef
write_lef -design ${design}.frame $lef_file -include cell 

set techlef_file "${output_dir}/${design}.tlef"
write_lef -design ${design}.frame $techlef_file -include tech 


### reports

report_scenarios > $report_dir/scenarios.rpt
report_timing -delay_type min -max_paths 100 -nosplit -path_type full_clock_expanded -significant_digits 6 > $report_dir/hold.rpt
check_legality -verbose > $report_dir/check_legality.rpt
check_mv_design > $report_dir/check_mv_design.rpt
report_qor -summary -significant_digits 6 > $report_dir/report_qor.rpt
report_timing -nosplit -transition_time -capacitance -input_pins -nets -derate \
              -delay_type max -path_type full_clock_expanded -voltage -significant_digits 4 \
              -nworst 1 -physical -max_paths 100 \
              > $report_dir/report_timing.full.rpt
report_timing -nosplit -transition_time -capacitance -input_pins -nets -derate \
              -delay_type max -voltage -significant_digits 4 \
              -nworst 1 -physical -max_paths 100 \
              > $report_dir/report_timing.data.rpt
chipfinish_constraints $report_dir

check_routes > $report_dir/check_routes.rpt
check_lvs > $report_dir/check_lvs.rpt ;#net
check_pg_connectivity -check_std_cell_pins all -check_pad_pins one > $report_dir/check_pg_connectivity.rpt


# read_drc_error_file -error_data cali -file ../04_pv/drc/drc.db
foreach f [list $netlist_file $pg_netlist_file $def_file $lef_file $techlef_file $report_dir/ss.sdc $report_dir/ff.sdc] {
    if {![file isfile $f] || ![file size $f]} {error "Missing chipfinish output: $f"}
}
# 不同版本的压缩流文件后缀可能不同，日志和文件内容仍需核对。
foreach stream [list $gds_file $oasis_file] {
    if {![file isfile $stream] || ![file size $stream]} {
        if {![file isfile $stream.gz] || ![file size $stream.gz]} {error "Missing stream: $stream"}
    }
}
cd $start_dir
puts CHIPFINISH_DONE
