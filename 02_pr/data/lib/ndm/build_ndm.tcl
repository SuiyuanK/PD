# ICC2 Library Manager | 40 nm 多角 NDM
# 在 PD 根目录执行以下命令。每次新建工作目录，正式库保持不变。
#   script="$PWD/02_pr/data/lib/ndm/build_ndm.tcl"
#   mkdir -p tmp && work=$(mktemp -d "$PWD/tmp/ndm.XXXXXXXX") && cd "$work"
#   export TMPDIR="$PWD"
#   tclsh "$script"                         # 只预检，不生成文件
#   icc2_lm_shell -f "$script" > build.log 2>&1
#   grep -E '^(NDM_DONE|NDM_FAILED|Error:|Fatal:|Workspace check succeeded)' build.log
# 默认生成 10 个库，读取 131 个 DB。输出在工作目录的 ndm/ 和 ndm/sram/。
# 验收时检查每次 check_workspace、日志和输出，再用 ICC2 链接网表并执行 report_pvt。
# 本工艺分角 aggregate 时，TT 优先顺序曾导致 SS、FF 均选中 TT 子库。
# 因此每个物理库只建一个 workspace，所有时序角一次读入。

# ==================== 用户配置 ====================
# 可在命令前加 NDM_GROUP=std、io、sram、stdio（标准单元和 IO）或 all。
# 其他工艺根目录可用 NDM_PDK 指定，目录结构和命名变化时同步调整下方配置。
set group all
set here [file dirname [file normalize [info script]]]
set pdk [file normalize [file join $here ../../../../40NM]]
if {[info exists ::env(NDM_GROUP)]} {set group $::env(NDM_GROUP)}
if {[info exists ::env(NDM_PDK)]} {set pdk [file normalize $::env(NDM_PDK)]}
set output [file normalize ndm]
set tech [file join $pdk techfile/ARM_pr/SM09TF000-FE-00000-r3p4-00eac0/arm/smic/logic0040ll/arm_tech/r3p4/milkyway/1P9M_2TM_ALPA2/sc12mc_tech.tf]
set vt_list {hvt lvt rvt}
set io_lib SP40NLLD2RN_3P3V_V0p4
# 这一版 IO 的 DB 为 V0p4，厂商目录内的 9MT_2TM LEF 文件名为 V0p1。
# 建库不读取 GDS，合并版图前仍需核对 IO GDS 层栈。
set io_lef SP40NLLD2RN_3P3V_V0p1_9MT_2TM.lef
set srams {RAMSP128X16 RAMSP1024X16 RAMSP2048X16 RAMSP4096X16 RAMTP128X16 RAMTP1024X16}

# 各行依次给出 process label、文件名中的电压、process number 和温度。
# 编号沿用当前 PR 的 SS 0.99 / FF 1.21 约定，场景电压仍需单独设置。
set std_corners {
    ff 1p21 1.21 {125 -40}
    ss 0p99 0.99 {125 -40}
    tt 1p1  1.10 {125 25}
}
set io_corners {
    ff 1p21 1.21 {125 -40}
    ss 0p99 0.99 {125 -40}
    tt 1p10 1.10 {25}
}
# SRAM 两路电源同压，每种宏 18 个角。负温度文件名使用 m40。
set ram_corners {
    ff {1p10 1p21 1p26} {125 m40}
    ss {0p90 0p99 1p08} {125 m40}
    tt {1p00 1p10 1p20} {125 25}
}
# ==================== 配置结束 ====================

proc timing_views {kind lib} {
    global std_corners io_corners ram_corners
    set views {}
    switch -- $kind {
        std {set corners $std_corners}
        io  {set corners $io_corners}
        sram {
            foreach {label volts temps} $ram_corners {
                foreach t $temps {
                    foreach v $volts {
                        set db ${lib}_${label}_${v}v_${v}v_${t}c
                        lappend views [list $db $label [string map {p .} $v]]
                    }
                }
            }
            return $views
        }
        default {error "Unknown library type: $kind"}
    }
    foreach {label v number temps} $corners {
        foreach t $temps {
            if {$kind eq "std"} {
                set db ${lib}_${label}_v${v}_${t}c_ccs
            } else {
                set db ${lib}_${label}_V${v}_${t}C
            }
            lappend views [list $db $label $number]
        }
    }
    return $views
}

