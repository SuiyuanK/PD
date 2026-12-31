# 在 02_pr/ 新会话运行，已有目标库或报告时先归档。PR_ROUTE_WORK 可指定已有临时工作目录。
# PR_HOLD_START 见 00_common_design_settings.tcl。08 始终启用 SS Setup 和 FF Hold。
set_app_var sh_continue_on_error false
### load setting
source scripts/00_common_design_settings.tcl

### open database
set start_dir [pwd]
set work $start_dir
if {[info exists ::env(PR_ROUTE_WORK)]} {set work [file normalize $::env(PR_ROUTE_WORK)]}
set report_dir [file normalize ./rpts/route]
set prev_lib ${nlib_dir}/${design}_06_cts_opt.nlib
set target_lib ${nlib_dir}/${design}_07_route.nlib
set tie_baseline [file normalize ./rpts/place_opt/tie_cells.rpt]
if {![file isdirectory $work]} {error "Missing work directory: $work"}
if {![file isdirectory $prev_lib]} {error "Missing input: $prev_lib"}
if {![file isfile $tie_baseline] || ![file readable $tie_baseline] || ![file size $tie_baseline]} {
    error "Missing 04 Tie baseline: $tie_baseline"
}
foreach target [list $target_lib $report_dir] {
    if {[file exists $target]} {error "Archive existing $target before rerun"}
}
file mkdir $report_dir
copy_lib -from_lib $prev_lib -to_lib $target_lib
current_lib ${design}_07_route.nlib
open_block ${design}

### initialize setting
source scripts/initialization_settings.tcl
### scenario ;  不用像CTS_OPT用那么多   
source scripts/scenario_setup.tcl
source scripts/scenario_hold.tcl

# 告诉工具CTS已经做好了
foreach scenario [get_attribute [all_scenarios] name] {
    echo "YFT-Information: Setting propagated clock on scenario $scenario"
    current_scenario $scenario
    set_propagated_clock [get_clocks -filter "is_virtual==false"]
}
current_scenario $setup_scenario

### lib cell selection (tie, cts cell, hold fix)
set_dont_touch [get_lib_cells $cts_cells] false
set_attribute [get_lib_cells $cts_cells] dont_use false
# 只筛选 CTS 用途，保留普通数据路径优化单元。
set_lib_cell_purpose -exclude cts [get_lib_cells */*]
set_lib_cell_purpose -include cts [get_lib_cells $cts_cells]
set_dont_touch [get_lib_cells $hold_fix_ref] false
set_attribute [get_lib_cells $hold_fix_ref] dont_use false
set_lib_cell_purpose -exclude hold [get_lib_cells */*] 
set_lib_cell_purpose -include hold [get_lib_cells $hold_fix_ref]

# 在库用途重置后开放 HVT PULL0/1。06.2 表明消除 OPT-200 不保证时序变好。
source scripts/04_tie_cells.tcl
set tie_fanout_limit 16
set pads_before [place_pad_state]
# 默认解除 HVT PULL0/1 的 dont_touch、dont_use 并启用 optimization。
# 具体命令见 04_tie_cells.tcl。VHSC40 的 *TIE* 会误选 Tap Cell FILLTIE。
enable_hvt_ties $tie_fanout_limit

set all_master_clocks [get_clocks -filter "is_virtual==false&&is_generated==false"]
set all_real_clocks [get_clocks -filter "is_virtual==false"]

### CTS NDR(Non-Default-Rules)
# 延续 05 和 06 的功能主树规则，避免 PUF 时钟也套用 2W2S。
if {[sizeof_collection [get_clocks -quiet ref_clk]] != 1} {error "Missing ref_clk"}
if {![sizeof_collection [get_routing_rules -quiet ndr_2w2s]]} {
    create_routing_rule ndr_2w2s -default_reference_rule -multiplier_width 2 -multiplier_spacing 2
}
set_clock_routing_rules -min_routing_layer M5 -max_routing_layer M7 -clocks [get_clocks ref_clk] -rules ndr_2w2s

cd $work
puts "PR_HOLD_START=$hold_start"
if {$hold_start eq "08"} {set_scenario_status $hold_scenario -active false}
report_scenarios > $report_dir/active.rpt

