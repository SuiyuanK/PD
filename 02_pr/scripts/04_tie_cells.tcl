# 04_place_opt.tcl 的子步骤，使用当前 block，不单独启动。
# 06～08 调用 enable_hvt_ties 和 check_post_place_ties，不重复插入 Placement 的 Tie。
# 仅处理本设计核对过的常量输入。更换库或顶层时先重新清点信号脚与电源域。
proc place_constant_pins {} {
    set result [get_pins -quiet __NONEXISTENT__]
    foreach rail {VDD VSS} {
        set pins [get_pins -quiet -physical_context -of_objects [get_nets $rail] \
            -filter {name == D || name == TE || name == IE || name == OEN || name == I}]
        if {[sizeof_collection $pins]} {set result [add_to_collection $result $pins]}
    }
    return $result
}

proc place_pad_state {} {
    set state {}
    foreach_in_collection pad [get_cells -physical_context -filter {ref_name == PISRN || ref_name == PBS4RN}] {
        lappend state [list [get_object_name $pad] [get_attribute $pad bbox] \
            [get_attribute $pad orientation] [get_attribute $pad physical_status]]
    }
    return [lsort $state]
}

# T-2022.03 的 add_tie_cells 跳过固定 PAD。按 IO Application Note §7.11.4
# 同一 PAD 同电平的 IE/OEN 共用一个 Tie，禁止跨 PAD 共享或解除 PAD 固定。
# 在实例所在层次建网，把 PAD 中心投影到 core 内侧 5 µm 作为合法化起点。
proc place_io_ties {left lo hi fp} {
    array set io {}
    foreach_in_collection p $left {
        set pn [get_object_name $p]
        if {![regexp {^(.*)/(IE|OEN)$} $pn -> inst pin]} {error "unhandled pin $pn"}
        set rail [get_object_name [get_nets -physical_context -of_objects $p]]
        if {$rail ni {VDD VSS}} {error "bad tie source $pn"}
        set key [list $inst $rail]
        lappend io($key) $pn
    }
    lassign [get_attribute [get_core_area] bbox] l h
    lassign $l x0 y0
    lassign $h x1 y1
    set id 0
    foreach key [lsort [array names io]] {
        lassign $key inst rail
        set pad [get_cells -physical_context $inst]
        set ref [get_attribute $pad ref_name]
        if {$ref ni {PISRN PBS4RN} || [get_attribute $pad physical_status] ne "fixed"} {error "bad pad $inst"}
        lassign [get_attribute $pad bbox] ll ur
        lassign $ll a b
        lassign $ur c d
        set x [expr {max($x0+5,min($x1-5,($a+$c)*0.5))}]
        set y [expr {max($y0+5,min($y1-5,($b+$d)*0.5))}]
        set prefix [string range $inst 0 [string last / $inst]]
        incr id
        set cn ${prefix}ECO_TIE_IO_$id
        set nn ${prefix}ECO_TIE_net_$id
        if {$rail eq "VDD"} {set lc $hi} else {set lc $lo}
        if {[sizeof_collection [get_cells -quiet $cn]] || [sizeof_collection [get_nets -quiet $nn]]} {
            error "Tie ECO name in use: $cn or $nn"
        }
        create_cell $cn $lc
        create_net $nn
        connect_net $nn [get_pins $cn/Z]
        foreach pn $io($key) {
            set p [get_pins $pn]
            set old [get_nets -of_objects $p]
            if {[sizeof_collection $old]!=1} {error "No net $pn"}
            disconnect_net $old $p
            connect_net $nn $p
            puts $fp "IOFIX $pn $rail $cn"
        }
        set_cell_location -coordinates [list $x $y] [get_cells $cn]
    }
    return $id
}

