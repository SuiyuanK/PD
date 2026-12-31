# 两阶段共用的环境、库与展开选项。
set_host_options -max_cores [getenv DC_CORES]
report_host_options
set TOPDIR [pwd]
set TOP_MODULE [getenv TOP_MODULE]
# DC X-2025.06-SP4 手册中该变量默认 false。两阶段均在加载库前打开，
# 使综合与时序报告检查库内已有的异步复位恢复/移除弧。其他设计按各自模式决定。
if {$TOP_MODULE eq "soc_pad_wrapper"} {
    set_app_var enable_recovery_removal_arcs true
    puts "DC enable_recovery_removal_arcs=[get_app_var enable_recovery_removal_arcs]"
}
set rtlDir [getenv rtlDir]
set reportsDir "$TOPDIR/rpts"
set outputsDir "$TOPDIR/outputs"
set dataDir "$TOPDIR/data"
source ./scripts/rtl_paths.tcl
set_app_var search_path [concat [list .] [rtl_search_dirs $rtlDir] [list $dataDir/lib]]

# stdcell
set stdcell_libs "
scc40nll_vhsc40_hvt_ss_v0p99_125c_basic.db
scc40nll_vhsc40_lvt_ss_v0p99_125c_basic.db
scc40nll_vhsc40_rvt_ss_v0p99_125c_basic.db"

# memory
set memory_libs "
RAMSP128X16_ss_0p90v_0p90v_125c.db
RAMSP1024X16_ss_0p90v_0p90v_125c.db
RAMSP2048X16_ss_0p90v_0p90v_125c.db
RAMSP4096X16_ss_0p90v_0p90v_125c.db
RAMTP128X16_ss_0p90v_0p90v_125c.db
RAMTP1024X16_ss_0p90v_0p90v_125c.db"

# iopad
set iopad_lib "
SP40NLLD2RN_3P3V_V0p4_ss_V0p99_125C.db"
set_app_var target_library  "$stdcell_libs"
set_app_var link_library    "* $target_library $memory_libs $iopad_lib"

# 生成带 guide_hier_map 指导 SVF 给 FM 用。
set_app_var hdlin_enable_hier_map true
define_design_lib WORK -path WORK
set_app_var hdlin_ff_always_sync_set_reset true
set_app_var write_name_nets_same_as_ports true
