### load setting
### initialize setting
# 由编号阶段入口加载公共配置并初始化一次，避免重复执行 PG 和工艺设置。

#-------------------------------------------
# Scenario Stup
#-------------------------------------------
### Scenario = mode + corner
# mode = SDC 
# corner = lib_corner(PVT) + rc_coner(rc_variation + temp)
# mode_libcorner_rcconer

# 需先加载 scenario_setup.tcl。两个角共用 func 模式，时钟、例外及路径组只定义一次。
# 由 ICC2 导出同一份约束中的场景和角点数据，排除 SS 电压及工艺条件。
# 若以后各角采用不同的 IO 预算或降额，应改用对应角的专用约束。
current_scenario $setup_scenario
file mkdir ../tmp
set shared_sdc [file join ../tmp "pr_scenario_[pid]_[clock clicks].sdc"]
write_sdc -scenario $setup_scenario -nosplit -exclude {clock clock_group exception path_group case_analysis ideal_network pvt pvt_dynamic} -output $shared_sdc

create_corner ff1p21vm40c_cmin
create_scenario -mode func -corner ff1p21vm40c_cmin -name $hold_scenario

current_mode func
current_corner ff1p21vm40c_cmin
current_scenario $hold_scenario

### rc tech
# name 
read_parasitic_tech -tlup $icc2rc_tech(cmin) -layermap $itf_tluplus_map -name minTLU
### SDC
source $shared_sdc
file delete $shared_sdc
unset shared_sdc

### PVT conditions
# get_libs report_lib XXXX
# get_nets -physical_context -filter net_type==power||net_type==ground  ------>>>>> {VDD VSS}
set_process_number -corners [current_corner] 1.21
set_process_label  -corners [current_corner] ff
set_voltage -object_list {VDD} 1.21
set_voltage -object_list {VSS} 0
set_temperature -corners [current_corner] -40
set_parasitic_parameters -corners [current_corner] -late_spec minTLU  -early_spec minTLU


# SDC 都有约束 就不重复设置了

# ### boundary constraints
# #  Half of the clk cycle (3.3ns)          report_units
# set input_ports [all_inputs]
# set data_inputs [remove_from_collection $input_ports [get_ports [get_attribute [get_clocks] sources -quiet]]]
# set_input_delay 3.6 -max $data_inputs
# set_input_delay 3.0 -min $data_inputs

# # no output clk
# set output_ports [all_outputs]
# set_output_delay 3.6 -max $output_ports
# set_output_delay 3.3 -min $output_ports

# # get_lib_cells *BUF*4*RVT  
# # Set the driving capacity of $data_inputs to be equivalent to XXX
# set_driving_cell -lib_cell BUFV8_12TR40 $data_inputs
# set_load 0.5 $output_ports

# ### DRV constraints
# # 7-10%
# set_max_transition 0.6 CLK -scenarios func_ss0p99v125c_cmax -clock_path
# # 20 25 ...%
# set_max_transition 1.6 CLK -scenarios func_ss0p99v125c_cmax -data_path
# # Even if it has set_max_transition, the max_capacitance won't be too large
# # set_max_capacitance 1.5 CLK -scenarios func_ss0p99v125c_cmax

# ### margin : derate & uncertttainty
# # 5%-10% (6.7)
# set_timing_derate -early 0.95 -cell_delay -net_delay 
# set_timing_derate -late  1.05 -cell_delay -net_delay 

# set_clock_uncertainty 0.2 [get_clocks *]

#### scenario status
set_scenario_status $hold_scenario -active true -setup false -hold true -max_capacitance true -max_transition true -min_capacitance true -leakage_power false -dynamic_power false

### report
# no warning
report_pvt


#-------------------------------------------
# End
#-------------------------------------------
current_scenario $setup_scenario
