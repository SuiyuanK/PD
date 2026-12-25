# 从 01_fm_post_dc 运行。FM 使用逻辑等价的 TT 视图，DC 的映射角不变。
set TOPDIR [pwd]
set rtlDir $::env(rtlDir)
set TOP_MODULE $::env(TOP_MODULE)
set base [file join $::env(DC_OUTPUTS) $TOP_MODULE]
source ../00_dc/scripts/rtl_paths.tcl
set rtl_dirs [rtl_search_dirs $rtlDir]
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

set_app_var synopsys_auto_setup true
set_app_var search_path [concat $rtl_dirs $search_path]
set_svf $base.svf
read_db $fm_libs
foreach lang $::env(DC_LANGS) {
    set files [file join $rtlDir rtl_${lang}.list]
    if {$lang eq "verilog"} {
        read_verilog -r -vcs "-f $files"
    } else {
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
exit 1