### post cts app options
set_app_options -name clock_opt.flow.enable_ccd -value false
set_app_options -name clock_opt.place.effort -value high
set_app_options -name clock_opt.place.congestion_effort -value high
set_app_options -name opt.common.user_instance_name_prefix -value "CLKOPT_"
set_app_options -name cts.common.user_instance_name_prefix -value "CCDOPT_"

### post route app options
# 细线就是global 不是真正的金属
set_app_options -name route.global.crosstalk_driven -value true
set_app_options -name route.global.timing_driven -value true
set_app_options -name route.global.effort_level -value high
set_app_options -name route.global.timing_driven_effort_level -value high
# 除极少数情况 route都会走在 track上
set_app_options -name route.track.crosstalk_driven -value true
set_app_options -name route.track.timing_driven -value true

set_app_options -name route.detail.antenna -value true
set_app_options -name route.detail.antenna_fixing_preference -value use_diodes
set diode_pattern */*DIO*TL*
set diodes [get_lib_cells -quiet $diode_pattern]
if {![sizeof_collection $diodes]} {error "No antenna diodes matching $diode_pattern"}
puts "DIODES [get_object_name $diodes]"
set_app_options -name route.detail.diode_libcell_names -value $diode_pattern ; # 一些库叫*ANT*
set_app_options -name route.detail.timing_driven -value true
# set_app_options -name route.detail.save_after_iterations -value 2  ;# 到设置的轮数save一个数据出来 再继续跑

set_app_options -name time.si_enable_analysis -value true
set_app_options -name time.enable_ccs_rcv_cap -value true
### run route
route_auto
set_scenario_status $hold_scenario -active true
pr_routed_io
current_scenario $setup_scenario
# route_auto -max_detail_route_iterations  40 -save_after_global_route true -reuse_existing_global_route true 
# route_global
# route_track
# route_detail




### connect pg 
foreach {pin net} {VNW VDD VPW VSS VDDCE VDD VDDPE VDD VSSE VSS} {
    set pins [get_pins -quiet -hierarchical */$pin]
    if {[sizeof_collection $pins]} {connect_pg_net -net $net $pins}
}
connect_pg_net -all_blocks -automatic

### save & quit
save_block
save_lib -all

### reports
report_scenarios > $report_dir/restored.rpt
report_timing -delay_type min -max_paths 100 -nosplit -path_type full_clock_expanded -significant_digits 5 > $report_dir/hold.rpt
check_legality -verbose > $report_dir/check_legality.rpt
check_mv_design > $report_dir/check_mv_design.rpt
report_qor -summary -significant_digits 4 > $report_dir/report_qor.rpt
report_timing -nosplit -transition_time -capacitance -input_pins -nets -derate \
              -delay_type max -path_type full_clock_expanded -voltage -significant_digits 4 \
              -nworst 1 -physical -max_paths 100 \
              > $report_dir/report_timing.full.rpt
report_timing -nosplit -transition_time -capacitance -input_pins -nets -derate \
              -delay_type max -voltage -significant_digits 4 \
              -nworst 1 -physical -max_paths 100 \
              > $report_dir/report_timing.data.rpt
foreach_in_collection scenario [all_scenarios] {
    set sce_name [get_attribute $scenario name]
    report_constraints -scenarios $sce_name -max_transition -all_violators -significant_digits 3 -verbose > $report_dir/report_constraint.max_transition.${sce_name}.rpt
    report_constraints -scenarios $sce_name -max_capacitance -all_violators -significant_digits 3 -verbose > $report_dir/report_constraint.max_capacitance.${sce_name}.rpt
    report_constraints -scenarios $sce_name -min_capacitance -all_violators -significant_digits 6 -verbose > $report_dir/report_constraint.min_capacitance.${sce_name}.rpt
}

check_routes > $report_dir/check_routes.rpt
check_lvs > $report_dir/check_lvs.rpt ;#net
check_pg_connectivity -check_std_cell_pins all -check_pad_pins one \
    -write_connectivity_file $report_dir/pg_networks.rpt > $report_dir/pg.rpt
check_post_place_ties $tie_baseline $tie_fanout_limit $report_dir $pads_before
cd $start_dir
puts ROUTE_DONE
