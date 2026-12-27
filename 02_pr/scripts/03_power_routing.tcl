### load setting
source scripts/00_common_design_settings.tcl

### open database
set report_dir "./rpts/power_routing"
foreach target [list ${nlib_dir}/${design}_03_power_routing.nlib $report_dir] {
    if {[file exists $target]} {error "Archive existing $target before rerun"}
}
file mkdir $report_dir
copy_lib -from_lib ${nlib_dir}/${design}_02_floorplan.nlib -to_lib ${nlib_dir}/${design}_03_power_routing.nlib
current_lib ${design}_03_power_routing.nlib
open_block ${design}

### initialize setting
source scripts/initialization_settings.tcl

### scenario setup
source scripts/scenario_setup.tcl


# remove_routes -net_types {power ground} -ring -stripe -macro_pin_connect -lib_cell_pin_connect


### remove before create
remove_pg_patterns              -all
remove_pg_strategies            -all
remove_pg_strategy_via_rules    -all
remove_pg_via_master_rules      -all
remove_pg_regions               -all

### connect pg before power routing
proc connect_optional_pg {} {
    foreach {pin net} {VNW VDD VPW VSS VDDCE VDD VDDPE VDD VSSE VSS} {
        set pins [get_pins -quiet -hierarchical */$pin]
        if {[sizeof_collection $pins]} {connect_pg_net -net $net $pins}
    }
}
connect_optional_pg
connect_pg_net -automatic

### pg region for sram
set region_cnt 0
set macro_col [get_cells -physical_context -filter "is_hard_macro==true" -quiet]
# Obtain the macro cells inside the RISC core
# set memory_risc [get_cells -physical_context -filter "is_hard_macro==true" I_RISC_CORE/*]
# Remove the macro cells within the RISC core from all macro cells
# set memory_top [remove_from_collection $macro_col $memory_risc]
set memory_top $macro_col
# Traverse all macro cells and create PG areas
foreach_in_collection _macro $macro_col {
    set macro_bbox [get_attribute ${_macro} bbox]
    puts "Macro: [get_attribute ${_macro} full_name] | Bounding Box: $macro_bbox"
    create_pg_region -polygon $macro_bbox MEMORY_REGION_${region_cnt}
    incr region_cnt
}

### basic pattern
# 没有 SRAM 时不引用空的 PG 区域。
set pg_blockage {{placement_blockages : all}}
if {$region_cnt > 0} {
    set macro_pgregions [get_pg_regions MEMORY_REGION_*]
    set pg_blockage {{pg_regions : $macro_pgregions} {placement_blockages : all}}
}

# rail pattern for std cells
# layers跟pin同一层 width 也一样
create_pg_std_cell_conn_pattern pattern_pg_rail -layers M2 -rail_width {@w} -parameters {w}
set_pg_strategy strategy_pg_rail \
    -voltage_areas DEFAULT_VA \
    -pattern "{name : pattern_pg_rail} {nets : VDD VSS} {parameters : 0.2}" \
    -blockage $pg_blockage

# stripe
create_pg_wire_pattern pattern_wire_based_on_track -direction @d -layer @l -width @w -spacing @s -pitch @p -parameters {d l w s p} -track_alignment track
# pitch 0.84 0.14 线宽 = 2 * 节距 - 4 * 最小间距
create_pg_composite_pattern pattern_core_TM2_mesh -net {VDD VSS} \
    -add_patterns {{{pattern: pattern_wire_based_on_track}{nets : {VDD VSS}} {parameters : {vertical TM2 7.2 interleaving 40 }}{offset : 1.68 1.68}}}
create_pg_composite_pattern pattern_core_TM1_mesh -net {VDD VSS} \
    -add_patterns {{{pattern: pattern_wire_based_on_track}{nets : {VDD VSS}} {parameters : {horizontal TM1 7.2 interleaving 40 }}{offset : 1.68 1.68}}}
create_pg_composite_pattern pattern_core_M7_mesh -net {VDD VSS} \
    -add_patterns {{{pattern: pattern_wire_based_on_track}{nets : {VDD VSS}} {parameters : {vertical M7 1.4 interleaving 14}}{offset : 1.68 1.68}}}


set_pg_strategy strategy_M7_pg_mesh -pattern "{name : pattern_core_M7_mesh} {nets : VDD VSS}" -voltage_areas DEFAULT_VA -blockage $pg_blockage
# macro also need 手动连 -blockage {{pg_regions : $macro_pgregions} {placement_blockages : all}}
set_pg_strategy strategy_TM1_pg_mesh -pattern "{name : pattern_core_TM1_mesh} {nets : VDD VSS}" -voltage_areas DEFAULT_VA -extension {{stop: outermost_ring}}
set_pg_strategy strategy_TM2_pg_mesh -pattern "{name : pattern_core_TM2_mesh} {nets : VDD VSS}" -voltage_areas DEFAULT_VA  -extension {{stop: outermost_ring}}



