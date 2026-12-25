set fix_hold_switch 	            [getenv fix_hold_switch]
set area_switch  	                [getenv area_switch]
set power_switch  	                [getenv power_switch]
set ultra_switch 	                [getenv ultra_switch]
set gate_clock_switch               [getenv gate_clock_switch]
set high_switch  	                [getenv high_switch]

# DC 高扇出简化模型（方案 B），用于数据路径的负载和延迟估算。
# 沿用 DC X-2025.06-SP4 默认阈值 1000。负载数低于阈值时按库引脚电容计算，
# 达到阈值时使用简化模型。设为 0 可关闭简化。限制扇出另用 set_max_fanout。
set_app_var high_fanout_net_threshold           1000

# SMIC 40 nm 三套 SS 标准单元库的输入引脚电容中位数约 1.17～1.29 fF，
# 均值约 1.70～1.92 fF。取中间值 1.5 fF（0.0015 pF）作为工程初值。
# 简化引脚总电容 = (阈值 + 驱动引脚数) × 假设引脚电容，单驱动时为 1.5015 pF。
# 固定估值可能偏高或偏低，换库或设计后需复核。当前 DCache 的 127 个负载
# 在阈值 1000 下回读时未触发简化，该结果不能验证 1.5 fF 对高扇出网的适用性。
set_app_var high_fanout_net_pin_capacitance     0.0015

# 增加时钟门控的插入机会并减少设计中时钟门控单元的总数 搭配compile -gate_clock 和 compile_ultra -gate_clock
set_app_var compile_clock_gating_through_hierarchy true

# 每轮编译从原始 SVF 开始，避免累积上轮优化记录。
file copy -force \
    ${outputsDir}/${TOP_MODULE}_unmapped.svf \
    ${outputsDir}/${TOP_MODULE}.svf
set_svf ${outputsDir}/${TOP_MODULE}.svf -append

# SS 用于映射与最大延迟，FF 仅作为对应库的最小延迟版本。
foreach ss [concat $stdcell_libs $memory_libs $iopad_lib] {
    set ff [string map {
        ss_v0p99_125c ff_v1p21_-40c
        ss_V0p99_125C ff_V1p21_-40C
        ss_0p90v_0p90v_125c ff_1p21v_1p21v_m40c
    } $ss]
    if {$ss eq $ff || ![file isfile [file join $dataDir lib $ff]]} {
        error "Missing FF counterpart for $ss ($ff)"
    }
    set_min_library $ss -min_version $ff
}
list_libs > ${reportsDir}/libraries.rpt
read_ddc ${outputsDir}/${TOP_MODULE}_unmapped.ddc

current_design $TOP_MODULE
set_verification_top
source ${dataDir}/${TOP_MODULE}.tcl
report_clock -nosplit >  ${reportsDir}/${TOP_MODULE}.clock.rpt

if { $area_switch == "true" } {
    set_max_area     0
}
if { $power_switch == "true" } {
    # # 低功耗布局 需搭配compile_ultra -spg使用 降低设计的总翻转功耗
    # set_app_var power_low_power_placement true
    set_app_var compile_enable_total_power_optimization true
    set_max_total_power 0 uw
    # 动态功耗和漏电优化
    set_dynamic_optimization true
    set_leakage_optimization true
}

check_design

set_fix_multiple_port_nets -buffer_constants -all

set main_start [clock seconds]
if {$ultra_switch == "true"} {
    if {$gate_clock_switch == "true"} {
        compile_ultra -gate_clock
    } else {
        compile_ultra
    }
} else {
    if {$high_switch == "true"} {
        compile -map_effort high -boundary_optimization
    } else {
        compile -map_effort medium -boundary_optimization
    }
}

puts "DC_TIME main [expr {[clock seconds] - $main_start}]"
puts "DC_HOLD $fix_hold_switch"
#  fix_hold_time
if {$fix_hold_switch == "true"} {
    set hold_start [clock seconds]
    set_fix_hold [get_clocks *]
    compile -incremental -only_hold_time
    puts "DC_TIME hold [expr {[clock seconds] - $hold_start}]"
}

# 保存替换前的映射结果和对应 SVF，便于后处理失败时回读。
set checkpoint ${outputsDir}/${TOP_MODULE}_post_compile.ddc
write -format ddc -hierarchy -output $checkpoint
if {![file exists $checkpoint] || [file size $checkpoint] == 0} {
    error "Missing post-compile checkpoint"
}
set_svf -off
file copy -force ${outputsDir}/${TOP_MODULE}.svf ${outputsDir}/${TOP_MODULE}_post_compile.svf
set_svf ${outputsDir}/${TOP_MODULE}.svf -append
