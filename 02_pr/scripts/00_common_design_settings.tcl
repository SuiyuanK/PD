### design information
set design              "soc_pad_wrapper"

# 07–09 已布线阶段。仅本设计启用这些外部边沿假设，单位 ns。
# 传播时钟的源端不能仅依赖 set_clock_transition。换板或有实测时更新。
set pr_input_slews {}
if {$design eq "soc_pad_wrapper"} {
    set pr_input_slews {clk 0.30 reset 0.50}
}
# 8.6.9 相接 PAD 无独立走线，默认 VR 会高估 RC。布线后才启用，避免 CTS 开销。
set pr_abut_as_routed true

proc pr_routed_io {} {
    global pr_input_slews pr_abut_as_routed setup_scenario
    set_app_options -name extract.abut_as_routed -value $pr_abut_as_routed
    foreach_in_collection sc [all_scenarios] {
        current_scenario [get_attribute $sc name]
        foreach {port slew} $pr_input_slews {
            set obj [get_ports -quiet $port]
            if {[sizeof_collection $obj] != 1} {error "Expected one IO port: $port"}
            set_input_transition $slew $obj
        }
    }
    current_scenario $setup_scenario
}

### gate level netlist files
set dc_outputs "../00_dc/outputs"
if {[info exists ::env(DC_OUTPUTS)]} {set dc_outputs $::env(DC_OUTPUTS)}
set import_netlist [file join $dc_outputs $design.v]

### scandef
set scandef_file        ""

### sdc files
# 先用 prepare_sdc.py --write 生成 PR 副本，禁止静默回退到旧版或 DC 原件。
set import_sdc [file join data ${design}.pr.sdc]
if {[info exists ::env(PR_SDC)]} {set import_sdc $::env(PR_SDC)}

### upf files
set golden_upf          ""

### tech files
set tech_tf             "data/techfile/milkyway/1P9M_2TM_ALPA2/sc12mc_tech.tf"

### ndm files
set ndm_files           ""
lappend ndm_files       "data/lib/ndm/scc40nll_vhsc40_hvt.ndm"
lappend ndm_files       "data/lib/ndm/scc40nll_vhsc40_lvt.ndm"
lappend ndm_files       "data/lib/ndm/scc40nll_vhsc40_rvt.ndm"
lappend ndm_files       "data/lib/ndm/SP40NLLD2RN_3P3V_V0p4.ndm"
lappend ndm_files       "data/lib/ndm/sram/RAMSP128X16.ndm"
lappend ndm_files       "data/lib/ndm/sram/RAMSP1024X16.ndm"
lappend ndm_files       "data/lib/ndm/sram/RAMSP2048X16.ndm"
lappend ndm_files       "data/lib/ndm/sram/RAMSP4096X16.ndm"
lappend ndm_files       "data/lib/ndm/sram/RAMTP128X16.ndm"
lappend ndm_files       "data/lib/ndm/sram/RAMTP1024X16.ndm"

### mapping files
set mapping_file        "data/techfile/milkyway/1P9M_2TM_ALPA2/stream_out_layer_map"


### lef files
set lef_files           ""
lappend lef_files       "data/lef/scc40nll_9lm_2tm.lef"
lappend lef_files       "data/lef/scc40nll_vhsc40_hvt_ant.lef"
lappend lef_files       "data/lef/scc40nll_vhsc40_lvt_ant.lef"
lappend lef_files       "data/lef/scc40nll_vhsc40_rvt_ant.lef"
lappend lef_files       "data/lef/SP40NLLD2RN_3P3V_V0p1_9MT_2TM.lef"
lappend lef_files       "data/lef/sram/RAMSP128X16.lef"
lappend lef_files       "data/lef/sram/RAMSP1024X16.lef"
lappend lef_files       "data/lef/sram/RAMSP2048X16.lef"
lappend lef_files       "data/lef/sram/RAMSP4096X16.lef"
lappend lef_files       "data/lef/sram/RAMTP128X16.lef"
lappend lef_files       "data/lef/sram/RAMTP1024X16.lef"

