# PUF 预分频触发器替换，只允许唯一的 SS 映射单元。
set phase_ffs [get_cells -hierarchical -filter "ref_name == DRNQV2_12TR40 && full_name =~ *u_div_*/phase_reg*"]
if {[sizeof_collection $phase_ffs] > 0} {
    set phase_alt [get_lib_cells scc40nll_vhsc40_lvt_ss_v0p99_125c_basic/DRNQV2_12TL40]
    if {[sizeof_collection $phase_alt] != 1} {error "Ambiguous PUF replacement cell"}
    puts "PUF VT swap: [sizeof_collection $phase_ffs] flops -> [get_object_name $phase_alt]"
    foreach_in_collection ff $phase_ffs {size_cell $ff $phase_alt}
}