proc require_file {path} {
    if {![file isfile $path] || ![file readable $path] || ![file size $path]} {
        error "Missing, unreadable or empty file: $path"
    }
}

proc plan_libraries {} {
    global group pdk tech output vt_list io_lib io_lef srams
    if {$group ni {all std io sram stdio}} {error "Unknown NDM_GROUP: $group"}
    if {[file exists $output]} {error "Use a fresh work directory: $output already exists"}
    require_file $tech
    set jobs {}
    if {$group in {all std stdio}} {
        foreach vt $vt_list {
            set lib scc40nll_vhsc40_$vt
            set family [string toupper $lib]
            set dir [file join $pdk S40 smic ${family}_V0.1 ${family}_V0p1]
            lappend jobs [list $lib $dir/liberty/1.1v $dir/lef/macro/${lib}_ant.lef [timing_views std $lib] $output/$lib.ndm]
        }
    }
    if {$group in {all io stdio}} {
        set dir [file join $pdk S40 smic $io_lib]
        lappend jobs [list $io_lib $dir/syn/3p3v $dir/lef/$io_lef [timing_views io $io_lib] $output/$io_lib.ndm]
    }
    if {$group in {all sram}} {
        foreach lib $srams {
            set dir [file join $pdk SRAM_Lib $lib]
            lappend jobs [list $lib $dir/db $dir/lef/$lib.lef [timing_views sram $lib] $output/sram/$lib.ndm]
        }
    }
    # 整批预检，避免建到最后一个库时才发现文件缺失。
    if {![llength $jobs]} {error "No libraries selected"}
    set count 0
    foreach job $jobs {
        lassign $job lib dbdir lef views dest
        require_file $lef
        if {[info exists seen($dest)] || ![llength $views]} {error "Duplicate or empty library: $lib"}
        set seen($dest) 1
        foreach view $views {
            lassign $view db label number
            require_file $dbdir/$db.db
            if {[info exists seen($dbdir/$db)]} {error "Duplicate DB: $db"}
            set seen($dbdir/$db) 1
            incr count
        }
        puts "NDM_PLAN $lib [llength $views] DB $lef -> $dest"
    }
    puts "NDM_INPUTS [llength $jobs] libraries $count DB $tech"
    return $jobs
}

proc build_library {lib dbdir lef views dest} {
    global tech
    file mkdir [file dirname $dest]
    puts "NDM_BUILD $lib [llength $views] views"
    create_workspace -technology $tech $lib
    foreach view $views {
        lassign $view db label number
        set loaded [read_db [list $dbdir/$db.db]]
        if {[sizeof_collection $loaded] != 1 || [get_object_name $loaded] ne $db} {
            error "Unexpected library in $db.db: [get_object_name $loaded]"
        }
        set_process -libraries [list $db] -label $label -number $number
    }
    # T-2022.03 自动把 vhsc40_CoreSite 映射到 unit，实测为 0.19 × 1.68 um。
    # 换库需要转换站点时，先核实尺寸和对称性，再用 -convert_sites [list [list $from $to]]。
    read_lef [list $lef]
    # 本版 check_workspace 成功返回空串，不能直接当作布尔值。
    check_workspace
    commit_workspace -output $dest
    require_file $dest/reflib.ndm
    remove_workspace
    puts "NDM_SAVED $lib $dest"
}

proc main {} {
    set jobs [plan_libraries]
    if {![llength [info commands create_workspace]]} {
        if {![string match tclsh* [file tail [info nameofexecutable]]]} {error "Run icc2_lm_shell"}
        puts NDM_PREFLIGHT_ONLY
        return
    }
    # 保留纯物理单元，允许移除只有时序视图的单元和缺失部分 related_pg_pin。
    # 换库后复核单元清单和 PG。IO 的 PVSS1CANPRN 有跨角 footprint 差异 (LM-080)，
    # SRAM 的 OBS 与引脚存在间距警告，使用宏时检查 frame 和实际布线可达性。
    set_app_options -name lib.logic_model.auto_remove_timing_only_designs -value true
    set_app_options -name lib.workspace.allow_missing_related_pg_pins -value true
    set_app_options -name lib.workspace.keep_all_physical_cells -value true
    foreach job $jobs {build_library {*}$job}
    puts "NDM_DONE [llength $jobs] libraries"
}

if {[catch {main} reason]} {
    puts stderr "NDM_FAILED $reason"
    exit 1
}
exit
