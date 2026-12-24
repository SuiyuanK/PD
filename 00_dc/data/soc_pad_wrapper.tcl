# clk PAD -> u_soc_top_ASIC/u_clk_divider_100m. Times in ns.
set Clk_list [list clk]
set Rst_list [list reset]
create_clock -name ref_clk -period 10.0 [get_ports clk]

set div_inst "u_soc_top_ASIC/u_clk_divider_100m"
set div_clk_in [get_pins ${div_inst}/clk_in]
set sys_pin [get_pins ${div_inst}/clk_50m]
set cpu_pin [get_pins ${div_inst}/clk_33m]
foreach pin [list $div_clk_in $sys_pin $cpu_pin] {
    if {[sizeof_collection $pin] != 1} {
        error "Missing or ambiguous clock pin under $div_inst"
    }
}

# Both clocks rise on the first reference rising edge after reset release.
# System: 50 MHz, high 10 ns / low 10 ns.
create_generated_clock -name sys_clk -source $div_clk_in -divide_by 2 $sys_pin
# CPU: 100/3 MHz, high 10 ns / low 20 ns.
create_generated_clock -name cpu_clk -source $div_clk_in -edges {1 3 7} $cpu_pin

set main_clks [get_clocks {ref_clk sys_clk cpu_clk}]
set_clock_uncertainty 0.30 $main_clks
set_clock_transition 0.30 $main_clks

# Keep the five physical stages and prescaler pins across compile_ultra.
# Provisional SS synthesis target. Recharacterize over PVT after routing.
set ro_cells [get_cells -hierarchical -filter "ref_name =~ ring_oscillator*"]
set ro_divs [get_cells -hierarchical -filter "ref_name =~ ro_prescaler4*"]
set ro_stages [get_cells -hierarchical -filter "ref_name =~ tee_ro_gate* || ref_name =~ tee_ro_inv*"]
set ro_cmps [get_cells -hierarchical -filter "ref_name =~ ro_pair_comparator*"]
if {[sizeof_collection $ro_cells] != 256 || [sizeof_collection $ro_divs] != 256 ||
    [sizeof_collection $ro_stages] != 1280 || [sizeof_collection $ro_cmps] != 128} {
    error "Unexpected PUF hierarchy. Rebuild the unmapped DDC from current RTL."
}
foreach objs [list $ro_cells $ro_divs $ro_stages $ro_cmps] {
    set_ungroup $objs false
    set_boundary_optimization $objs false
}
set coarse [get_cells -hierarchical -filter "ref_name =~ ro_coarse_counter*"]
if {[sizeof_collection $coarse] != 256} {error "Expected 256 PUF counters"}
set_ungroup $coarse false
set_boundary_optimization $coarse false
set ro_idx 0
foreach_in_collection div $ro_divs {
    set src [get_pins -of_objects $div -filter "name == ro"]
    set msb [get_pins -of_objects $div -filter "name == div4"]
    set dst [get_pins -of_objects [get_nets -of_objects $msb] -filter "name == clk"]
    if {[sizeof_collection $dst] != 1} {error "Missing coarse counter clock"}
    create_clock -name ro_$ro_idx -period 0.52 $src
    # Rising on pulse 2, falling on pulse 4. Coarse counter uses falling edges.
    create_generated_clock -name ro_div4_$ro_idx -source $src -edges {3 7 11} $dst
    incr ro_idx
}
# Pre-CTS assumptions, ns. Keep the main clock budgets separate.
set puf_clks [get_clocks ro_*]
set puf_fast [remove_from_collection $puf_clks [get_clocks ro_div4_*]]
set_clock_transition 0.10 $puf_clks
set_clock_uncertainty -setup 0.10 $puf_fast
set_clock_uncertainty -setup 0.30 [get_clocks ro_div4_*]
set_clock_uncertainty -hold 0.03 $puf_clks

# ARM releases clear one system period before RO startup. Voting occurs
# after stop. Reserve half a 20 ns cycle for settling in each direction.
foreach {puf_from puf_to} [list $puf_clks [get_clocks sys_clk] [get_clocks sys_clk] $puf_clks] {
    set_max_delay 10 -from $puf_from -to $puf_to
    set_min_delay 0 -from $puf_from -to $puf_to
}

set_clock_latency 0.8 [all_clocks]

set_drive 0	            [get_ports "$Rst_list"]
set_drive 0 	        [get_ports "$Clk_list"]

set_dont_touch_network  [all_clocks]
set_ideal_network       [get_ports "$Clk_list"]
set_ideal_network -no_propagate [get_nets -of [get_pins ${div_inst}/clk_50m]]
set_ideal_network -no_propagate [get_nets -of [get_pins ${div_inst}/clk_33m]]

set_dont_touch_network               [get_ports "$Rst_list"]
set_ideal_network       [get_ports "$Rst_list"]


set_false_path -from [get_ports "$Rst_list"]
# case_analysis
set_case_analysis 0 [get_ports "$Rst_list"]
#****************************************************


set input_ports [all_inputs]
set data_inputs [remove_from_collection $input_ports [get_ports "$Clk_list"]]
set data_inputs [remove_from_collection $data_inputs [get_ports "$Rst_list"]]
set output_ports [all_outputs]

set MAX_LOAD	[load_of scc40nll_vhsc40_hvt_ss_v0p99_125c_basic/NAND2BV4_12TH40/A1]

set_max_fanout 10 $input_ports
set_max_capacitance [expr $MAX_LOAD*15] [get_designs *]
set_load [expr $MAX_LOAD*15] [all_outputs]

# 输入PAD
set_driving_cell -lib_cell PISRN $data_inputs

#****************************************************

#路径分组。-from -to 优先级最大，-from 次之，-to 优先级最小
group_path -name reg2out -to [all_outputs]
#来自除去clk和rst之外的所有输入信号的路径
group_path -name in2reg -from $data_inputs
#除去clk和rst之外的所有输入信号到所有输出信号的路径
group_path -name in2out -from $data_inputs -to [all_outputs]

#****************************************************


# Provisional external SRAM budget only. UART is asynchronous.
# Replace with board and SRAM timing before signoff.
set ram_data [get_ports {base_ram_data[*] ext_ram_data[*]}]
set ram_outputs [get_ports {base_ram_* ext_ram_*}]
set_input_delay 10.5 -max -clock sys_clk $ram_data
set_input_delay 9.5 -min -clock sys_clk $ram_data
set_output_delay 10.5 -max -clock sys_clk $ram_outputs
set_output_delay 9.5 -min -clock sys_clk $ram_outputs

# 7-10%
set_max_transition 1 -clock_path [get_clocks ref_clk]
set_max_transition 2 -clock_path [get_clocks sys_clk]
set_max_transition 3 -clock_path [get_clocks cpu_clk]

# 20 25 ...%
set_max_transition 2 -data_path [get_clocks ref_clk]
set_max_transition 4 -data_path [get_clocks sys_clk]
set_max_transition 6 -data_path [get_clocks cpu_clk]

# 5%-10% 值为0.1到2.0
set_timing_derate -early 0.95 -cell_delay -net_delay
set_timing_derate -late  1.05 -cell_delay -net_delay
#****************************************************


# don't touch all IO PAD cells
set IO_PAD_CELLS [get_cells -hier -filter "ref_name == PISRN || ref_name == PBS4RN"]

if {[sizeof_collection $IO_PAD_CELLS] == 0} {
    echo "WARNING: No IO PAD cells found. Please check PAD ref_name or hierarchy."
} else {
    set_dont_touch $IO_PAD_CELLS
}


