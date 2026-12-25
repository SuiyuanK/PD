# 由 run_dc.sh 加载，沿用入口的严格模式和工作目录。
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
ready=WORK/.rtl_ready
cache=WORK/.cache
mkdir -p "$cache"
exec 9>WORK/.dc.lock
flock -n 9 || fail "Another run is using WORK"

source ./scripts/rtl_inputs.sh

# 标记记录顶层、工程、工具和清单状态。仅修改编译选项不影响 RTL。
rtl_context() {
    printf '%s\n' "$TOP_MODULE" "$(realpath "$rtlDir")" "$(realpath "$dc")"
    local file
    for file in "$rtlDir"/rtl_{verilog,sverilog,include}.list; do
        if [[ -f $file ]]; then stat -Lc '%n %y %s' "$file"; fi
    done
}

# 从读取开始计时，避免漏掉 DC 展开期间的修改。目录时间也能反映增删文件。
inputs_unchanged() {
    local changed
    changed=$(find -L "$rtlDir/rtl" data/lib scripts/{dc,00_setup,rtl_paths,01_read_rtl}.tcl scripts/rtl_inputs.sh "$dc" \
        -newer "$cache/read.start" -print -quit) || return 1
    [[ -z $changed && $(rtl_context) == "$context" ]]
}

valid_cache() {
    [[ -s $ready && -s $ddc && -s $svf && -f $cache/read.start ]] &&
        [[ $ddc -nt $cache/read.start && $svf -nt $cache/read.start ]] &&
        [[ ! $ddc -nt $ready && ! $svf -nt $ready && $(<"$ready") == "$context" ]] &&
        inputs_unchanged
}
context=$(rtl_context)

# 启动 DC，检查退出状态、日志和输出文件
stage() {
    local name=$1 log="logs/$1.log" start=$SECONDS
    shift
    if [[ -e $log || -e logs/${name}_err_war.log ]]; then
        local previous item
        mkdir -p ../tmp
        previous=$(mktemp -d ../tmp/dc_logs.XXXXXXXX)
        for item in "$log" "logs/${name}_err_war.log"; do
            if [[ -e $item ]]; then mv -- "$item" "$previous/"; fi
        done
        echo "Previous $name logs: $previous"
    fi
    export read_rtl_switch=false
    if [[ $name == read ]]; then export read_rtl_switch=true; fi
    echo "Starting $name at $(date -Is), log=$log"
    touch "$cache/$name.start"
    # 管道失败也先提取诊断，再返回原退出码。计时不含摘要生成。
    local dc_rc=0 summary_rc=0 elapsed
    "$dc" -f ./scripts/dc.tcl </dev/null 2>&1 | tee "$log" || dc_rc=$?
    elapsed=$((SECONDS-start))
    echo "$name wall_seconds=$elapsed" | tee -a "$log"
    python3 -B logs/extract_error_warning.py --fail-on-error "$log" || summary_rc=$?
    if (( dc_rc != 0 )); then return "$dc_rc"; fi
    if (( summary_rc != 0 )); then return "$summary_rc"; fi
    grep -qx "DC_STAGE_DONE $name" "$log" || fail "Incomplete $name"
    local file
    for file in "$@"; do
        [[ -s $file && $file -nt "$cache/$name.start" ]] || fail "Missing or stale $file"
    done
}