proc place_insert_ties {limit report_dir} {
    set lo scc40nll_vhsc40_hvt/PULL0_12TH40
    set hi scc40nll_vhsc40_hvt/PULL1_12TH40
    set pins [place_constant_pins]
    set pads [place_pad_state]
    if {![sizeof_collection $pins] || [sizeof_collection [get_cells -physical_context -quiet -filter {ref_name =~ PULL*}]]} {
        error "Expected untied Placement input. Review constant pins and existing PULL cells."
    }
    foreach_in_collection p $pins {
        set rail [get_object_name [get_nets -physical_context -of_objects $p]]
        if {$rail ni {VDD VSS}} {error "Ambiguous supply on [get_object_name $p]"}
        set expected([get_object_name $p]) $rail
    }
    foreach name [list $lo $hi] val {0 1} {
        set cell [get_lib_cells $name]
        if {[sizeof_collection $cell]!=1 || [get_attribute [get_lib_pins $name/Z] function] ne $val} {
            error "Unexpected Tie cell or Z function: $name"
        }
        set touch($name) [get_attribute $cell dont_touch]
        set unused($name) [get_attribute $cell dont_use]
    }
    set fp [open [file join $report_dir tie_cells.rpt] w]
    # 只在本步骤放开这两个 HVT 单元，避免污染后续优化的选库范围。
    set failed [catch {
        foreach name [list $lo $hi] {
            set cell [get_lib_cells $name]
            set_dont_touch $cell false
            set_attribute $cell dont_use false
            set purpose($name) [get_attribute $cell valid_purposes]
            set_lib_cell_purpose -include optimization $cell
        }
        set_app_options -name opt.tie_cell.max_fanout -value $limit
        set_app_options -name opt.tie_cell.scan_pin_max_fanout -value $limit
        add_tie_cells -objects $pins -tie_high_lib_cells [list $hi] -tie_low_lib_cells [list $lo]
        set nio [place_io_ties [place_constant_pins] $lo $hi $fp]
        legalize_placement -incremental
    } reason]
    foreach name [list $lo $hi] {
        set cell [get_lib_cells $name]
        if {[info exists purpose($name)] && "optimization" ni $purpose($name)} {
            set_lib_cell_purpose -exclude optimization $cell
        }
        set_attribute $cell dont_use $unused($name)
        set_dont_touch $cell $touch($name)
    }
    close $fp
    if {$failed} {error "Tie insertion failed: $reason"}
    return [list [array get expected] $pads $nio]
}

# PG 重连后按原引脚名和电平逐一核对，数量从输入提取，不写死实验统计。
proc place_check_ties {snapshot limit report_dir} {
    lassign $snapshot original pads nio
    array set expected $original
    set total [array size expected]
    if {[sizeof_collection [place_constant_pins]] || [place_pad_state] ne $pads} {
        error "Direct supply connections remain or PAD placement changed"
    }
    set ties [get_cells -physical_context -filter {ref_name =~ PULL*}]
    set peak 0
    set fp [open [file join $report_dir tie_cells.rpt] a]
    set failed [catch {
        foreach_in_collection c $ties {
            set cn [get_object_name $c]
            set ref [get_attribute $c ref_name]
            set rail [dict get {PULL0_12TH40 VSS PULL1_12TH40 VDD} $ref]
            set net [get_nets -physical_context -of_objects [get_pins -physical_context $cn/Z]]
            if {[sizeof_collection $net]!=1 || [get_attribute $c physical_status] eq "unplaced"} {
                error "Disconnected or unplaced Tie: $cn"
            }
            set loads [get_pins -physical_context -of_objects $net -filter {direction == in}]
            set n [sizeof_collection $loads]
            if {$n<1 || $n>$limit} {error "Unexpected fanout $n on $cn"}
            set peak [expr {max($peak,$n)}]
            puts $fp "DRIVER $ref $cn $n [get_object_name $net] [get_attribute $c origin]"
            foreach_in_collection p $loads {
                set pn [get_object_name $p]
                if {![info exists expected($pn)] || $expected($pn) ne $rail} {
                    error "Unexpected, duplicate or wrong polarity Tie load: $pn"
                }
                unset expected($pn)
                puts $fp "LOAD $ref $cn $pn"
            }
        }
        if {[array size expected]} {error "Missing [array size expected] Tie loads"}
        puts $fp "PASS cells=[sizeof_collection $ties] io_cells=$nio pins=$total max_fanout=$peak"
    } reason]
    close $fp
    if {$failed} {error "Tie audit failed: $reason"}
}

