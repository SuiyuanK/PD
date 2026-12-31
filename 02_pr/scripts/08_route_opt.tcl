# 在 02_pr/ 新会话运行，已有目标库或报告时先归档。PR_ROUTE_WORK 可指定已有临时工作目录。
# PR_HOLD_START 见 00_common_design_settings.tcl。08 始终启用 SS Setup 和 FF Hold。
set_app_var sh_continue_on_error false
### load setting
source scripts/00_common_design_settings.tcl

### open database
set start_dir [pwd]
set work $start_dir
if {[info exists ::env(PR_ROUTE_WORK)]} {set work [file normalize $::env(PR_ROUTE_WORK)]}
set report_dir [file normalize ./rpts/route_opt]
set prev_lib ${nlib_dir}/${design}_07_route.nlib
# 仅显式指定已验收的布线后库时跳过优化，保留原场景和单元，重新生成检查报告。
set accept_checkpoint [info exists ::env(PR_ROUTE_CHECKPOINT)]
if {$accept_checkpoint} {
    if {$::env(PR_ROUTE_CHECKPOINT) eq ""} {error "Empty PR_ROUTE_CHECKPOINT"}
    set prev_lib [file normalize $::env(PR_ROUTE_CHECKPOINT)]
    if {![string match ${design}_*.nlib [file tail $prev_lib]] ||
        ![file isfile $prev_lib/lib.ndm] || ![file isfile $prev_lib/$design/design.ndm]} {
        error "Invalid routed checkpoint: $prev_lib"
    }
}
set target_lib ${nlib_dir}/${design}_08_route_opt.nlib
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
set provenance [open $report_dir/input.txt w]
puts $provenance "checkpoint=$accept_checkpoint input=[file normalize $prev_lib]"
close $provenance
copy_lib -from_lib $prev_lib -to_lib $target_lib
current_lib ${design}_08_route_opt.nlib
open_block ${design}

### initialize setting
source scripts/initialization_settings.tcl
if {$accept_checkpoint} {
    source scripts/04_tie_cells.tcl
    set tie_fanout_limit 16
    set pads_before [place_pad_state]
    pr_routed_io
    cd $work
    current_scenario $setup_scenario
    set_app_options -name time.si_enable_analysis -value true
    set_app_options -name time.enable_ccs_rcv_cap -value true
    report_scenarios > $report_dir/active.rpt
    update_timing -full
    puts "ROUTE_CHECKPOINT $prev_lib"
} else {
    ### scenario ;  不用像CTS_OPT用那么多
    source scripts/scenario_setup.tcl
    source scripts/scenario_hold.tcl

    # 告诉工具CTS已经做好了
    foreach scenario [get_attribute [all_scenarios] name] {
        echo "YFT-Information: Setting propagated clock on scenario $scenario"
        current_scenario $scenario
        set_propagated_clock [get_clocks -filter "is_virtual==false"]
    }
    pr_routed_io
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
    report_scenarios > $report_dir/active.rpt

    ### post cts app options
    set_app_options -name clock_opt.flow.enable_ccd -value false
    set_app_options -name clock_opt.place.effort -value high
    set_app_options -name clock_opt.place.congestion_effort -value high
    set_app_options -name opt.common.user_instance_name_prefix -value "ROPT_"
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
    # 线太长 积累电荷 跳线 二极管
    set diode_pattern */*DIO*TL*
    set diodes [get_lib_cells -quiet $diode_pattern]
    if {![sizeof_collection $diodes]} {error "No antenna diodes matching $diode_pattern"}
    puts "DIODES [get_object_name $diodes]"
    set_app_options -name route.detail.diode_libcell_names -value $diode_pattern ; # 一些库叫*ANT*
    set_app_options -name route.detail.timing_driven -value true
    # set_app_options -name route.detail.save_after_iterations -value 2  ;# 到设置的轮数save一个数据出来 再继续跑
    ### update design latency
    compute_clock_latency -verbose

    ### post route_opt app options
    # ccd先不开
    set_app_options -name route_opt.flow.enable_ccd -value false
    set_app_options -name route_opt.flow.enable_ccd_clock_drc_fixing -value auto
    # if low power true
    set_app_options -name route_opt.flow.enable_clock_power_recovery -value false
    # high frequency true
    set_app_options -name route_opt.flow.enable_irdrivenopt -value false
    set_app_options -name route_opt.flow.enable_power -value true
    #### rc_scaling : set_extraction_option

    set_app_options -name time.si_enable_analysis -value true
    set_app_options -name time.enable_ccs_rcv_cap -value true

    ### run route_opt
    # 多轮 不超过3
    route_opt
    # 修改option针对 不同方面 进行 power opt /crosstalk(xtalk) opt /hold + stepup /ccd enaable

    # route_opt
    # route_opt

    ## pt power recovery

    ### connect pg
    foreach {pin net} {VNW VDD VPW VSS VDDCE VDD VDDPE VDD VSSE VSS} {
        set pins [get_pins -quiet -hierarchical */$pin]
        if {[sizeof_collection $pins]} {connect_pg_net -net $net $pins}
    }
    connect_pg_net -all_blocks -automatic

    # route_opt 可能改变时钟和 IO 路径。存库和分角导出前再按最终布线刷新一次。
    # 单独重建场景后直接 write_sdc 曾把 DC 的固定 0.8 ns 带入两个角。
    compute_clock_latency -verbose

    ### save & quit
    save_block
    save_lib -all

}

### reports
report_scenarios > $report_dir/restored.rpt
# 向 PT 交付本次布局的场景约束，勿复用 DC SDC 或其他布局的时钟延迟。
# write_sdc 不保证导出乘法降额，交接时检查日志和 PT 分析条件。
write_sdc -scenario $setup_scenario -nosplit -output $report_dir/ss.sdc
write_sdc -scenario $hold_scenario -nosplit -output $report_dir/ff.sdc
report_timing -delay_type min -max_paths 100 -nosplit -path_type full_clock_expanded -significant_digits 5 > $report_dir/hold.rpt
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
# 8.7 仅做功耗对照，未注入活动时按默认活动估算。-force 不改变场景优化开关。
report_threshold_voltage_groups -nosplit > $report_dir/vt.rpt
foreach sc [list $setup_scenario $hold_scenario] {
    current_scenario $sc
    report_power -force -scenarios $sc -significant_digits 6 -nosplit > $report_dir/$sc.power.rpt
}
current_scenario $setup_scenario
cd $start_dir
puts ROUTE_OPT_DONE