### PEX tech
set starrc_tech(cmax)       ""
set starrc_tech(cmin)       ""
set starrc_tech(normal)     ""
set icc2rc_tech(cmax)       "data/techfile/synopsys_tluplus/1P9M_2TM_ALPA2/CMAX.tluplus"
set icc2rc_tech(cmin)       "data/techfile/synopsys_tluplus/1P9M_2TM_ALPA2/CMIN.tluplus"
set icc2rc_tech(normal)     "data/techfile/synopsys_tluplus/1P9M_2TM_ALPA2/TYP.tluplus"
set itf_tluplus_map         "data/techfile/synopsys_tluplus/1P9M_2TM_ALPA2/tluplus.map"

#### scenarios of each step
# 当前仅有 func 模式。布局与建树以 SS 为主，CTS 后同时检查 FF Hold。
set setup_scenario func_ss0p99v125c_cmax
set hold_scenario  func_ff1p21vm40c_cmin

# 06 从 CTS Opt 开始启用 FF，08 延后到 Route Opt。06、07 必须使用相同设置。
# 延后时整个 FF 场景在优化/布线期间停用，连同该角的电容和转换时间检查。存库前恢复双角。
# soc_pad_wrapper 首轮 08 回读显示，06 起修的 Setup/Hold TNS 更接近零，但 Hold 违规端点更多。
set hold_start 06
if {[info exists ::env(PR_HOLD_START)]} {set hold_start $::env(PR_HOLD_START)}
if {$hold_start ni {06 08}} {error "PR_HOLD_START must be 06 or 08"}

### cells type settings
# filler from big to small
set fillers_ref             "*/F_FILL128_12TH40 */F_FILL64_12TH40 */F_FILL32_12TH40 */F_FILL16_12TH40 */F_FILL8_12TH40 */F_FILL4_12TH40 */F_FILL2_12TH40 */F_FILL1_12TH40"                            
set endcap_left             "*/F_FILL2_12TH40"
set endcap_right            "*/F_FILL2_12TH40"
set endcap_top              "*/F_FILL2_12TH40 */F_FILL1_12TH40"
set endcap_bottom           "*/F_FILL2_12TH40 */F_FILL1_12TH40"
set tapcell_ref             "*/FILLTIE3_12TH40"
set hold_fix_ref            "*/CLKBUFV10RQ_12TH40 */CLKBUFV10_12TH40 */CLKBUFV2_12TH40 */CLKBUFV3_12TH40 */CLKBUFV4RQ_12TH40 */CLKBUFV4_12TH40 */CLKBUFV5_12TH40 */CLKBUFV6RQ_12TH40 */CLKBUFV6_12TH40 */CLKBUFV7_12TH40 */CLKBUFV8RQ_12TH40 */CLKBUFV8_12TH40 */CLKBUFV10RQ_12TR40 */CLKBUFV10_12TR40 */CLKBUFV2_12TR40 */CLKBUFV3_12TR40 */CLKBUFV4RQ_12TR40 */CLKBUFV4_12TR40 */CLKBUFV5_12TR40 */CLKBUFV6RQ_12TR40 */CLKBUFV6_12TR40 */CLKBUFV7_12TR40 */CLKBUFV8RQ_12TR40 */CLKBUFV8_12TR40"
set cts_cells               "*/CLKBUFV10RQ_12TL40 */CLKBUFV10_12TL40 */CLKBUFV12RQ_12TL40 */CLKBUFV12_12TL40 */CLKBUFV16RQ_12TL40 */CLKBUFV16_12TL40 */CLKBUFV20RQ_12TL40 */CLKBUFV20_12TL40 */CLKBUFV24RQ_12TL40 */CLKBUFV24_12TL40 */CLKBUFV32_12TL40 */CLKBUFV4RQ_12TL40 */CLKBUFV4_12TL40 */CLKBUFV5_12TL40 */CLKBUFV6RQ_12TL40 */CLKBUFV6_12TL40 */CLKBUFV7_12TL40 */CLKBUFV8RQ_12TL40 */CLKBUFV8_12TL40 */CLKINV10_12TL40 */CLKINV12_12TL40 */CLKINV16_12TL40 */CLKINV20_12TL40 */CLKINV24_12TL40 */CLKINV32_12TL40 */CLKINV4_12TL40 */CLKINV5_12TL40 */CLKINV6_12TL40 */CLKINV7_12TL40 */CLKINV8_12TL40"
set decap_ref               "*/FDCAP128_12TH40 */FDCAP64_12TH40 */FDCAP32_12TH40 */FDCAP16_12TH40 */FDCAP8_12TH40 */FDCAP4_12TH40"
### nlib data dir
set nlib_dir                "nlib"

################################################
#END
################################################