### via rules
# set_pg_strategy_via_rule via_pg_core -via_rule { \
#     {{{strategies: strategy_TM2_pg_mesh} {layers: TM2}} {{strategies: strategy_TM1_pg_mesh} {layers: TM1}} {via_master: default}} \
#     {{{strategies: strategy_TM1_pg_mesh} {layers: TM2}} {{strategies: strategy_M7_pg_mesh} {layers: M7}} {via_master: default}} \
#     {{{strategies: strategy_M7_pg_mesh} {layers: M7}}  {{existing: std_conn}}} \
#     {{{strategies: strategy_memory_ring_top} {layers: M6}} {{strategies: strategy_TM1_pg_mesh} {layers: TM1}} {via_master: default}} \
#     {{intersection: undefined} {via_master: NIL}}
# }
if {$region_cnt > 0} {
    ### macro ring connection
    #  -via_rule {{intersection: adjacent} {via_master: default}}
    # width 可宽一点
    create_pg_ring_pattern pattern_memory_ring -horizontal_layer M6 -horizontal_width 1 -vertical_layer M5 -vertical_width 1 -corner_bridge true -via_rule {{intersection: all} {via_master: default}}
    set_pg_strategy strategy_memory_ring_top -macro $memory_top -pattern {{pattern: pattern_memory_ring} {nets: {VDD VSS}} {offset : {0.8 0.8}}}
    # set_pg_strategy_via_rule strategy_memory_ring_via -via_rule { \
    #     {{{strategies: strategy_memory_ring_top} {layers: M6}} {{strategies: strategy_TM1_pg_mesh} {layers: TM1}} {via_master: default}} \
    #     {{{strategies: strategy_memory_ring_top} {layers: M5}} {existing: strap} {via_master: default}} \
    #     {{intersection: undefined} {via_master: NIL}}
    # }


    ### macro pin connection
    # -layers Choose which layer the pin is on {hor_layer ver_layer}
    create_pg_macro_conn_pattern pattern_memory_pin -pin_conn_type scattered_pin -layers {M4 M5}
    set_pg_strategy strap_top_pins -macros $memory_top -pattern {{pattern: pattern_memory_pin} {nets : {VDD VSS}}}
}


### core ring
create_pg_ring_pattern pattern_core_ring \
    -horizontal_layer TM1 \
    -horizontal_width 12 \
    -horizontal_spacing 6 \
    -vertical_layer TM2 \
    -vertical_width 12 \
    -vertical_spacing 6 \
    -corner_bridge true \
    -via_rule {{intersection: all} {via_master: default}}

set_pg_strategy strategy_core_ring \
    -core \
    -pattern {{pattern: pattern_core_ring} {nets: {VDD VSS}} {offset: {12 12}}}

### compile_pg
# compile_pg
if {$region_cnt > 0} {
    compile_pg -strategies {strategy_memory_ring_top} -tag pg_ring
    compile_pg -strategies {strap_top_pins} -tag macro_pins
}
compile_pg -strategies {strategy_core_ring} -tag core_ring
compile_pg -strategies {strategy_pg_rail} -tag pattern_pg_rail


set_app_options -name plan.pgroute.disable_via_creation -value true
compile_pg -strategies {strategy_TM2_pg_mesh strategy_TM1_pg_mesh strategy_M7_pg_mesh} -tag pg_stripes
# 记得调整部分stripe的长度 防止与直接打的 via(PAD 到 ring) 冲突


