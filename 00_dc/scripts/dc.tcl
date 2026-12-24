
#****************************************************
date
set_app_var sh_continue_on_error false
set_host_options -max_cores [getenv DC_CORES]
report_host_options
#****************************************************

set fix_hold_switch 	            [getenv fix_hold_switch]
set exit_switch 	                [getenv exit_switch]
set area_switch  	                [getenv area_switch]
set power_switch  	                [getenv power_switch]
set ultra_switch 	                [getenv ultra_switch]
set gate_clock_switch               [getenv gate_clock_switch]
set high_switch  	                [getenv high_switch]
set read_rtl_switch                 [getenv read_rtl_switch]

#****************************************************

# Define working directory
set TOPDIR	            [sh pwd]

# Define RTL source files directory
set rtlDir 		        [getenv rtlDir]
set TOP_MODULE          [getenv TOP_MODULE]                                       

# Output&Reports files directory
set reportsDir          "$TOPDIR/rpts"
set outputsDir          "$TOPDIR/outputs"

set dataDir             "$TOPDIR/data"

# Design Compile system setting
# File lists use rtl/... relative to rtlDir. Bare config.h lives under rtl/.
set_app_var search_path [list . $rtlDir]
set list_dir [getenv DC_LIST_DIR]
set inc_list [file join $list_dir rtl_include.list]
if {[file size $inc_list] > 0} {
    set inc_fd [open $inc_list r]
    while {[gets $inc_fd inc_dir] >= 0} {
        set inc_dir [string trim $inc_dir]
        if {$inc_dir eq ""} {continue}
        set inc_path [file join $rtlDir $inc_dir]
        if {![file isdirectory $inc_path]} {error "Missing include directory: $inc_path"}
        lappend search_path $inc_path
    }
    close $inc_fd
} else {
    # Compatibility with projects using only the two source lists.
    lappend search_path $rtlDir/rtl
}
lappend search_path $dataDir/lib

#****************************************************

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

# set_app_var synthetic_library 	"dw_foundation.sldb" # 优化库

# # symbol library 用于图形化显示的符号库
# set_app_var symbol_library	"smic18io.sdb"
# lappend symbol_library	"smic18.sdb"


set_app_var target_library  "$stdcell_libs"
set_app_var link_library    "* $target_library $memory_libs $iopad_lib"
# set_app_var link_library    	"* $target_library $memory_libs $iopad_lib $synthetic_library"

# 生成带 guide_hier_map 指导 SVF 给 FM 用。
set_app_var hdlin_enable_hier_map true
#****************************************************



# specify directory for intermediate files from analyze
define_design_lib WORK -path WORK

# 输入 h 命令可以查看历史命令，默认保存100条历史命令
alias h history
history keep 100

# specify varibles
set_app_var hdlin_ff_always_sync_set_reset true
set_app_var write_name_nets_same_as_ports true

# reserve unused register
# set_app_var compile_seqmap_propagate_constants false
# set_app_var compile_delete_unloaded_sequential_cells false

# 设置高扇出网络的阈值和引脚电容
set_app_var high_fanout_net_threshold           60
set_app_var high_fanout_net_pin_capacitance     0.01

#****************************************************

