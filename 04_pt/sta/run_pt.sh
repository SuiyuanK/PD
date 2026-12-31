#!/usr/bin/env bash
# 无参数沿用下面的 image_icb 批处理。soc_pad_wrapper 只跑指定的布线后角。
# ./run_pt.sh soc_pad_wrapper ss|ff 网表 ICC2场景SDC目录 StarRC对应角SPEF
if [ "$#" -gt 0 ]; then
    set -euo pipefail
    if [[ $# != 5 || $1 != soc_pad_wrapper || ! $2 =~ ^(ss|ff)$ ]]; then
        echo "Usage: $0 soc_pad_wrapper ss|ff netlist sdc_dir spef" >&2
        exit 2
    fi
    root=$(cd "$(dirname "$0")/../.." && pwd)
    export PT_ROOT="$root" PT_CORNER="$2"
    export PT_NETLIST="$(realpath "$3")" PT_SDC="$(realpath "$4/$2.sdc")" PT_SPEF="$(realpath "$5")"
    for f in "$PT_NETLIST" "$PT_SDC" "$PT_SPEF"; do
        [[ -f "$f" && -s "$f" ]] || { echo "Missing input: $f" >&2; exit 2; }
    done
    case "$2:$PT_SPEF" in
        ss:*.CMAX.gz|ff:*.CMIN.gz) ;;
        *) echo "Expected SS CMAX.gz or FF CMIN.gz" >&2; exit 2 ;;
    esac
    # 拒绝旧层级 CPU 时钟或漏掉单向预算的 SDC，避免误用原始 DC 副本。
    grep -Eq '^create_generated_clock -name cpu_clk .*clk_33m_reg/Q' "$PT_SDC" || {
        echo "Expected cpu_clk on clk_33m_reg/Q" >&2; exit 2
    }
    for spec in 'set_min_delay 0' 'set_max_delay 10'; do
        grep -Eq "^$spec -ignore_clock_latency .*ro_0 .* -to .*sys_clk" "$PT_SDC" || {
            echo "Missing RO -> sys_clk budget: $spec" >&2; exit 2
        }
    done
    # 场景重建后残留的固定 0.8 ns 不能用作布线后的 IO 时钟延迟。
    for edge in min max; do
        grep -Eq "^set_clock_latency -$edge .*sys_clk" "$PT_SDC" || {
            echo "Missing sys_clk -$edge latency. Run compute_clock_latency before write_sdc." >&2
            exit 2
        }
    done
    for port in clk reset; do
        grep -E "^set_input_transition .*get_ports [{]?${port}[}]?]" "$PT_SDC" >/dev/null || {
            echo "Missing input transition: $port" >&2; exit 2;
        }
    done
    mkdir -p "$root/tmp"
    work=$(mktemp -d "$root/tmp/pt_soc_$2.XXXXXXXX")
    echo "PT work: $work"
    cd "$work"
    export TMPDIR="$work" TEMP="$work" TMP="$work"
    cat > run.tcl <<'TCL'
