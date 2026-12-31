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
# 高有效外部复位的下降沿对应释放。检查是否真正报告 recovery/removal，
# 空报告不能视为通过。同步器输出另起路径，仍需结合全设计时序检查。
if {$TOP_MODULE eq "soc_pad_wrapper"} {
    foreach delay {max min} {
        report_timing -fall_from [get_ports reset] -delay_type $delay -max_paths 10 -nosplit \
            -significant_digits 5 > ${reportsDir}/reset_release_$delay.rpt
    }
}
report_qor > ${reportsDir}/qor.rpt
report_area -hierarchy > ${reportsDir}/area_hierarchy.rpt
report_clock_gating > ${reportsDir}/clock_gating.rpt
report_area         -nosplit >                  ${reportsDir}/${TOP_MODULE}.area.rpt
report_power        -nosplit >                  ${reportsDir}/${TOP_MODULE}.power.rpt

# Count instances after PUF replacement, using this library's VT suffixes.
set leaves [get_cells -hierarchical -filter "is_hierarchical == false"]
foreach vt {H R L} {
    set count [sizeof_collection [filter_collection $leaves "ref_name =~ *_12T${vt}40"]]
    puts "DC_VT ${vt}VT $count"
}
puts "DC_LEAVES [sizeof_collection $leaves]"
unset leaves
