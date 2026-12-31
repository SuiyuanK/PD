# clk PAD -> u_soc_top_ASIC/u_clk_divider_100m. Times in ns.
set Clk_list [list clk]
set Rst_list [list reset]
create_clock -name ref_clk -period 10.0 [get_ports clk]

set div_inst "u_soc_top_ASIC/u_clk_divider_100m"
set div_clk_in [get_pins ${div_inst}/clk_in]
# 从触发器 Q 建生成时钟。层级输出与 Q 之间可能插入时钟树单元，
# 旧 CPU 定义点曾漏算首级延迟。DC 展开后和映射后均需核对时钟源。
set sys_pin [get_pins ${div_inst}/clk_50m_reg/Q]
set cpu_pin [get_pins ${div_inst}/clk_33m_reg/Q]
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

# PAD 外部边沿假设与 PR 一致，避免 set_drive 0 和固定输入转换时间同时建模。
# set_clock_transition 单独描述理想时钟树。CTS 后核对传播时钟的实际边沿。
set_input_transition 0.30 [get_ports $Clk_list]
set_input_transition 0.50 [get_ports $Rst_list]

set_dont_touch_network  [all_clocks]
set_ideal_network       [get_ports "$Clk_list"]
set_ideal_network -no_propagate [get_nets -of [get_pins ${div_inst}/clk_50m]]
set_ideal_network -no_propagate [get_nets -of [get_pins ${div_inst}/clk_33m]]

# reset 高有效，直接异步复位分频器和 u_rst_sys，u_rst_cpu 由 sys_resetn 驱动。
# 不再理想化或冻结外部复位网，不对整个端口设置 false path 或 case_analysis。
# 缺少板级释放相位，暂用相对 ref_clk 上升沿 0 ns 的单点检查，覆盖 min/max。
# 这无法证明任意相位下的异步释放安全，尤其要复核分频器的 recovery/removal。
set_input_delay -clock ref_clk 0.0 [get_ports $Rst_list]
#****************************************************


set data_inputs [remove_from_collection [all_inputs] [get_ports "$Clk_list"]]
set data_inputs [remove_from_collection $data_inputs [get_ports "$Rst_list"]]
set output_ports [all_outputs]

# 工程假设，非板级规格。PBS4RN/PAD 自身 3.824 pF，库最小总负载 9.824 pF。
# 外接负载取模型下限，数据输入用固定转换时间，避免把片内 PAD 当作板外驱动。
set io_load_pf 6.0
set io_input_slew_ns 0.5
# 沿用 10 个库 fanout load 的数据端口预算，仅作用于输入及双向数据端口。
# 时钟由 CTS 处理，复位单独检查。不能把该值理解为全设计最多 10 个接收引脚。
set_max_fanout 10 $data_inputs
set_load $io_load_pf $output_ports
set_input_transition $io_input_slew_ns $data_inputs
puts "External IO assumptions: external load $io_load_pf pF, input transition $io_input_slew_ns ns"

#****************************************************

#路径分组。-from -to 优先级最大，-from 次之，-to 优先级最小
group_path -name reg2out -to [all_outputs]
#来自除去clk和rst之外的所有输入信号的路径
group_path -name in2reg -from $data_inputs
#除去clk和rst之外的所有输入信号到所有输出信号的路径
group_path -name in2out -from $data_inputs -to [all_outputs]

#****************************************************


# UART / USART: retain software mode selection and both pad directions.
proc uart_pin {pattern pins} {
    set cells [get_cells -hierarchical -filter "full_name =~ *uart0*regs*$pattern"]
    if {[sizeof_collection $cells] != 1} {error "Expected one UART cell for $pattern"}
    set p [get_pins -of_objects $cells -filter $pins]
    if {[sizeof_collection $p] != 1} {error "Expected one UART pin for $pattern"}
    return $p
}
set uart_ports [get_ports {UART_RX UART_TX}]
if {[sizeof_collection $uart_ports] != 2} {error "Missing UART pads"}
set uart_first [uart_pin {sync_flops*flop_0_reg*} {name == next_state || name == D}]
set_false_path -from $uart_ports -to $uart_first

# Teaching budgets (ns). Zero-offset reference for TX error sampling only
# after the exception above. This does not establish CDC safety.
set_input_delay -clock sys_clk 0.0 [get_ports UART_TX]
set_output_delay -clock sys_clk -max 10.0 $uart_ports
set_output_delay -clock sys_clk -min 0.0 $uart_ports

# Optional standalone steady-state USART analysis, e.g. uart_sclk_scenario 2 0.
# N = fi_di_reg, invert = mode_reg[3]. Count runs from 0 through N.
proc uart_sclk_scenario {n invert} {
    if {![string is integer -strict $n] || $n < 2 || $n > 255 || $invert ni {0 1}} {
        error "Expected fi_di_reg 2..255 and polarity 0 or 1"
    }
    set ck [uart_pin sclk_reg_reg {name == clocked_on || name == CK}]
    set rise [expr {2*($n/2)+1}]
    set edges [list $rise [expr {2*$n+1}] [expr {$rise+2*($n+1)}]]
    set opts {}
    if {$invert} {lappend opts -invert}
    set pad_i [get_pins -hierarchical -filter "full_name =~ *u_pad_uart_rx*gen_syn*u_pad/I"]
    if {[sizeof_collection $pad_i] != 1} {error "Expected one UART_RX pad data input"}
    create_generated_clock -name uart_sclk -source $ck -edges $edges {*}$opts $pad_i
}

# Provisional external SRAM budget.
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


