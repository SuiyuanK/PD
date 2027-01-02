# FMR_ELAB-147 索引可能超出数组边界，可能导致仿真不匹配
# set_mismatch_message_filter -warn FMR_ELAB-147

#  BINARY:X：默认值。将参考设计中的未驱动引脚和网络视为 BINARY，实现
#          设计中的视为 X。如果任何匹配的参考比较点受到任何未驱动信号的控制，
#          此值会导致验证失败。
# 0:X：将参考设计中的未驱动引脚和网络视为 0，实现设计中的视为 X
#          （确保参考设计中的未驱动信号在实现中连接到 0）。
# set_app_var verification_set_undriven_signals 0:X

# 未解析的 Verilog 和 VHDL 设计引用将被转换为黑盒
# 旧版备选设置。缺库时先排查链接，避免自动将未知模块作为黑盒。
# set_app_var hdlin_unresolved_modules black_box

# 使用此变量可使 source 命令在搜索文件时使用 search_path 变量
# set_app_var sh_source_uses_search_path true

set TOPDIR [pwd]
# Define RTL source files directory
# 本阶段比较 DC 与 PR 逻辑网表。RTL 和 DC 的 SVF 仅在综合后验证阶段使用。
set TOP_MODULE $::env(TOP_MODULE)
set reference_netlist $::env(FM_REFERENCE)
set implementation_netlist $::env(FM_IMPLEMENTATION)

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

# 只检查文件，不执行 FM 命令。正式运行时再次检查解压后的实现网表。
foreach input [concat $fm_libs [list $reference_netlist $implementation_netlist]] {
    if {![file isfile $input] || ![file readable $input] || ![file size $input]} {
        puts stderr "Error: Missing or empty FM input: $input"
        exit 1
    }
}
puts "FM inputs: $TOP_MODULE, $reference_netlist -> $implementation_netlist, [llength $fm_libs] libraries"
if {$::env(FM_CHECK_ONLY) eq "1"} { exit 0 }

set_app_var synopsys_auto_setup true
# PR 后 FM（U-2022.12-SP1）。04 place_opt 将 128 路 PUF 投票计数门控合为 1 路。
# 在验证模型中还原时钟与使能关系，检查下游寄存器。门控锁存器不再独立比较。
# 换设计时核对 Clock-gate LAT 和 DFF 统计，不能按未匹配数量直接豁免。
# 对照实验可用下行替换 reverse_gating，两者同时设置时 reverse_gating 优先。
# set_app_var verification_clock_gate_hold_mode low
set_app_var verification_clock_gate_reverse_gating true
# 两侧共用 TT 逻辑库，避免仅在参考侧重复加载 data/verilog 下的仿真模型。
read_db $fm_libs
read_verilog -r $reference_netlist
set_top r:/WORK/$TOP_MODULE
read_verilog -i $implementation_netlist
set_top i:/WORK/$TOP_MODULE

match
if {[verify]} {
    date
    puts "FM_VERIFY_PASS"
    exit 0
}

date
puts "FM_VERIFY_FAILED"
report_unmatched
report_failing
# 对最近一次失败的验证运行诊断。默认情况下，此命令诊断实现设计。
diagnose
report_error_candidates
exit 1
