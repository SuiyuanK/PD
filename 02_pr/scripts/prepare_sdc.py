#!/usr/bin/env python3
"""为 ICC2 预处理 DC write_sdc 的输出。只识别顶层、字面写出的命令。

在 02_pr/ 下运行（Python 3.8+，需要 tkinter 的 Tcl 接口，无需图形桌面）：
  python3 scripts/prepare_sdc.py --dry-run
  python3 scripts/prepare_sdc.py --write
  python3 scripts/prepare_sdc.py --keep-case-analysis --dry-run
  python3 scripts/prepare_sdc.py --keep-ideal-network --dry-run
  python3 scripts/prepare_sdc.py path/to/top.sdc -o path/to/top.pr.sdc

默认从 ../00_dc/outputs/ 读取 soc_pad_wrapper.sdc，支持 DC_OUTPUTS 和
TOP_MODULE。无写入选项时只预览。写出副本后需在 ICC2 场景中显式选用。
"""
import argparse
import os
import re
import sys
from collections import Counter
from pathlib import Path

PR = Path(__file__).resolve().parents[1]

# 原脚本的约束处理依据（保留原文，供复查）
# 复位约束按下方当前策略处理。set_false_path 不能替代 set_case_analysis，
# 仅注释常量约束也不能保证恢复 recovery/removal 检查。
#     用于 PR 阶段取消 DC 侧遗留、但在 PR 中不再适用或不该保留的约束：
#       - set_ideal_network：避免在 ICC2 中继续传播理想网络约束，影响 CTS / 时序优化
#       - set_max_area：面积约束在 PR 阶段无意义（由 floorplan/utilization 决定），应去掉
#       - set_case_analysis：常用于 DC 阶段把复位等信号钉成常量以辅助优化，但会做常量
#         传播，禁用异步复位 recovery/removal 时序检查，并可能影响复位树的 transition/
#         capacitance 收敛。PR/STA 阶段应改由 set_false_path 声明异步路径，故注释掉。
#       - set_max_fanout：该命令在 ICC2 中不被支持（man 显示 "This command is not
#         supported"），读入后不会对 fanout DRC 起任何作用，留着只会产生 warning 并
#         误导约束阅读。clk 由 CTS 建树、reset 树由 transition/load DRC 驱动 buffer
#         插入，均不依赖此命令，故一律注释。

# 当前处理策略
# 面积由 Floorplan 规划。ICC2 T-2022.03 对 set_max_fanout 报 CSTR-011 并忽略。
# CTS 前的理想时钟分析无需沿用 DC 的 set_ideal_network。默认注释该命令，
# 让 ICC2 可在布局阶段优化 reset 等高扇出网络。时钟定义及生成时钟约束保留。
# 若流程需暂时保留理想网络，使用 --keep-ideal-network 并明确解除约束的阶段。
# 默认注释所有顶层 set_case_analysis。接入新设计时，按时序场景逐项核对需要保留的常量。
# soc_pad_wrapper 旧版 SDC 将 reset 固定为 0（无效电平）。注释后仍有
# set_false_path，需单独核对复位释放的 recovery/removal 覆盖。
# 新版从 DC 端移除这两项，保留 reset 输入延迟，不能混用旧版约束。
# 扫描测试属于 DFT。若有扫描链、时钟选择或其他模式常量，先用
# --keep-case-analysis 保留原约束，再按各模式的测试协议核对或重设。
# 例如高有效 scan_en 在功能模式为 0，Scan Shift 为 1，Scan Capture 通常为 0。
DEFAULT_REMOVE = ("set_max_area", "set_max_fanout", "set_case_analysis", "set_ideal_network")
REVIEW = ("set_false_path",)


def commands(text, tcl):
    """以 Tcl info complete 判断括号、引号和续行是否闭合，不执行输入。"""
    start, line = 0, 1
    for sep in re.finditer(r";|\n|\Z", text):
        part = text[start:sep.end()]
        if not part:
            continue
        if sep[0] == ";":
            # 注释中的分号和转义分号都不能结束一条命令。
            before = part[:-1]
            escapes = len(before) - len(before.rstrip("\\"))
            if part.lstrip().startswith("#") or escapes % 2:
                continue
        if not tcl.call("info", "complete", part):
            continue
        yield line, part
        start = sep.end()
        line += part.count("\n")
    if start < len(text):
        raise ValueError(f"第 {line} 行开始的 Tcl 命令未闭合")


def prepare(text, remove, tcl):
    result, counts = [], Counter()
    for line, part in commands(text, tcl):
        # 只比对完整命令名，保留同名前缀、注释和 Tcl 过程体。
        match = re.match(r"\s*(\w+)(?=\s|;|\\\n|$)", part)
        name = match[1] if match else ""
        if name in DEFAULT_REMOVE or name in REVIEW:
            counts[name] += 1
        if name in remove:
            print(f"  L{line:<5} 注释  {part.strip().splitlines()[0]}")
            part = "".join("# " + row for row in part.splitlines(keepends=True))
            # 同一行分号后的下一条命令必须移到新行，避免一起被注释。
            if part.endswith(";"):
                part += "\n"
        result.append(part)
    for name in DEFAULT_REMOVE + REVIEW:
        action = "注释" if name in remove else "保留"
        print(f"{action} {name:<20} {counts[name]} 条")
    return "".join(result)


