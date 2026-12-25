# 在独立会话回读检查点时也使用相同的网表格式。
set_app_var verilogout_no_tri true
set_app_var verilogout_equation false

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
# 所有设计变换和重命名已完成。在写文件前结束 SVF，避免 FM 2022
# 解析 DC 2025 写出的网表文件元数据时发生 guide_file_info CMD-007。
set_svf -off

#  Output Results
report_clock -nosplit > ${reportsDir}/clock_final.rpt
check_timing -verbose > ${reportsDir}/check_timing_final.rpt
write -format verilog -hierarchy -output    ${outputsDir}/${TOP_MODULE}.v
write -format ddc -hierarchy -output        ${outputsDir}/${TOP_MODULE}.ddc
write_sdf                                   ${outputsDir}/${TOP_MODULE}_post_dc.sdf
write_sdc -nosplit                          ${outputsDir}/${TOP_MODULE}.sdc

date

set flag [sizeof_collection [get_cells -hier -filter "is_unmapped==true"]]
if {$flag == 0} {
    puts "DC_STAGE_DONE compile"
} else {
    puts stderr "ERROR: $flag unmapped cells"
    exit 1
}
