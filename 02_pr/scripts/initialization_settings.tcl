### initialization settings for icc2
## time unit needs to match with SDC

# source data/techfile/milkyway/1P9M_2TM_ALPA2/icc_route_options.tcl
# read_tech_lef -merge_action update data/techfile/lef/1P9M_2TM_ALPA2/sc12mc_tech.lef
# antenna_rules.tcl 原为工艺库提供的 ICC（IC Compiler）天线规则脚本，
# 本项目作者已做过修改，用于当前 ICC2 流程。
# 对照 ARM 40 nm r3p4 的 milkyway/1P9M_2TM_ALPA2/antenna_rules.tcl，只有两处命令适配：
# 1. 获取当前库：将 ICC 的 set lib [current_mw_lib] 改为 ICC2 的 set lib [current_lib]。
# 2. 清除当前库的旧天线规则：将 remove_antenna_rules $lib 改为 remove_antenna_rules -library $lib。
# 后续 32 条 define_antenna_rule / define_antenna_layer_rule 均沿用原版，未改层名、模式或比值。
# 不同工艺库或金属层配置的天线规则可能不同。迁移时请对照目标工艺库的手册
# 和配套脚本，核对层名、天线比限制及命令兼容性后再加载。
source data/techfile/milkyway/1P9M_2TM_ALPA2/antenna_rules.tcl
connect_pg_net  -all_blocks -automatic
set_app_options -list {
  route.common.connect_within_pins_by_layer_name {
    {M1 via_standard_cell_pins} 
  }
}
set_app_options -name route.common.net_min_layer_mode -value allow_pin_connection
remove_via_mappings -all
add_via_mapping -from_icc_file data/techfile/milkyway/1P9M_2TM_ALPA2/icc_route_options.tcl

set_user_units -type time -value 1ns

# set_attribute [get_site_defs unit] symmetry Y
# set_attribute [get_site_defs unit] is_default true

# 列出 ICC2 识别的布线层，仅供检查。下方两条 set_attribute 各自按层名选取，不继承此过滤条件。
get_layers -filter "is_routing_layer==true"
# 01 用 sc12mc_tech.tf 建库。该文件未显式写出首选方向，以下金属层方向与同版
# 1P9M_2TM_ALPA2/sc12mc_tech.lef 的 DIRECTION 一致。相邻金属层交替走线，便于换层转向。
# routing_direction 指首选方向，普通信号的布线层范围由下方 set_ignored_layers 另行指定。
# GT 是 poly，LEF 标为 MASTERSLICE，未定义 DIRECTION。GT 水平是原脚本设置，不是 LEF 要求。
set_attribute [get_layers {M1 M3 M5 M7 TM2}] routing_direction vertical
set_attribute [get_layers {GT M2 M4 M6 TM1 ALPA}] routing_direction horizontal
# 回读方向。? 匹配一个字符，M? 也可能选中 TF 中的 M8、MD，且不匹配 M10。
# 换金属层配置时请按实际层名逐层核对，不能只按返回值的顺序判断。
get_attribute [get_layers {GT M? TM? ALPA}] routing_direction

set_ignored_layers -max_routing_layer M7
set_ignored_layers -min_routing_layer M2


