# 在 02_pr/ 的新 ICC2 会话执行。默认从 05 复制，已有结果先归档。
# PR_CTS_OPT_READBACK=1 只读检查已保存的 06，报告默认写入 rpts/cts_opt/readback。
# PR_CTS_OPT_READBACK_DIR 可指定新的回读报告目录，不覆盖旧报告。
# PR_CTS_WORK 可指定已有工作目录，隔离工具生成文件。两种模式均需同轮 04 的 Tie 清单。
set_app_var sh_continue_on_error false
### load setting
source scripts/00_common_design_settings.tcl

source scripts/04_tie_cells.tcl
set start_dir [pwd]
set work $start_dir
if {[info exists ::env(PR_CTS_WORK)]} {set work [file normalize $::env(PR_CTS_WORK)]}
if {![file isdirectory $work]} {error "Missing work directory: $work"}
set report_dir [file normalize ./rpts/cts_opt]
set tie_baseline [file normalize ./rpts/place_opt/tie_cells.rpt]
set tie_fanout_limit 16
if {![file isfile $tie_baseline] || ![file readable $tie_baseline] || ![file size $tie_baseline]} {error "Missing 04 Tie baseline: $tie_baseline"}

### open database
if {[info exists ::env(PR_CTS_OPT_READBACK)] && $::env(PR_CTS_OPT_READBACK) eq "1"} {
    set report_dir [file join $report_dir readback]
    if {[info exists ::env(PR_CTS_OPT_READBACK_DIR)]} {
        set report_dir [file normalize $::env(PR_CTS_OPT_READBACK_DIR)]
    }
    if {[file exists $report_dir]} {error "Existing readback: $report_dir"}
    open_lib ${nlib_dir}/${design}_06_cts_opt.nlib
    open_block $design -read
    file mkdir $report_dir
    cd $work
    current_scenario $setup_scenario
    report_scenarios > $report_dir/scenarios.rpt
    report_clock_balance_points -nosplit -significant_digits 6 > $report_dir/balance.rpt
    update_timing
    report_qor -summary -significant_digits 5 > $report_dir/qor.rpt
    puts "CLOCKS [sizeof_collection [get_clocks *]]"
    foreach c {ref_clk sys_clk cpu_clk} {
        foreach t {max min} {
            set p [get_timing_paths -to [get_clocks $c] -delay_type $t -max_paths 1]
            if {![sizeof_collection $p]} {error "Missing $c $t"}
            puts "AFTER $c $t [get_attribute $p slack] [get_object_name [get_attribute $p endpoint]]"
            report_timing -to [get_clocks $c] -delay_type $t -max_paths 5 -nosplit -path_type full_clock_expanded -significant_digits 5 > $report_dir/$c.$t.rpt
        }
    }
    report_timing -delay_type min -max_paths 100 -nosplit -path_type full_clock_expanded -significant_digits 5 > $report_dir/hold.rpt
    check_legality -verbose > $report_dir/legality.rpt
    check_pg_connectivity -check_std_cell_pins all -check_pad_pins one -write_connectivity_file $report_dir/pg_networks.rpt > $report_dir/pg.rpt
    # 回读时仅核查连接，PAD 前后对比在优化会话内完成。
    check_post_place_ties $tie_baseline $tie_fanout_limit $report_dir [place_pad_state]
    cd $start_dir
    puts CTS_OPT_READBACK_DONE
    return
}

if {![file isdirectory ${nlib_dir}/${design}_05_cts.nlib]} {error "Missing 05 CTS library"}
foreach target [list ${nlib_dir}/${design}_06_cts_opt.nlib $report_dir] {
    if {[file exists $target]} {error "Existing $target"}
}
file mkdir $report_dir
copy_lib -from_lib ${nlib_dir}/${design}_05_cts.nlib -to_lib ${nlib_dir}/${design}_06_cts_opt.nlib
current_lib ${design}_06_cts_opt.nlib
open_block ${design}
set pads_before [place_pad_state]

### initialize setting
source scripts/initialization_settings.tcl

### scenario ;  setup不能太多 hold 可以多一点 前者ss 后者ff (不是先进工艺)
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
# 只过滤 CTS 用途，保留普通 Setup 优化候选。
set_lib_cell_purpose -exclude cts [get_lib_cells */*]
set_lib_cell_purpose -include cts [get_lib_cells $cts_cells]

set_dont_touch [get_lib_cells $hold_fix_ref] false
set_attribute [get_lib_cells $hold_fix_ref] dont_use false
set_lib_cell_purpose -exclude hold [get_lib_cells */*] 
set_lib_cell_purpose -include hold [get_lib_cells $hold_fix_ref]