# 这里手动画一下Shrift + H 手动打 via(PAD 到 ring)
# 以上是原手工步骤。本设计改用以下命令，换库后先复核端口位置及金属层。
# 本库 PVDD1RN 和 PVSS1RN 朝 Core 的 PORT 同时覆盖 M2/M3。
# 旧方案（单层直连）供对照：
# 左右用 M2、上下用 M3，每个 PAD 布四条 3 um 并联线，端部伸入端口 2 um。
# 仅在同名 Core Ring 交点自动打孔。IO 域 PVDD2RN/PVSS2RN 禁止接到 Core。
# V5-A 直接从 Core PAD 的同名 PORT 引出。IO 域保持独立。
# PVDD1RN 用 M2~M5，PVSS1RN 用 M2/M3。每层四根 4.5 um 短线，中心距 5 um。
# 先按实际 Mesh 选间隙，避免截短 Stripe 损失 Ring 过孔。
# 本版 Stripe 宽 7.2 um，主干宽 9 um，两侧各留 1.2 um，再加 0.2 um 裕量。
set_app_options -name plan.pgroute.disable_via_creation -value false
set xs {}
set ys {}
foreach_in_collection sh [get_shapes -filter {shape_use == stripe && (layer_name == TM2 || layer_name == TM1)}] {
    lassign [get_attribute $sh bbox] ll ur
    if {[get_attribute $sh layer_name] eq "TM2"} {
        lappend xs [expr {([lindex $ll 0]+[lindex $ur 0])/2.}]
    } else {
        lappend ys [expr {([lindex $ll 1]+[lindex $ur 1])/2.}]
    }
}
proc pad_mesh_gap {lines pos} {
    if {[llength $lines] < 2} {error "Missing mesh near $pos"}
    set sorted [lsort -real -unique $lines]
    set prev [lindex $sorted 0]
    set best 100
    foreach coord [lrange $sorted 1 end] {
        set mid [expr {($coord+$prev)/2.}]
        set dx [expr {abs($mid-$pos)}]
        if {$coord-$prev>=18.8 && $dx<$best} {set best $dx; set result $mid}
        set prev $coord
    }
    if {$best>11} {error "No local mesh gap near $pos"}
    return $result
}
lassign [get_attribute [get_core_area] bbox] core_lo core_hi
lassign $core_lo cx0 cy0
lassign $core_hi cx1 cy1
# 取各网环靠 Core 的边界，主干覆盖整个环宽。
array unset edge
foreach_in_collection ring [get_shapes -filter {shape_use == ring}] {
    set net [get_object_name [get_nets -of_objects $ring]]
    lassign [get_attribute $ring bbox] ll ur
    lassign $ll l b
    lassign $ur r t
    if {$r <= $cx0} {set edge($net,L) $r}
    if {$l >= $cx1} {set edge($net,R) $l}
    if {$t <= $cy0} {set edge($net,B) $t}
    if {$b >= $cy1} {set edge($net,T) $b}
}
foreach {ref supply} {PVDD1RN VDD PVSS1RN VSS} {
    set pads [get_cells -hierarchical -filter "ref_name == $ref"]
    if {[sizeof_collection $pads] != 4} {error "Review $ref count and pin geometry"}
    foreach_in_collection pad $pads {
        set inst [get_object_name $pad]
        set pin [get_pins -physical_context $inst/$supply]
        if {[get_object_name [get_nets -physical_context -of_objects $pin]] ne $supply} {
            error "Unexpected PG connection: $inst/$supply"
        }
        lassign [get_attribute $pad bbox] ll ur
        lassign $ll x0 y0
        lassign $ur x1 y1
        if {$x1 <= $cx0 || $x0 >= $cx1} {
            set dir horizontal
            set from_low [expr {$x1 <= $cx0}]
            set center [expr {($y0+$y1)/2.0}]
            if {$x1 <= $cx0} {
                set lo [expr {$x1-2}]; set hi $edge($supply,L)
            } else {
                set lo $edge($supply,R); set hi [expr {$x0+2}]
            }
        } elseif {$y1 <= $cy0 || $y0 >= $cy1} {
            set dir vertical
            set from_low [expr {$y1 <= $cy0}]
            set center [expr {($x0+$x1)/2.0}]
            if {$y1 <= $cy0} {
                set lo [expr {$y1-2}]; set hi $edge($supply,B)
            } else {
                set lo $edge($supply,T); set hi [expr {$y0+2}]
            }
        } else {error "PAD inside core: $inst"}

        # 仅本版左侧 VDD 避让，偏移后距 PORT 边缘仅 0.12 um。换 PAD 时复核。
        if {$inst eq "CORE_PVDD1RN_0"} {set center [expr {$center+1.68}]}
        if {$dir eq "vertical"} {
            set land TM1; set cross horizontal; set top TM2
            set track [pad_mesh_gap $xs $center]
        } else {
            set land TM2; set cross vertical; set top TM1
            set track [pad_mesh_gap $ys $center]
        }
        # PAD 内重叠 2 um，汇流中心在 PAD 外 8 um，汇流条半宽 6 um。
        if {$from_low} {
            set joint [expr {$lo+10}]
            set near0 $lo; set near1 [expr {$joint+6}]
            set far0 [expr {$joint-6}]; set far1 $hi
        } else {
            set joint [expr {$hi-10}]
            set near0 [expr {$joint-6}]; set near1 $hi
            set far0 $lo; set far1 [expr {$joint+6}]
        }
        set levels {M3}
        if {$supply eq "VDD"} {set levels {M3 M4 M5}}
        puts "V5-A $inst $supply M2 $levels center=$center joint=$joint $top track=$track"
        set_app_options -name plan.pgroute.disable_via_creation -value true
        create_pg_strap -layer $land -direction $cross -net $supply -width 12 \
            -start $joint -stop [expr {$joint+0.01}] -pitch 20 \
            -low_end [expr {min($center-10.25,$track-5)}] \
            -high_end [expr {max($center+10.25,$track+5)}] -tag LAND_$inst
        create_pg_strap -layer $top -direction $dir -net $supply -width 9 \
            -start $track -stop [expr {$track+0.01}] -pitch 20 \
            -low_end $far0 -high_end $far1 -tag FEED_$inst

        # 先让 M2 在汇流区建立过孔栈，再叠加其他 PORT 层，共用汇流端。
        # PAD 内部有过孔禁布区，不在端口上另打孔。缺孔检查不能证明各层分流。
        set_app_options -name plan.pgroute.disable_via_creation -value false
        create_pg_strap -layer M2 -direction $dir -net $supply -width 4.5 \
            -start [expr {$center-7.5}] -stop [expr {$center+7.5}] -pitch 5 \
            -low_end $near0 -high_end $near1 -tag $inst \
            -via_rule {{{existing: strap} {via_master: default}} {{intersection: undefined} {via_master: NIL}}}
        set_app_options -name plan.pgroute.disable_via_creation -value true
        foreach alt $levels {
            create_pg_strap -layer $alt -direction $dir -net $supply -width 4.5 \
                -start [expr {$center-7.5}] -stop [expr {$center+7.5}] -pitch 5 \
                -low_end $near0 -high_end $near1 -tag $inst
        }
        set_app_options -name plan.pgroute.disable_via_creation -value false
        foreach metal [linsert $levels 0 M2] {
            set wires [get_shapes -filter "tag == $inst && layer_name == $metal"]
            if {[sizeof_collection $wires] != 4} {error "Check V5-A straps for $inst on $metal"}
        }
    }
}

