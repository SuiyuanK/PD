#!/usr/bin/env bash
# 在 03_fm_post_pr 下先运行 ./run_fm.sh --check，确认 DC 与 Chip Finish 来自同一设计。
# ./run_fm.sh 正式比较两份逻辑网表。日志在 log/，上轮产物移到 PD/tmp/。
# 只检查输入无需 FM 许可证。路径相对本阶段目录，也可通过环境变量覆盖。
set -Eeuo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")"

# ---------- 项目配置 ----------
export TOP_MODULE="${TOP_MODULE:-soc_pad_wrapper}"
export DC_OUTPUTS="${DC_OUTPUTS:-${post_dc_Dir:-../00_dc/outputs}}"
export PR_OUTPUTS="${PR_OUTPUTS:-${post_pr_Dir:-../02_pr/outputs}}"
# ---------- 以下为运行流程 ----------
fail() { echo "FM ERROR: $*" >&2; exit 1; }
usage="Usage: $0 [--check|run]"
(( $# <= 1 )) || fail "$usage"
case ${1:-run} in
    --check|run) ;;
    *) fail "$usage" ;;
esac

export FM_REFERENCE="$DC_OUTPUTS/$TOP_MODULE.v"
archive="$PR_OUTPUTS/$TOP_MODULE.v.gz"
export FM_IMPLEMENTATION="$archive"
FM_CHECK_ONLY=1 tclsh scripts/run_fm.tcl
if [[ ${1:-run} == --check ]]; then
    bytes=$(gzip -dc -- "$archive" | wc -c)
    (( bytes > 0 )) || fail "Empty PR netlist: $archive"
    echo "Input files and gzip integrity checked. Formality was not run."
    exit 0
fi

for tool in fm_shell gzip flock python3; do
    command -v "$tool" >/dev/null || fail "Missing $tool"
done
extractor=../00_dc/logs/extract_error_warning.py
[[ -r $extractor ]] || fail "Missing $extractor"
mkdir -p log ../tmp
exec 9>>log/.fm.lock
flock -n 9 || fail "Post-PR Formality already running"
work=$(mktemp -d ../tmp/fm_post_pr.XXXXXXXX)
export TMPDIR="$work" TMP="$work" TEMP="$work"
export FM_CHECK_ONLY=0 FM_IMPLEMENTATION="$work/implementation.v"
# 仅解压逻辑网表，不回退到带电源或 LVS 网表。解压失败保留上轮日志。
gzip -dc -- "$archive" >"$FM_IMPLEMENTATION"
[[ -s $FM_IMPLEMENTATION ]] || fail "Empty PR netlist: $archive"
echo "FM work directory: $work"
mkdir "$work/previous"
for item in FM_INFO formality_svf tmp_work formality.log log/fm.log log/fm_err_war.log; do
    if [[ -e $item ]]; then mv -- "$item" "$work/previous/"; fi
done

rc=0
fm_shell -64bit -file ./scripts/run_fm.tcl </dev/null 2>&1 | tee log/fm.log || rc=$?
diagnostics=0
python3 -B "$extractor" --fail-on-error log/fm.log || diagnostics=$?
if (( rc )); then exit "$rc"; fi
if (( diagnostics )); then exit "$diagnostics"; fi
grep -qx FM_VERIFY_PASS log/fm.log || fail "Verification did not pass"