# Tie Cell 为逻辑输入提供固定的 0 或 1。enable_hvt_ties 调用见下方，
# 用于解除库单元的 dont_touch、dont_use 限制并允许优化器选用，命令本身不插入 Tie。
# VHSC40 的 *TIE* 会匹配 FILLTIE，选不到实际的 PULL0/1。
# 04_tie_cells.tcl 已在插入时临时放开 HVT 的 PULL0_12TH40 和 PULL1_12TH40。
# final_opto 报 OPT-200 表示优化器没有可用的 Tie 修复常量连接，不能据此判断已有 Tie 丢失。
# 先查优化后有无逻辑输入直连 VDD/VSS，复核原 Tie 负载与极性。若需修复，
# 在副本中按 04 的方式限定库和单元，核对 Z 脚功能、扇出及逻辑等价性。
# 默认开放 HVT PULL0/1。06.2 消除了 OPT-200，但 Setup WNS 从 -0.224 降到 -0.808 ns。
# 时序不一定改善，详细对照见 04_tie_cells.tcl。保留 Placement 的扇出上限。
enable_hvt_ties $tie_fanout_limit

set all_master_clocks [get_clocks -filter "is_virtual==false&&is_generated==false"]
set all_real_clocks [get_clocks -filter "is_virtual==false"]

### CTS NDR(Non-Default-Rules)
# 延续 05，只对功能主时钟设置 NDR，避免影响 PUF 环振。
if {[sizeof_collection [get_clocks -quiet ref_clk]] != 1} {error "Missing ref_clk"}
if {![sizeof_collection [get_routing_rules -quiet ndr_2w2s]]} {
    create_routing_rule ndr_2w2s -default_reference_rule -multiplier_width 2 -multiplier_spacing 2
}
set_clock_routing_rules -min_routing_layer M5 -max_routing_layer M7 -clocks [get_clocks ref_clk] -rules ndr_2w2s

cd $work
### post cts app options
set_app_options -name clock_opt.flow.enable_ccd -value false
set_app_options -name clock_opt.place.effort -value high
set_app_options -name clock_opt.place.congestion_effort -value high
set_app_options -name opt.common.user_instance_name_prefix -value "CLKOPT_"
set_app_options -name cts.common.user_instance_name_prefix -value "CCDOPT_"
report_scenarios > $report_dir/scenarios.rpt
report_clock_balance_points -nosplit -significant_digits 6 > $report_dir/before.balance.rpt
puts "CTS_DIR [get_app_option_value -name cts.common.directory_for_cts_generated_files] PWD [pwd]"
update_timing
report_qor -summary -significant_digits 4 > $report_dir/before.qor.rpt
foreach c {ref_clk cpu_clk sys_clk} {
    foreach t {max min} {
        set p [get_timing_paths -to [get_clocks $c] -delay_type $t -max_paths 1]
        if {![sizeof_collection $p]} {error "Missing $c $t"}
        puts "BEFORE $c $t [get_attribute $p slack]"
    }
}
### run clock opt
# 06.3 对照从这里暂时关闭 FF。before.qor.rpt 和存库后的报告仍按双角统计。
puts "PR_HOLD_START=$hold_start"
if {$hold_start eq "08"} {set_scenario_status $hold_scenario -active false}
report_scenarios > $report_dir/active.rpt
clock_opt -from final_opto -to final_opto
set_scenario_status $hold_scenario -active true
current_scenario $setup_scenario
report_scenarios > $report_dir/restored.rpt

report_clock_balance_points -nosplit -significant_digits 6 > $report_dir/after.balance.rpt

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
}

check_post_place_ties $tie_baseline $tie_fanout_limit $report_dir $pads_before
cd $start_dir
puts CTS_OPT_DONE

### how to fix remained setup
# 详见 README「06 CTS Opt 后仍有严重 Setup 违例时」。先看 full_clock_expanded 和相邻级 Hold。
# Bound 从布局阶段试起。手动偏斜在 05 建树前加载，重跑 05、06 后核对实际 CK 到达时间。
# 下方 ±150 指期望到达时间变化（ps）。原补偿为零时，提前试 -delay 0.150，推迟试 -delay -0.150。
# CCD 另做对照，注意 05、06 各自的显式开关。
# 以下为旧设计思路。当前时间单位 ns，150 ps 写 0.150，-clock 只选对应非生成时钟。
# 同一寄存器自反馈的 launch/capture 共用 CK，不能靠平移该 CK 修复。
#  a) bound startpoint and endpoint together
#  b) launch clock -150 
#  c) capture clock +150
#  set_clock_balance_points -modes [all_modes] -clock $all_real_clocks -delay 150 -balance_points dddddddddddddddddddddddddddddddd
#  d) enable ccd
#  重新CTS

