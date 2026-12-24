#!/usr/bin/env bash
set -Eeuo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")"

# ===================== 用户配置区（通常只改这里） =====================
export rtlDir="${rtlDir:-../../LZR_ASIC}"   # RTL 工程根目录，相对于 00_dc
export TOP_MODULE="soc_pad_wrapper"       # 顶层模块，对应 data/<顶层>.tcl
export DC_CORES=8                         # 并行核数上限
mode=${1:-auto}                          # 默认模式，可通过命令行指定 auto/read/compile/all

export ultra_switch=true                  # true: compile_ultra，false: compile
export gate_clock_switch=true             # 仅 Ultra 模式插入时钟门控
export high_switch=true                   # 仅普通 compile 选择 high，否则 medium
export area_switch=true                   # 面积优化
export power_switch=true                  # 功耗优化
export fix_hold_switch=true               # 增量修复 hold
# ===================== 用户配置区结束 ================================

# 运行环境与目录锁
export exit_switch=true
case "$mode" in
    read|compile|all|auto) ;;
    *) echo "Usage: $0 [read|compile|all|auto]" >&2; exit 2 ;;
esac
mkdir -p logs rpts outputs WORK
fail() { echo "DC ERROR: $*" >&2; exit 1; }
command -v python3 >/dev/null || fail "Missing python3"
[[ -r logs/extract_error_warning.py ]] || fail "Missing log analyzer"
dc=$(command -v dc_shell-xg-t) || { echo "Missing dc_shell-xg-t" >&2; exit 1; }
base="outputs/$TOP_MODULE"
ddc="${base}_unmapped.ddc"
svf="${base}_unmapped.svf"
manifest="${base}_unmapped.sha256"
run=$(mktemp -d "logs/$(date +%Y%m%d-%H%M%S).XXXXXX")
exec 9>WORK/.dc.lock
flock -n 9 || fail "Another run is using WORK"

# 自动识别三份清单。只向 DC 传递去掉空行和整行注释的副本。
export DC_LIST_DIR="$run"
for kind in verilog sverilog include; do
    src="$rtlDir/rtl_$kind.list"
    dst="$run/rtl_$kind.list"
    if [[ -e $src || -L $src ]]; then
        [[ -f $src && -r $src ]] || fail "Cannot read $src"
        awk '{sub(/^[[:space:]]+/, ""); sub(/[[:space:]]+$/, "")} NF && !/^#/ && index($0, "//") != 1' "$src" > "$dst"
    else
        : > "$dst"
    fi
    echo "$kind: $(wc -l < "$dst")"
done
[[ -s $run/rtl_verilog.list || -s $run/rtl_sverilog.list ]] ||
    fail "No RTL entries in $rtlDir/rtl_{verilog,sverilog}.list"

# DDC 缓存校验
# Only the RTL and library inputs affect DDC reuse. SDC is sourced at compile time.
inputs() {
    printf '%s\n' "$TOP_MODULE" "$(realpath "$dc")"
    sha256sum "$dc" scripts/dc.tcl run_dc.sh
    local file
    for file in "$rtlDir"/rtl_{verilog,sverilog,include}.list; do
        if [[ -f $file ]]; then sha256sum "$file"; fi
    done
    find -L "$rtlDir/rtl" data/lib -type f -print0 | LC_ALL=C sort -z | xargs -0 -r sha256sum
}
inputs > "$run/inputs"
fingerprint() {
    sha256sum "$run/inputs" | cut -d' ' -f1
    sha256sum "$ddc" "$svf"
}
valid_cache() {
    [[ -s $ddc && -s $svf && -s $manifest ]] &&
        fingerprint > "$run/current" && cmp -s "$run/current" "$manifest"
}

# 启动 DC，检查退出状态、日志和输出文件
stage() {
    local name=$1 log="$run/$1.log" start=$SECONDS
    shift
    export read_rtl_switch=false
    if [[ $name == read ]]; then export read_rtl_switch=true; fi
    echo "Starting $name at $(date -Is), log=$log"
    touch "$run/$name.start"
    # 管道失败也先提取诊断，再返回原退出码。计时不含摘要生成。
    local dc_rc=0 summary_rc=0 elapsed
    "$dc" -f ./scripts/dc.tcl </dev/null 2>&1 | tee "$log" || dc_rc=$?
    elapsed=$((SECONDS-start))
    python3 -B logs/extract_error_warning.py --fail-on-error "$log" || summary_rc=$?
    if (( dc_rc != 0 )); then return "$dc_rc"; fi
    if (( summary_rc != 0 )); then return "$summary_rc"; fi
    grep -qx "DC_STAGE_DONE $name" "$log" || fail "Incomplete $name"
    local file
    for file in "$@"; do
        [[ -s $file && $file -nt "$run/$name.start" ]] || fail "Missing or stale $file"
    done
    echo "$name wall_seconds=$elapsed" | tee -a "$run/times"
}

# 按模式执行读取和编译
if [[ $mode == auto ]]; then
    if valid_cache; then mode=compile; else mode=all; fi
fi
if [[ $mode == read || $mode == all ]]; then
    : > "$manifest"
    stage read "$ddc" "$svf"
    inputs > "$run/after_read"
    cmp -s "$run/inputs" "$run/after_read" || fail "Inputs changed during read"
    fingerprint > "$manifest"
fi
if [[ $mode != read ]]; then
    valid_cache || fail "Missing or stale DDC/SVF. Run $0 all"
    [[ -s data/$TOP_MODULE.tcl ]] || fail "Missing constraints"
    # Restart from the read-stage SVF for each compile, never append old optimizations.
    cp -- "$svf" "$base.svf"
    stage compile "$base.v" "$base.ddc" "$base.sdc" "${base}_post_dc.sdf" \
        "$base.svf" rpts/{setup,hold,qor,check_timing_final}.rpt
    echo "Build complete. Review timing, DRC and coverage in rpts/."
fi
