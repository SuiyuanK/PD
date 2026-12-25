#!/usr/bin/env bash
set -Eeuo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")"

export TOP_MODULE="${TOP_MODULE:-soc_pad_wrapper}"
export rtlDir="${rtlDir:-../../LZR_ASIC}"
export DC_OUTPUTS="${DC_OUTPUTS:-../00_dc/outputs}"
fail() { echo "FM ERROR: $*" >&2; exit 1; }
source ../00_dc/scripts/rtl_inputs.sh

case ${1:-run} in
    --check) FM_CHECK_ONLY=1 tclsh scripts/run_fm.tcl; exit ;;
    run) export FM_CHECK_ONLY=0 ;;
    *) fail "Usage: $0 [--check|run]" ;;
esac
command -v fm_shell >/dev/null || fail "Missing fm_shell"
mkdir -p log ../tmp
exec 9>log/.fm.lock
flock -n 9 || fail "Formality already running"
previous=$(mktemp -d ../tmp/fm.XXXXXXXX)
for item in FM_INFO formality_svf tmp_work log/fm.log log/fm_err_war.log; do
    if [[ -e $item ]]; then mv -- "$item" "$previous/"; fi
done
echo "Previous FM files: $previous"
export TMPDIR="$previous" TMP="$previous" TEMP="$previous"
rc=0
fm_shell -64bit -file ./scripts/run_fm.tcl </dev/null 2>&1 | tee log/fm.log || rc=$?
python3 -B ../00_dc/logs/extract_error_warning.py --fail-on-error log/fm.log
if ((rc)); then exit "$rc"; fi
grep -qx FM_VERIFY_PASS log/fm.log || fail "Verification did not pass"
