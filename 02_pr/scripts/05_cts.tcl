set_app_var sh_continue_on_error false
### load setting
source scripts/00_common_design_settings.tcl

# 方案 A 不修改原始生成时钟或理想网络。按实际根部网负载与寄存器反馈分开复核。
proc divider_report {dir phase} {
    foreach freq {50 33} {
        set reg u_soc_top_ASIC_u_clk_divider_100m/clk_${freq}m_reg
        set q [get_pins $reg/Q]
        if {[sizeof_collection $q]!=1} {error "Review divider pin: $reg/Q"}
        set net [get_nets -physical_context -of_objects $q]
        report_net -verbose -significant_digits 6 $net > $dir/$phase.$freq.net.rpt
        # 二分频器检查 Q 到 D 反馈，三分频器检查计数器到 D 的路径。
        report_timing -to [get_pins $reg/D] -delay_type max -path_type full_clock_expanded \
            -nosplit -nets -transition_time -capacitance -input_pins -significant_digits 6 -max_paths 3 > $dir/$phase.$freq.timing.rpt
    }
}

# T-2022.03 在 route_clock 后原会话曾漏掉 CPU 分支。先正常运行并退出，
# 在新会话设 PR_CTS_READBACK=1，复核实际端点和 setup 路径后再交接 06。
if {[info exists ::env(PR_CTS_READBACK)] && $::env(PR_CTS_READBACK) eq "1"} {
    set report_dir [file normalize ./rpts/cts/readback]
    if {![file isdirectory ./rpts/cts] || [file exists $report_dir]} {error "Missing CTS run or readback reports already exist"}
    set fh [open ./rpts/cts/clock_count.txt r]
    set saved_clocks [string trim [read $fh]]
    close $fh
    open_lib ${nlib_dir}/${design}_05_cts.nlib
    open_block $design -read
    set start_dir [pwd]
    if {[info exists ::env(PR_CTS_WORK)]} {cd $::env(PR_CTS_WORK)}
    file mkdir $report_dir
    report_clocks > $report_dir/clocks.rpt
    report_clock_qor -type summary > $report_dir/report_clock_qor.summary.rpt
    update_timing
    if {[sizeof_collection [get_clocks *]] != $saved_clocks} {error "Clock count differs from Placement"}
    foreach c {ref_clk cpu_clk sys_clk} {
        set clock_obj [get_clocks $c]
        set paths [get_timing_paths -to $clock_obj -delay_type max -max_paths 1]
        if {![sizeof_collection $paths]} {error "No setup paths to $c after CTS readback"}
        puts "COVERAGE $c [get_attribute $clock_obj period] [get_attribute $paths slack] [get_object_name [get_attribute $paths endpoint]]"
    }
    # 校验 CK 脚实际时钟，避免仅靠时钟对象个数判断覆盖。
    set gates [get_cells -physical_context -filter {ref_name == CLKLANQV0_12TH40}]
    set ckpins [get_pins -physical_context -of_objects $gates -filter {name == CK}]
    if {![sizeof_collection $gates] || [sizeof_collection $ckpins] != [sizeof_collection $gates]} {
        error "Review ICG reference and CK pins"
    }
    array set gatecounts {}
    foreach_in_collection pin $ckpins {
        set cls [get_attribute -quiet $pin clocks]
        if {![sizeof_collection $cls]} {error "No clock at [get_object_name $pin]"}
        incr gatecounts([get_object_name $cls])
    }
    set fh [open $report_dir/gates.rpt w]
    foreach key [lsort [array names gatecounts]] {puts $fh "$key $gatecounts($key)"}
    close $fh
    divider_report $report_dir after
    report_qor -summary > $report_dir/after.qor.rpt
    report_power -force > $report_dir/after.power.rpt
    report_utilization > $report_dir/utilization.rpt
    report_clock_qor -type level > $report_dir/levels.rpt
    # summary 已包含各树中继数量与面积。
    # 全部时钟进入汇总。只对主功能树输出详细报告，避免数百组 RO 文件。
    foreach_in_collection clk [get_clocks {ref_clk sys_clk cpu_clk}] {
        set clk_name [get_object_name $clk]
        report_clock_qor -clocks $clk -type latency > $report_dir/report_${clk_name}_qor.latency.rpt
        report_clock_qor -clocks $clk -type local_skew -largest 1000 > $report_dir/report_${clk_name}_qor.local_skew.rpt
        report_timing -to $clk -delay_type max -path_type full_clock_expanded -nets -nosplit -capacitance \
            -transition_time -significant_digits 6 -max_paths 5 > $report_dir/$clk_name.setup.rpt
    }
    foreach_in_collection scenario [all_scenarios] {
        set sce_name [get_attribute $scenario name]
        foreach rule {max_transition max_capacitance max_delay min_pulse_width} {
            report_constraints -scenarios $sce_name -$rule -all_violators -significant_digits 5 \
                -verbose > $report_dir/report_constraint.$rule.$sce_name.rpt
        }
    }
    check_timing > $report_dir/check_timing.rpt

    cd $start_dir
    puts CTS_READBACK_DONE
    return
}

### open database
set report_dir [file normalize ./rpts/cts]
foreach target [list ${nlib_dir}/${design}_05_cts.nlib $report_dir] {
    if {[file exists $target]} {error "Archive existing $target before rerun"}
}
if {![file isdirectory ${nlib_dir}/${design}_04_place_opt.nlib]} {error "Missing 04 Placement library"}
file mkdir $report_dir
copy_lib -from_lib ${nlib_dir}/${design}_04_place_opt.nlib -to_lib ${nlib_dir}/${design}_05_cts.nlib
current_lib ${design}_05_cts.nlib
open_block ${design}

