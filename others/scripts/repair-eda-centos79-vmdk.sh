#!/usr/bin/env bash
# 一键修复 EDA_CentOS7.9 的 VMDK 快照描述符损坏。
# 默认执行 --apply；传 --dry-run 仅预演；其余参数原样传给 repair-vmdk-descriptor.py。
set -euo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
vmx="${VMX:-/run/media/vv/Data/Virtual Machines/EDA_CentOS_7.9/CentOS7.9.vmx}"

args=("$vmx")
apply=1
for arg in "$@"; do
  if [[ "$arg" == "--dry-run" ]]; then
    apply=0
  else
    args+=("$arg")
  fi
done
if (( apply )); then
  args+=(--apply)
fi

exec python3 -B "$script_dir/repair-vmdk-descriptor.py" "${args[@]}"