set_app_var sh_continue_on_error false
if {[catch {
    set_host_options -max_cores 8
    set_app_var report_default_significant_digits 6
    set root $::env(PT_ROOT)
    if {$::env(PT_CORNER) eq "ss"} {
        set pattern *ss*v0p99*125c_ccs.db
        set io_db SP40NLLD2RN_3P3V_V0p4_ss_V0p99_125C.db
        set delay max
    } else {
        set pattern *ff*v1p21*-40c_ccs.db
        set io_db SP40NLLD2RN_3P3V_V0p4_ff_V1p21_-40C.db
        set delay min
    }
    set lib [glob $root/40NM/S40/smic/*/*/liberty/1.1v/$pattern]
    if {[llength $lib] != 3} {error "Expected three CCS libraries"}
    lappend lib $root/00_dc/data/lib/$io_db
    set_app_var link_path [linsert $lib 0 *]
    set_app_var link_create_black_boxes false
    puts "INPUTS $::env(PT_NETLIST) $::env(PT_SDC) $::env(PT_SPEF)"
    read_verilog $::env(PT_NETLIST)
    if {![link_design soc_pad_wrapper]} {error "link failed"}
    source $::env(PT_SDC)
    if {[sizeof_collection [all_clocks]] != 515} {error "Unexpected clock count"}
    set_app_var si_enable_analysis true
    read_parasitics -keep_capacitive_coupling -format spef $::env(PT_SPEF)
    report_annotated_parasitics -check > annotation.rpt
    update_timing -full
    # SS 和 FF 都检查电气规则。保留原始违规，PAD、无负载输出和片内负载分别核对。
    report_constraint -min_capacitance -all_violators -verbose > mincap.rpt
    report_constraint -max_capacitance -all_violators -verbose > maxcap.rpt
    report_constraint -max_transition -all_violators -verbose > slew.rpt
    report_timing -delay_type $delay -slack_lesser_than 10000 -max_paths 10 -nosplit -significant_digits 6 > timing.rpt
    # 不再按历史端点过滤。全量约束报告用于核对详细路径上限。
    if {$delay eq "min"} {
        report_constraint -min_delay -all_violators > hold.rpt
    } else {
        report_constraint -max_delay -all_violators > setup.rpt
    }
    report_timing -delay_type $delay -slack_lesser_than 0 -max_paths 5000 -nworst 1 -path_type full_clock_expanded -nosplit -significant_digits 6 > paths.rpt
} reason]} {puts stderr "PT_FAILED $reason"; exit 1}
puts PT_DONE
exit
TCL
    rc=0
    pt_shell -f run.tcl > log 2>&1 || rc=$?
    echo "$rc" > status
    tail -8 log
    [[ $rc == 0 && -s timing.rpt && -s annotation.rpt && -s paths.rpt ]]
    if [[ $2 == ff ]]; then report=hold.rpt; else report=setup.rpt; fi
    [[ -s "$report" && -s mincap.rpt && -s maxcap.rpt && -s slew.rpt ]]
    for electrical in mincap.rpt maxcap.rpt slew.rpt; do
        printf '%s 违规记录数 ' "$electrical"
        awk '/\(VIOLATED\)/ {n++} END {print n+0}' "$electrical"
    done
    grep -Fx PT_DONE log
    grep -Eq '^[[:space:]]*0 error\(s\)' parasitics_command.log
    # 仅检查 pin-to-pin，driverless/loadless 单独审查。
    awk -F '|' '/Pin to pin nets/ {if ($7+0 != 0) bad=1; if ($2+0 > 0) n++}
        END {exit (bad || n < 2)}' parasitics_command.log
    if ! grep -q 'slack (' timing.rpt; then echo "No timed path" >&2; exit 1; fi
    if grep -E '^(Error:|Fatal|PT_FAILED )' log; then exit 1; fi
    exit 0
fi
cd ./func.ff1p21v.bc.cmin_m40c.hold
pt_shell -f run_pt.tcl 
cd ../func.ss0p99v.wc.cmax_125c.setup
pt_shell -f run_pt.tcl 

cd ../func.ff1p21v.cmax_125c.hold
pt_shell -f run_pt.tcl 
cd ../func.ff1p21v.cmax_m40c.hold
pt_shell -f run_pt.tcl 

cd ../func.ff1p21v.cmin_125c.hold
pt_shell -f run_pt.tcl 

cd ../func.ff1p21v.rcmax_125c.hold
pt_shell -f run_pt.tcl 

cd ../func.ff1p21v.rcmax_m40c.hold
pt_shell -f run_pt.tcl 
cd ../func.ff1p21v.rcmin_125c.hold
pt_shell -f run_pt.tcl 

cd ../func.ff1p21v.rcmin_m40c.hold
pt_shell -f run_pt.tcl 

cd ../func.ss0p99v.cmin_m40c
pt_shell -f run_pt.tcl 

cd ../func.ss0p99v.cmax_m40c
pt_shell -f run_pt.tcl 

cd ../func.ss0p99v.cmin_125c
pt_shell -f run_pt.tcl 
cd ../func.ss0p99v.rcmax_125c
pt_shell -f run_pt.tcl 

cd ../func.ss0p99v.rcmax_m40c
pt_shell -f run_pt.tcl 
cd ../func.ss0p99v.rcmin_125c
pt_shell -f run_pt.tcl 

cd ../func.ss0p99v.rcmin_m40c
pt_shell -f run_pt.tcl 

cd ../func.tt1p1v.typ_125c
pt_shell -f run_pt.tcl 

cd ../func.ss0p99v.typ_m40c
pt_shell -f run_pt.tcl 

cd ../func.tt1p1v.typ_25c
pt_shell -f run_pt.tcl 

cd ../func.ff1p21v.typ_125c.hold
pt_shell -f run_pt.tcl 