### initialize setting
source scripts/initialization_settings.tcl

### scenario setup ; 传统CTS不怎么关心timing 只看clk的约束
source scripts/scenario_setup.tcl


### lib cell purpose (choose CTS cell)
# 用LVT的CLKBUF 不要小的 all ICG INV
# 列表仅含 LVT 时钟缓冲器与反相器，逐项核对，已有 ICG 另查门控时序。
foreach pattern $cts_cells {
    if {[sizeof_collection [get_lib_cells -quiet $pattern]] != 1} {error "Check CTS library cell $pattern"}
}
set_dont_touch [get_lib_cells $cts_cells] false
set_attribute [get_lib_cells $cts_cells] dont_use false
set_lib_cell_purpose -exclude cts [get_lib_cells */*]
set_lib_cell_purpose -include cts [get_lib_cells $cts_cells]

set functional_master [get_clocks ref_clk]
set all_real_clocks [get_clocks -filter "is_virtual==false"]

# 当前分频器产生两个功能时钟。PUF 环振及计数器仍保留自身时钟，不套用功能树的 NDR。
set system_clocks [get_clocks {ref_clk sys_clk cpu_clk}]
if {[sizeof_collection $system_clocks] != 3} {error "Review system clocks"}
set start_dir [pwd]
if {[info exists ::env(PR_CTS_WORK)]} {cd $::env(PR_CTS_WORK)}

set saved_clocks [sizeof_collection [get_clocks *]]
report_clocks > $report_dir/clocks.rpt
update_timing
divider_report $report_dir before
report_qor -summary > $report_dir/before.qor.rpt
report_power -force > $report_dir/before.power.rpt

### clock tree options
# 一般不同clk分着 不看generated clk
# T-2022.03 对 generated clock 报 CTS-022。功能树按 ref_clk 设置，单独报告 CPU 和系统分支。
# latency的10-20% (ps)
# 上述为旧经验。当前单位为 ns，0.050 ns = 50 ps，0.500 ns = 500 ps。
set_clock_tree_options -clocks $functional_master -target_skew 0.050
# 不管做一次 看看 latency有多少
set_clock_tree_options -clocks $functional_master -target_latency 0.500

### CTS NDR(Non-Default-Rules)
create_routing_rule ndr_2w2s -default_reference_rule -multiplier_width 2 -multiplier_spacing 2

set_clock_routing_rules -min_routing_layer M5 -max_routing_layer M7 -clocks $functional_master -rules ndr_2w2s

### fix remained setup
# set_clock_tree_balance_point -modes [all_modes] -clock $all_real_clocks  -delay 0.43246 -balance_points [get_pin u_sram_array_u_sram_0/CLK]
# set_clock_tree_balance_point -modes [all_modes] -clock $all_real_clocks  -delay 0.43246 -balance_points [get_pin u_sram_array_u_sram_1/CLK]

# 严重 Setup 违例的回跑入口，详见 README「06 CTS Opt 后仍有严重 Setup 违例时」。
# 依据首轮 06 报告，在 04 副本上于此处加载已核实的本设计平衡点，再重跑 05、06。
# 旧文件的自动生成条件未证实。没有文件时可手写 set_clock_balance_points。
# 旧 image 设计专用的 SRAM 平衡点。换设计先按实例核实，不能直接加载。
# source scripts/clock_auto_exceptions.tcl

### app options
# cts clock_opt  ccd false
set_app_options -name cts.optimize.enable_local_skew   -value true
set_app_options -name cts.compile.enable_local_skew    -value true
set_app_options -name cts.compile.enable_global_route  -value true
set_app_options -name clock_opt.flow.enable_ccd        -value false
set_app_options -name cts.common.user_instance_name_prefix  -value "CTS_"


### CTS DRV
# 原注释 7% (pf) 频率差距过大需要单独set
# transition 的单位为 ns。0.460 为旧脚本初始上限，未按 PUF 周期推导。
set_max_transition -corner [current_corner] -clock_path 0.460 $system_clocks


report_clock_tree_options > $report_dir/options.rpt
report_clock_routing_rules > $report_dir/routing_rules.rpt
check_clock_trees > $report_dir/check_clock_trees.rpt
### run CTS command
clock_opt -from build_clock -to route_clock
# or
# synthesize_clock_trees
# synthesize_clock_trees -routed_clock_stage detail

### connect pg 
foreach {pin net} {VNW VDD VPW VSS VDDCE VDD VDDPE VDD VSSE VSS} {
    set pins [get_pins -quiet -hierarchical */$pin]
    if {[sizeof_collection $pins]} {connect_pg_net -net $net $pins}
}
connect_pg_net -all_blocks -automatic

set_propagated_clock [get_clocks -filter "is_virtual==false"]
### save & quit
save_block
save_lib -all

### reports

# 05 为单一 SS 场景，传播时钟后检查，不将未启用的 Hold 记为通过。
# 时序、功耗和时钟树报告由上方独立回读流程生成。
check_legality -verbose > $report_dir/check_legality.rpt
check_pg_connectivity -check_std_cell_pins all -check_pad_pins one \
    -write_connectivity_file $report_dir/pg_networks.rpt > $report_dir/check_pg_connectivity.rpt
report_congestion -rerun_global_router > $report_dir/congestion.rpt
set fh [open $report_dir/clock_count.txt w]
puts $fh $saved_clocks
close $fh
cd $start_dir
puts CTS_DONE
