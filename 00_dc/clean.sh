#!/usr/bin/env bash
# ===================== DC 清理用法（在 00_dc/ 下执行） =====================
# 清理前确认 DC 已退出，FM、ICC2 等下游不再使用本轮产物。
# 旧产物按原目录结构移到 ../tmp/dc_clean.XXXXXXXX/，该目录不适合长期保存。
#
# ./clean.sh --dry-run       预览常规清理，不移动文件
# ./clean.sh                 移走编译产物、报告及编译日志，保留 RTL 读取缓存
# ./clean.sh all --dry-run   预览完整清理
# ./clean.sh all             额外移走未映射 DDC/SVF、读取日志、WORK 和 alib 缓存
#
# 换设计或工艺库：先 ./clean.sh all，再按 run_dc.sh 顶部说明修改配置并全量综合。
# 仅改时序约束：先 ./clean.sh，再修改 data/<顶层>.tcl，运行 ./run_dc.sh auto。
# ===========================================================================
set -euo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")"
usage() { echo "Usage: ./clean.sh [all] [--dry-run]"; }
fail() { echo "DC clean: $*" >&2; exit 1; }
all=false
preview=false
for arg in "$@"; do
    case "$arg" in
        all) all=true ;;
        --dry-run) preview=true ;;
        -h|--help) usage; exit 0 ;;
        *) usage >&2; exit 2 ;;
    esac
done

# 不沿链接进入其他目录。锁文件和 WORK/.cache 目录始终原地保留。
[[ -f run_dc.sh && -f scripts/dc.tcl ]] || fail "Unexpected DC directory"
for dir in WORK WORK/.cache WORK/.dc.lock outputs rpts logs ../tmp; do
    [[ ! -L $dir ]] || fail "Refusing symlink: $dir"
done
if ! $preview; then
    mkdir -p WORK
    exec 9>>WORK/.dc.lock
    flock -n 9 || fail "DC or another cleanup is running"
elif [[ -f WORK/.dc.lock ]]; then
    exec 9<WORK/.dc.lock
    flock -n 9 || fail "DC or another cleanup is running"
fi

# 只选择流程生成的文件。普通清理保留未映射 DDC/SVF 和 read 日志。
shopt -s nullglob
items=()
for path in default.svf command.log filenames.log logs/compile{,_err_war}.log \
            WORK/.cache/compile.start rpts/*.rpt outputs/*.{v,ddc,svf,sdc,sdf}; do
    [[ -f $path ]] || continue
    case "$path" in
        outputs/*_unmapped.ddc|outputs/*_unmapped.svf) $all || continue ;;
    esac
    items+=("$path")
done
if $all; then
    shopt -s dotglob
    for path in logs/read{,_err_war}.log WORK/* WORK/.cache/* alib-*; do
        [[ -e $path || -L $path ]] || continue
        case "$path" in
            WORK/.dc.lock|WORK/.cache|WORK/.cache/compile.start) continue ;;
            alib-*) [[ -d $path && $path =~ ^alib-[0-9]+$ ]] || continue ;;
        esac
        items+=("$path")
    done
fi

if (( ${#items[@]} == 0 )); then echo "Nothing to move."; exit 0; fi
if $preview; then
    printf 'Would move: %q\n' "${items[@]}"
    exit 0
fi

# 保留相对目录，方便查找和恢复。中途失败时可按已打印的路径核对。
mkdir -p ../tmp
dest=$(mktemp -d ../tmp/dc_clean.XXXXXXXX)
echo "DC archive: $(realpath "$dest")"
mkdir -p "$dest"/{outputs,rpts,logs,WORK/.cache}
for path in "${items[@]}"; do
    mv -T -- "$path" "$dest/$path"
done
echo "Moved ${#items[@]} entries."