if {$read_rtl_switch == "true"} {

    set_svf ${outputsDir}/${TOP_MODULE}_unmapped.svf

    # 保持 Verilog 在前，纯 V、纯 SV 和混合工程共用入口。
    foreach lang {verilog sverilog} {
        set sources [file join $list_dir rtl_${lang}.list]
        if {[file size $sources] == 0} {continue}
        if {![analyze -format $lang -lib WORK -vcs "-f $sources"]} {
            puts stderr "ERROR: analyze failed for $sources"
            exit 1
        }
    }
    elaborate $TOP_MODULE

    current_design $TOP_MODULE	

    if { [link] == 0 } {
        echo "Linking Error when deal with $TOP_MODULE"
        exit 1
    }
    set_verification_top
    # 为每个单元实例创建一个唯一的设计, 消除当前设计中多重实例化的层级
    uniquify
    if { [check_design] == 0 } {
        echo "Check Design Error when deal with $TOP_MODULE"
        exit 1
    }

    write -format ddc -hierarchy -output ${outputsDir}/${TOP_MODULE}_unmapped.ddc
    set_svf -off
    puts "DC_STAGE_DONE read"


    #****************************************************
    #  Finish and Quit
    #****************************************************
    if {$exit_switch == "true"} {
        exit
    }

} else {
    # 增加时钟门控的插入机会并减少设计中时钟门控单元的总数 搭配compile -gate_clock 和 compile_ultra -gate_clock
    set_app_var compile_clock_gating_through_hierarchy true

    set_svf 	${outputsDir}/${TOP_MODULE}.svf  -append

    #Read saved unmapped ddc file
    read_ddc  ${outputsDir}/${TOP_MODULE}_unmapped.ddc

    # # Define The Design Enviroment
    # set_min_library smic18io_line_ss_1p62v_2p97v_125c.db -min_version smic18io_line_ff_1p98v_3p63v_0c.db
    # set_operating_conditions -analysis_type bc_wc -min FF -max SS

    # set_min_library smic18_ss_1p62v_125c.db -min_version  smic18_ff_1p98v_0c.db
    # set_operating_conditions -analysis_type bc_wc -min ff_1p98v_0c -max ss_1p62v_125c

    # set_wire_load_mode  "segmented"
    # set_wire_load_model -name reference_area_10000000 -library smic18_ss_1p62v_125c


    # #****************************************************
    # # List of dont use cells. Avoiding scan and jk flip-flops, latches
    # #****************************************************
    # if 1 {
    # set_dont_use smic18_ss_1p62v_125c/FFSD*
    # set_dont_use smic18_ss_1p62v_125c/FFSED*
    # set_dont_use smic18_ss_1p62v_125c/FFJK*
    # set_dont_use smic18_ss_1p62v_125c/FFSJK*
    # set_dont_use smic18_ff_1p98v_0c/FFSD*
    # set_dont_use smic18_ff_1p98v_0c/FFSED*
    # set_dont_use smic18_ff_1p98v_0c/FFJK*
    # set_dont_use smic18_ff_1p98v_0c/FFSJK*
    # }

    # #****************************************************
    # # remove dont_use attribute
    # #****************************************************
    # if { $remove_tie_dont_use_switch == "true" } {
    #     set_attribute  [get_lib_cells smic18_ss_1p62v_125c/TIE*] dont_touch false
    #     set_attribute  [get_lib_cells smic18_ff_1p98v_0c/TIE*] dont_touch false

    #     set_attribute  [get_lib_cells smic18_ss_1p62v_125c/TIE*] dont_use false
    #     set_attribute  [get_lib_cells smic18_ff_1p98v_0c/TIE*] dont_use false
    # }
    
    current_design $TOP_MODULE
    set_verification_top
    #****************************************************
    # 读入约束
    source ${dataDir}/${TOP_MODULE}.tcl
    report_clock -nosplit >  ${reportsDir}/${TOP_MODULE}.clock.rpt
    #****************************************************


    #****************************************************
    # area and power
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
    #****************************************************


    #  Map and Optimize the design
    check_design

    #compile
    #avoid "assign"
    set_app_var verilogout_no_tri true
    set_app_var verilogout_equation false

    set_fix_multiple_port_nets -buffer_constants -all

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
    
    #  fix_hold_time
    if {$fix_hold_switch == "true"} {
        set_fix_hold [get_clocks *]
        compile -incremental -only_hold_time
    }
    

    # Restrict the VT swap to prescaler flops with the wider low pulse requirement.
    if {$TOP_MODULE eq "soc_pad_wrapper"} {
        set phase_ffs [get_cells -hierarchical -filter "ref_name == DRNQV2_12TR40 && full_name =~ *u_div_*/phase_reg*"]
        if {[sizeof_collection $phase_ffs] > 0} {
            set phase_alt [get_lib_cells */DRNQV2_12TL40]
            if {[sizeof_collection $phase_alt] != 1} {error "Ambiguous PUF replacement cell"}
            foreach_in_collection ff $phase_ffs {size_cell $ff $phase_alt}
        }
    }

    check_design  >  ${reportsDir}/${TOP_MODULE}.check_design.rpt
    check_timing -verbose >  ${reportsDir}/${TOP_MODULE}.check_timing.rpt

    #  Output Reports
    report_design       -nosplit >                  ${reportsDir}/${TOP_MODULE}.design.rpt
    report_port         -nosplit >                  ${reportsDir}/${TOP_MODULE}.port.rpt
    report_net          -nosplit >                  ${reportsDir}/${TOP_MODULE}.net.rpt
    report_timing_requirements -nosplit >           ${reportsDir}/${TOP_MODULE}.timing_requirements.rpt
    report_constraint   -nosplit -all_violators >   ${reportsDir}/${TOP_MODULE}.constraint.rpt
    report_timing       -nosplit >                  ${reportsDir}/${TOP_MODULE}.timing.rpt
    report_timing -delay min -nosplit -significant_digits 5 > ${reportsDir}/hold.rpt
    report_timing -delay max -nosplit -significant_digits 5 > ${reportsDir}/setup.rpt
    report_qor > ${reportsDir}/qor.rpt
    report_area -hierarchy > ${reportsDir}/area_hierarchy.rpt
    report_clock_gating > ${reportsDir}/clock_gating.rpt
    report_area         -nosplit >                  ${reportsDir}/${TOP_MODULE}.area.rpt
    report_power        -nosplit >                  ${reportsDir}/${TOP_MODULE}.power.rpt

    #  Change Naming Rule
    remove_unconnected_ports -blast_buses [find -hierarchy cell {"*"}]
    set_app_var bus_inference_style {%s[%d]}
    set_app_var bus_naming_style {%s[%d]}
    set_app_var hdlout_internal_busses true
    change_names -hierarchy -rule verilog

    define_name_rules name_rule \
        -type net \
        -allowed "A-Za-z0-9_[]" \
        -replacement_char "_" \
        -max_length 255 \
        -case_insensitive \
        -remove_internal_net_bus \
        -equal_ports_nets \
        -map {{"\\*cell\\*" "cell"}}
    define_name_rules name_rule \
        -type cell \
        -allowed "A-Za-z0-9_" \
        -replacement_char "_" \
        -max_length 255 \
        -case_insensitive \
        -remove_internal_net_bus \
        -equal_ports_nets \
        -map {{"\\*cell\\*" "cell"}}
    change_names -hierarchy -rules name_rule

    

    #  Output Results
    report_clock -nosplit > ${reportsDir}/clock_final.rpt
    check_timing -verbose > ${reportsDir}/check_timing_final.rpt
    write -format verilog -hierarchy -output    ${outputsDir}/${TOP_MODULE}.v
    write -format ddc -hierarchy -output        ${outputsDir}/${TOP_MODULE}.ddc
    write_sdf                                   ${outputsDir}/${TOP_MODULE}_post_dc.sdf
    write_sdc -nosplit                          ${outputsDir}/${TOP_MODULE}.sdc

    date

    set_svf -off

    #++++++++++++++++++++++++
    # THE END
    #++++++++++++++++++++++++
    set flag [sizeof_collection [get_cells -hier -filter "is_unmapped==true"]]
    if {$flag == 0} {
        puts "DC_STAGE_DONE compile"
    } else {
        puts stderr "ERROR: $flag unmapped cells"
        exit 1
    }

    #  Finish and Quit
    if {$exit_switch == "true"} {
        exit
    }
}

