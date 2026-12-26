# 从 01_fm_post_dc 运行。FM 使用逻辑等价的 TT 视图，DC 的映射角不变。
set TOPDIR [pwd]
# Define RTL source files directory
set rtlDir $::env(rtlDir)
set TOP_MODULE $::env(TOP_MODULE)
set base [file join $::env(DC_OUTPUTS) $TOP_MODULE]
source ../00_dc/scripts/rtl_paths.tcl
set rtl_dirs [rtl_search_dirs $rtlDir]
#这里的lib 从dc的ss换成了tt max换成了typ
set fm_libs [list   ${TOPDIR}/data/lib/scc40nll_vhsc40_hvt_tt_v1p1_25c_basic.db    \
                ${TOPDIR}/data/lib/scc40nll_vhsc40_lvt_tt_v1p1_25c_basic.db    \
                ${TOPDIR}/data/lib/scc40nll_vhsc40_rvt_tt_v1p1_25c_basic.db    \
                ${TOPDIR}/data/lib/RAMSP128X16_tt_1p20v_1p20v_25c.db           \
                ${TOPDIR}/data/lib/RAMSP1024X16_tt_1p20v_1p20v_25c.db          \
                ${TOPDIR}/data/lib/RAMSP2048X16_tt_1p20v_1p20v_25c.db          \
                ${TOPDIR}/data/lib/RAMSP4096X16_tt_1p20v_1p20v_25c.db          \
                ${TOPDIR}/data/lib/RAMTP128X16_tt_1p20v_1p20v_25c.db           \
                ${TOPDIR}/data/lib/RAMTP1024X16_tt_1p20v_1p20v_25c.db          \
                ${TOPDIR}/data/lib/SP40NLLD2RN_3P3V_V0p4_tt_V1p10_25C.db   ]

foreach input [concat $fm_libs [list $base.v $base.svf]] {
    if {![file isfile $input] || ![file readable $input] || ![file size $input]} {
        error "Missing or empty FM input: $input"
    }
}
if {[info exists ::env(FM_CHECK_ONLY)] && $::env(FM_CHECK_ONLY) eq "1"} {
    puts "FM inputs: $base.v $base.svf, [llength $fm_libs] libraries, RTL $::env(DC_LANGS)"
    exit 0
}

# 原脚本的备选设置，以下命令均未启用。默认值需结合 FM 版本和自动设置复核。
# FMR_ELAB-147 索引可能超出数组边界，可能导致仿真不匹配
# set_mismatch_message_filter -warn FMR_ELAB-147

#  BINARY:X：默认值。将参考设计中的未驱动引脚和网络视为 BINARY，实现
#          设计中的视为 X。如果任何匹配的参考比较点受到任何未驱动信号的控制，
#          此值会导致验证失败。
# 0:X：将参考设计中的未驱动引脚和网络视为 0，实现设计中的视为 X
#          （确保参考设计中的未驱动信号在实现中连接到 0）。
# set_app_var verification_set_undriven_signals 0:X

# 未解析的 Verilog 和 VHDL 设计引用将被转换为黑盒
# set_app_var hdlin_unresolved_modules black_box

set_app_var synopsys_auto_setup true
# 旧版脚本另设了以下开关，当前仅显式设置 search_path。
# 使用此变量可使 source 命令在搜索文件时使用 search_path 变量
# set_app_var sh_source_uses_search_path true
set_app_var search_path [concat $rtl_dirs $search_path]
set_svf $base.svf
read_db $fm_libs
foreach lang $::env(DC_LANGS) {
    set files [file join $rtlDir rtl_${lang}.list]
    if {$lang eq "verilog"} {
        read_verilog -r -vcs "-f $files"
    } else {
        # 如果有sv
        read_sverilog -r -vcs "-f $files"
    }
}
set_top r:/WORK/$TOP_MODULE
read_verilog -i $base.v
set_top i:/WORK/$TOP_MODULE
match
if {[verify]} {
    puts "FM_VERIFY_PASS"
    exit 0
}
puts "FM_VERIFY_FAILED"
report_unmatched
report_failing

# 旧版失败分支还调用了 diagnose，当前仅输出上述报告。
# 对最近一次失败的验证运行诊断。默认情况下，此命令诊断实现设计。
# diagnose
exit 1
