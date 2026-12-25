#!/usr/bin/env bash
# ===================== DC 综合用法（在 00_dc/ 下执行） =====================
# 首次接入或更换设计、工艺库时，按以下顺序操作：
# 1. 确认旧产物不再使用，先 ./clean.sh all 将其移到 ../tmp/。
# 2. 修改下方 rtlDir、TOP_MODULE、核数和综合开关。相对路径以 00_dc/ 为基准。
# 3. 检查 RTL 根目录的 rtl_verilog.list、rtl_sverilog.list、rtl_include.list。
#    可用 python3 scripts/rtl_filelist.py --root <RTL工程目录> --check 核对清单。
# 4. 准备 data/lib/ 下的 .db，在 scripts/00_setup.tcl 配置标准单元、SRAM 和 IO 库。
#    核对 scripts/02_compile.tcl 的 SS/FF 配对规则，SS 用于映射，FF 仅用于最小延迟。
# 5. 按实际设计编写 data/<顶层>.tcl，核对时钟、IO 延迟、负载和时序例外。
#    若有专用后处理，检查 data/<顶层>_post.tcl 中的实例和库单元。
# 6. 运行 ./run_dc.sh all，检查 logs/*_err_war.log、rpts/qor_summary.rpt 和 outputs/。
#
# ./run_dc.sh all       重新读取 RTL 并综合
# ./run_dc.sh read      只读取、展开和检查 RTL，生成未映射 DDC 和配套 SVF
# ./run_dc.sh compile   复用读取结果进行综合，缓存无效时停止
# ./run_dc.sh auto      默认模式，缓存有效则复用，否则执行 all
# 仅改约束时先 ./clean.sh，修改约束后运行 ./run_dc.sh auto 即可。
# ===========================================================================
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

source ./scripts/dc_runtime.sh

# 按模式执行读取和编译
if [[ $mode == auto ]]; then
    if valid_cache; then mode=compile; else mode=all; fi
fi
if [[ $mode == read || $mode == all ]]; then
    : > "$ready"  # 空标记无效，读取失败或中断后禁止复用
    stage read "$ddc" "$svf"
    inputs_unchanged || fail "Inputs changed during read"
    printf '%s\n' "$context" > "$ready"
fi
if [[ $mode != read ]]; then
    valid_cache || fail "Missing or stale DDC/SVF. Run $0 all"
    [[ -s data/$TOP_MODULE.tcl ]] || fail "Missing constraints"
    stage compile "${base}_post_compile.ddc" "${base}_post_compile.svf" "$base.v" "$base.ddc" "$base.sdc" "${base}_post_dc.sdf" \
        "$base.svf" rpts/{setup,hold,qor,check_timing_final}.rpt
    summary=$(python3 -B scripts/qor_summary.py "$TOP_MODULE" --since "$cache/compile.start")
    printf '%s\n' "$summary" | tee rpts/qor_summary.rpt
    echo "Build complete. Review timing, DRC and coverage in rpts/."
fi