#  -ignore_via_drc
### pg via 先调整下再打via
set_app_options -name plan.pgroute.disable_via_creation -value false
create_pg_vias -nets {VDD VSS} -from_types stripe -to_types lib_cell_pin_connect -from_layers M7 -to_layers M2 -mark_as strap -allow_parallel_objects
create_pg_vias -nets {VDD VSS} -from_types stripe -to_types stripe -from_layers M7 -to_layers TM1 -mark_as strap -allow_parallel_objects
if {$region_cnt > 0} {
    create_pg_vias -nets {VDD VSS} -from_types ring -to_types stripe -from_layers M6 -to_layers TM2 -mark_as strap -allow_parallel_objects
}
create_pg_vias -nets {VDD VSS} -from_types stripe -to_types stripe -from_layers TM1 -to_layers TM2 -mark_as strap -allow_parallel_objects
create_pg_vias -nets {VDD VSS} -from_types ring -to_types stripe -from_layers TM1 -to_layers TM2 -mark_as strap -allow_parallel_objects
create_pg_vias -nets {VDD VSS} -from_types ring -to_types stripe -from_layers TM2 -to_layers TM1 -mark_as strap -allow_parallel_objects



# # block 不打pad 所以在top VDD VSS 上加 terminal
# # 为 TM2 层上所有 VDD 网络的金属线创建终端
# create_terminal \
#     -of_objects [get_shapes -of_objects [get_layers TM2] -filter {net_type  == "power"}] \
#     -direction {bottom top}

# # 为 TM2 层上所有 VSS 网络的金属线创建终端
# create_terminal \
#     -of_objects [get_shapes -of_objects [get_layers TM2] -filter {net_type  == "ground"}] \
#     -direction {bottom top}
# # analyze_power_plan -voltage 1.1 -nets {VDD VSS} -power_budget 5 -use_terminals_as_pads
# 端口固定沿用 Floorplan。
# set_fixed_objects [get_ports *]

### connect pg
connect_optional_pg
connect_pg_net -all_blocks -automatic

# 标准单元尚未摆放，保留 PAD 检查，单独记录常量输入供 Placement 核对。
redirect -file $report_dir/pad_constants.rpt {
    foreach net {VDD VSS} {
        foreach_in_collection pin [get_pins -physical_context -of_objects [get_nets $net] -filter {name == IE || name == OEN || name == I}] {
            puts "$net [get_object_name $pin]"
        }
    }
}
check_pg_missing_vias -output_file $report_dir/missing.rpt > $report_dir/check_pg_missing_vias.rpt
check_pg_drc -ignore_std_cells -output $report_dir/pg_geometry.rpt > $report_dir/check_pg_drc.rpt
check_pg_connectivity -check_std_cell_pins none -check_pad_pins one -write_connectivity_file $report_dir/pg_networks.rpt > $report_dir/check_pg_connectivity.rpt
# 信号布线和标准单元摆放完成后分别执行
# check_lvs > $report_dir/check_lvs.rpt ;#net
# check_legality -verbose > $report_dir/check_legality.rpt

### save & quit
save_block
save_lib -all
