set_app_var sh_continue_on_error false
### load setting
source scripts/00_common_design_settings.tcl

### open database
# 保护已有的正式库及报告。重跑前先核实并成对移走，保留 03。
set report_dir [file normalize ./rpts/place_opt]
foreach target [list ${nlib_dir}/${design}_04_place_opt.nlib $report_dir] {
    if {[file exists $target]} {error "Archive existing $target before rerun"}
}
if {![file isdirectory ${nlib_dir}/${design}_03_power_routing.nlib]} {
    error "Missing Power Routing library for $design"
}
file mkdir $report_dir
copy_lib -from_lib ${nlib_dir}/${design}_03_power_routing.nlib -to_lib ${nlib_dir}/${design}_04_place_opt.nlib
current_lib ${design}_04_place_opt.nlib
open_block ${design}

### initialize setting
source scripts/initialization_settings.tcl

### scenario setup
source scripts/scenario_setup.tcl

# 输入和场景加载后，批处理可将临时产物放入独立目录，交互运行仍沿用原目录。
source scripts/04_tie_cells.tcl
set place_start_dir [pwd]
if {[info exists ::env(PR_PLACE_WORK)]} {cd $::env(PR_PLACE_WORK)}
report_utilization > $report_dir/utilization_before.rpt


### opt cell selection : TIE
# Tie Cell 给固定逻辑输入提供 0 或 1，例如门控的 TE 脚和寄存器的 D 脚。
# 本库要求经 PULL0/1 的 Z 脚驱动，避免输入直接接 VSS/VDD，提供 ESD 防护。
# 见 VHSC40 标准单元手册 PDF 第 14 页 PULL0/1 Cells。原始 Liberty 已设下列禁用属性，手册未说明原因。
# place_insert_ties 在插入时默认开放 HVT PULL0/1，完成后恢复属性。*TIE* 会误选 FILLTIE。
# HVT/RVT/LVT 的 PULL0/1 的 Z 脚分别为常量 0/1，NDM 中 dont_use 和 dont_touch 均为 true。
# 出现 OPT-200 时先核对手册与库用途，再在副本试插，复核 TE、D、IE、OEN 及等价性。


# 04.1 对照中上限 8 多用 450 个单元，时序无改善。普通和扫描输入统一用 16。
set tie_fanout_limit 16

### aap options
# report_app_options opt*prefix (place_opt*)
# The optimized added cell should be prefixed with "POPT_"
set_app_options -name opt.common.user_instance_name_prefix -value "POPT_"
set_app_options -name place_opt.final_place.effort -value "high"
# There is not much difference for less advanced processes
set_app_options -name place_opt.flow.clock_aware_placement -value "true"
set_app_options -name place_opt.flow.optimize_icgs -value "false"
set_app_options -name place_opt.flow.enable_ccd -value "false"
set_app_options -name place_opt.flow.merge_clock_gates -value "true"
set_app_options -name place_opt.place.congestion_effort -value "high"

# no scandef ---->>> true
set_app_options -name place.coarse.continue_on_missing_scandef -value "true"
# manually control density 
set_app_options -name place.coarse.congestion_driven_max_util -value 0.70
# 0.70 限制拥塞驱动 padding 后的整体利用率。下面单独控制局部密度。
# 原值 0.50 低于本版 59.33% 的初始利用率。T-2022.03 设为 0 并启用自动密度控制。
# set_app_options -name place.coarse.max_density -value 0.50
set_app_options -name place.coarse.auto_density_control -value true
set_app_options -name place.coarse.max_density -value 0.0
# under 16nm need true
set_app_options -name place.legalize.enable_advanced_legalizer -value "true"
# T-2022.03 没有独立的 cellmap 开关。其他版本仅在选项存在时启用。
if {[llength [get_app_options -quiet place.legalize.enable_advanced_legalizer_cellmap]]} {
    set_app_options -name place.legalize.enable_advanced_legalizer_cellmap -value "true"
}

set_app_options -name opt.area.effort -value "high"
set_app_options -name opt.common.enable_rde -value "high"
# set_app_options -name opt.common.max_net_length -value "1000"
set_app_options -name opt.timing.effort -value "high"
# set_app_options -name opt.tie_cell.max_fanout -value 16

# ### scandef
# remove_scan_def
# read_def $scandef_file

# ### group paths
# group_path -name reg2reg
# group_path -name reg2gating


### run placeopt
place_opt -from initial_place -to final_opto  ;# standard 
# create_placement -effort high -timing_driven -buffering_aware_timing_driven -congestion -congestion_effort high
# place_opt -from initial_place -to final_opto
# create_placement -effort high -congestion -congestion_effort high -incremental
# place_opt -from initial_drc -to final_opto

# initial_place
# initial_drc
# initial_opto
# final_place
# final_opto

### 04.1 在 final_opto 后插入 Tie，避免改变主布局的选库策略。
set tie_snapshot [place_insert_ties $tie_fanout_limit $report_dir]

### connect pg 
# 与 03 一致。无硬宏时跳过库中不存在的独立供电引脚，避免传入空集合。
foreach {pin net} {VNW VDD VPW VSS VDDCE VDD VDDPE VDD VSSE VSS} {
    set pins [get_pins -quiet -hierarchical */$pin]
    if {[sizeof_collection $pins]} {connect_pg_net -net $net $pins}
}
connect_pg_net -all_blocks -automatic

place_check_ties $tie_snapshot $tie_fanout_limit $report_dir
unset tie_snapshot

### save
save_block
save_lib -all

### check & reports
# 布局后开始检查标准单元供电，保留与 03 相同的 PAD 检查口径。
check_pg_connectivity -check_std_cell_pins all -check_pad_pins one \
    -write_connectivity_file $report_dir/pg_networks.rpt > $report_dir/check_pg_connectivity.rpt
check_legality -verbose > $report_dir/check_legality.rpt
check_mv_design > $report_dir/check_mv_design.rpt
report_qor -summary > $report_dir/report_qor.rpt
report_timing -nosplit -transition_time -capacitance -input_pins -nets -derate \
              -delay_type max -path_type full_clock_expanded -voltage -significant_digits 4 \
              -nworst 1 -physical -max_paths 100 \
              > $report_dir/report_timing.full.rpt
report_timing -nosplit -transition_time -capacitance -input_pins -nets -derate \
              -delay_type max -voltage -significant_digits 4 \
              -nworst 1 -physical -max_paths 100 \
              > $report_dir/report_timing.data.rpt
report_utilization > $report_dir/report_utilization.rpt
report_congestion -rerun_global_router > $report_dir/report_congestion.rpt ;#gui Global Route Congestion > blue is good    cell desnsity   hierarchy
# 04 只有 SS Setup 场景。直接用 -all_violators 还会查询 Hold，触发 UIC-058/057。
# 保留 Setup、电气和时钟规则检查。min_capacitance 是电气检查，与 Hold 的 min_delay 分开。
report_constraints -all_violators -max_delay -max_transition -max_capacitance \
    -min_capacitance -min_pulse_width -min_period > $report_dir/constraints.rpt
check_timing > $report_dir/check_timing.rpt
puts "UNPLACED [sizeof_collection [get_cells -physical_context -filter {physical_status == unplaced}]]"
cd $place_start_dir