# 06～08 默认允许优化器修复常量连接。VHSC40 的 *TIE* 会误选 FILLTIE。
# soc_pad_wrapper 06.2 对照（ICC2 T-2022.03，同一份 05 库，关闭 CCD）：
# OPT-200 从 1 条降至 0 条，Tie 从 2065 增至 2181，最大扇出从 16 降至 15。
# 12761 个内部负载更换驱动，12937 个负载极性不变，122 个 IO Tie 不变。
# Setup WNS 从 -0.22371 降至 -0.80777 ns，Hold TNS 从 -3.16836 改善至 -2.97684 ns。
# 开放 Tie 不保证时序变好。以上为单次 CTS Opt 结果，布线阶段需独立复核。
proc enable_hvt_ties {limit} {
    foreach ref {PULL0_12TH40 PULL1_12TH40} value {0 1} {
        set name scc40nll_vhsc40_hvt/$ref
        set cell [get_lib_cells $name]
        set z [get_lib_pins $name/Z]
        if {[sizeof_collection $cell] != 1 || [sizeof_collection $z] != 1 ||
            [get_attribute $z function] ne $value} {error "Invalid Tie cell or Z function: $name"}
        set_dont_touch $cell false
        set_attribute $cell dont_use false
        # -include 是追加用途，不会自动清除其他用途。
        set_lib_cell_purpose -include optimization $cell
        puts "TIE_ENABLED $name [get_attribute $cell dont_touch] [get_attribute $cell dont_use] [get_attribute $cell valid_purposes]"
    }
    foreach opt {opt.tie_cell.max_fanout opt.tie_cell.scan_pin_max_fanout} {
        set_app_options -name $opt -value $limit
        puts "TIE_LIMIT $opt [get_app_option_value -name $opt]"
    }
}

# 06.1 只查连接，不调用 add_tie_cells。04 清单记录驱动实例，不能用数量相等代替逐脚核对。
proc check_post_place_ties {baseline limit dir pads} {
    set fp [open $baseline r]
    set passed 0
    while {[gets $fp line] >= 0} {
        if {[regexp {^LOAD (\S+) (\S+) (\S+)$} $line -> ref driver pin]} {
            if {[info exists drivers($pin)]} {error "Duplicate baseline pin: $pin"}
            set drivers($pin) $driver
            if {[regexp {/(IE|OEN)$} $pin]} {set io_drivers($driver) 1}
            set expected($pin) [dict get {PULL0_12TH40 VSS PULL1_12TH40 VDD} $ref]
        }
        if {[regexp {^PASS cells=([0-9]+) io_cells=([0-9]+) pins=([0-9]+)} $line -> count nio total]} {
            set passed 1
        }
    }
    close $fp
    if {!$passed || !$total || $total != [array size expected]} {error "Incomplete Tie baseline: $baseline"}
    # VHSC40 当前设计只允许电源和井引脚直接接电源轨。换库时复核引脚名。
    foreach {rail allowed} {VDD {VDD VNW} VSS {VSS VPW}} {
        set pins [get_pins -physical_context -of_objects [get_nets $rail]]
        if {![sizeof_collection $pins]} {error "No pins on $rail"}
        foreach name [lsort -unique [get_attribute $pins name]] {
            if {$name ni $allowed} {error "Review direct connection to $rail: $name"}
        }
    }
    foreach ref {PULL0_12TH40 PULL1_12TH40} value {0 1} {
        set z [get_lib_pins scc40nll_vhsc40_hvt/$ref/Z]
        if {[sizeof_collection $z] != 1 || [get_attribute $z function] ne $value} {error "Review $ref/Z"}
    }
    set ties [get_cells -physical_context -filter {ref_name =~ PULL*}]
    # 允许内部 Tie 重分组。IO 仍按 04 固定到原驱动，禁止内部负载混接 IO Tie。
    if {[array size io_drivers] != $nio} {error "Review 04 IO Tie mapping"}
    set reassigned 0
    foreach_in_collection cell $ties {
        set cn [get_object_name $cell]
        set net [get_nets -physical_context -of_objects [get_pins -physical_context $cn/Z]]
        if {[sizeof_collection $net] != 1 ||
            [sizeof_collection [get_pins -physical_context -of_objects $net -filter {direction == out}]] != 1} {
            error "Review Tie driver: $cn"
        }
        foreach_in_collection p [get_pins -physical_context -of_objects $net -filter {direction == in}] {
            set pin [get_object_name $p]
            if {![info exists drivers($pin)]} {error "Unexpected Tie load: $pin"}
            if {[regexp {/(IE|OEN)$} $pin]} {
                if {$drivers($pin) ne $cn} {error "IO Tie driver changed: $pin"}
            } elseif {[info exists io_drivers($cn)]} {
                error "Internal load on IO Tie: $pin"
            } elseif {$drivers($pin) ne $cn} {
                incr reassigned
            }
        }
    }
    puts "TIE_AUDIT baseline=$count current=[sizeof_collection $ties] reassigned=$reassigned"
    # 复用 04 的极性、负载遗漏、扇出、摆放及 PAD 状态检查。
    place_check_ties [list [array get expected] $pads $nio] $limit $dir
}