def align_soc(text):
    """只适配当前 DC 导出的同源分频器和 256 对 RO 时钟，结构变化先复核。"""
    div = "u_soc_top_ASIC_u_clk_divider_100m"
    # 8.6.12 层级输出漏计首级时钟树延迟，定义点移至寄存器 Q，边沿不变。
    # 新 DC 直接从 Q 建钟。兼容旧版层级输出，逐个检查主源、边沿和唯一性。
    lines = text.split("\n")
    for name, signal, waveform in (("cpu_clk", "clk_33m", "-edges {1 3 7}"),
                                   ("sys_clk", "clk_50m", "-divide_by 2")):
        target = f"[get_pins {div}/{signal}_reg/Q]"
        legacy = f"[get_pins {div}/{signal}]"
        suffix = f" -name {name} -source [get_pins {div}/clk_in] {waveform}"
        indices = [i for i, line in enumerate(lines)
                   if re.match(r"^\s*create_generated_clock\s", line)
                   and re.search(rf"\s-name\s+{name}(?=\s|$)", line)]
        if len(indices) != 1:
            raise ValueError(f"{name} 应有且仅有一个生成时钟定义")
        i = indices[0]
        clock = " ".join(lines[i].split())
        if clock == f"create_generated_clock {legacy}{suffix}":
            lines[i] = lines[i].replace(legacy, target, 1)
            print(f"{name} 旧版定义点迁移至 {target}")
        elif clock != f"create_generated_clock {target}{suffix}":
            raise ValueError(f"{name} 定义点、源或波形已变化，请复核")
    edits = {}
    # 仅 RO -> sys 使用 0/10 ns 数据预算。反向、AXI 和 UART 例外不动。
    # 忽略该方向时钟延迟不等于异步采样安全，仍需单独做 CDC 检查。
    ro = " ".join(f"[get_clocks {prefix}{i}]" for i in range(256)
                  for prefix in ("ro_", "ro_div4_"))
    tail = f"  -from [list {ro}]  -to [get_clocks sys_clk]"
    for cmd in ("set_min_delay 0", "set_max_delay 10"):
        edits[cmd + tail] = cmd + " -ignore_clock_latency" + tail
    for old, new in edits.items():
        if lines.count(old) != 1 or new in lines:
            raise ValueError(f"soc_pad_wrapper 约束不唯一或已变化，复核 {old[:64]}")
        lines[lines.index(old)] = new
    print("soc_pad_wrapper: cpu_clk、sys_clk 定义在分频寄存器 Q，RO -> sys_clk 0/10 ns 忽略时钟延迟")
    return "\n".join(lines)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("input", nargs="?", type=Path, help="原始 SDC 路径")
    parser.add_argument("-o", "--output", type=Path, help="指定输出副本路径，默认写入 data/<顶层>.pr.sdc")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--dry-run", action="store_true", help="只列出拟处理的命令")
    mode.add_argument("--write", action="store_true", help="写出独立的 PR 副本")
    parser.add_argument("--keep-ideal-network", action="store_true", help="保留所有 set_ideal_network（默认注释）")
    parser.add_argument("--keep-case-analysis", action="store_true",
                        help="保留所有 set_case_analysis（默认注释），用于核对 DFT 等模式约束")
    args = parser.parse_args()

    try:
        from tkinter import Tcl
    except ImportError:
        parser.error("需要 Python tkinter 的 Tcl 接口，请使用已配置该接口的 Python 环境")

    base = PR / os.environ.get("DC_OUTPUTS", "../00_dc/outputs")
    top = os.environ.get("TOP_MODULE", "soc_pad_wrapper")
    src = args.input or base / (top + ".sdc")
    dst = args.output or PR / "data" / (src.stem + ".pr.sdc")
    if src.suffix.lower() != ".sdc" or dst.suffix.lower() != ".sdc":
        parser.error("输入和输出都必须是 .sdc 文件")
    if not src.is_file():
        parser.error(f"找不到 SDC 文件 {src}")
    if dst.is_symlink() or dst.resolve() == src.resolve() or (dst.exists() and src.samefile(dst)):
        parser.error("输出不能指向原文件或符号链接")
    text = src.read_bytes().decode("utf-8-sig")
    if not re.search(r"(?m)^[ \t]*[^\s#]", text) or "\0" in text:
        parser.error("SDC 为空、只有注释或含有 NUL 字符")
    newline = "\r\n" if "\r\n" in text else "\n"
    text = text.replace("\r\n", "\n")
    if "\r" in text:
        parser.error("不支持单独的 CR 换行")
    remove = set(DEFAULT_REMOVE)
    if args.keep_case_analysis:
        remove.discard("set_case_analysis")
    if args.keep_ideal_network:
        remove.discard("set_ideal_network")
    print(f"输入 {src.resolve()}\n输出 {dst.resolve()}")
    converted = prepare(text, remove, Tcl())
    if src.stem == "soc_pad_wrapper":
        converted = align_soc(converted)
    if args.dry_run or not (args.write or args.output):
        print("仅预览，未写入文件")
        return
    data = converted.replace("\n", newline).encode("utf-8")
    if dst.is_file() and dst.read_bytes() == data:
        print("输出已一致，未重复写入")
        return
    if dst.exists():
        parser.error(f"输出已存在且内容不同，请用 -o 另选路径：{dst}")
    # 独占创建，避免覆盖旧设计约束或其他用户文件。
    with dst.open("xb") as stream:
        stream.write(data)
    print("已写出 PR 副本，原始 SDC 未修改")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError) as error:
        sys.exit(f"SDC 处理失败：{error}")
