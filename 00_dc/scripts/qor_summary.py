"""Summarize one DC compile from its stage directory. No external packages."""
import argparse
import re
from decimal import Decimal
from collections import Counter
from pathlib import Path

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("top")
parser.add_argument("--since", type=Path, help="require fresh reports and stage markers")
parser.add_argument("--compare", type=Path, nargs=2, metavar=("OLD", "NEW"),
                    help="compare two saved qor_summary.rpt files")
args = parser.parse_args()
top = args.top
start = args.since.stat().st_mtime_ns if args.since else None


def read(name):
    path = Path(name)
    if start is not None and path.stat().st_mtime_ns <= start:
        raise SystemExit(f"报告过期: {name}")
    text = path.read_text(errors="replace")
    if not text.strip() or (not name.endswith("_err_war.log") and re.search(r"^\s*(?:Error|Fatal):", text, re.M)):
        raise SystemExit(f"文件为空或包含错误: {name}")
    if path.suffix == ".rpt" and re.search(r"^Design\s*:", text, re.M):
        if field(text, r"^Design\s*:\s*(\S+)") != top:
            raise SystemExit(f"报告顶层不符: {name}")
    return text


def field(text, pattern, default="N/A"):
    match = re.search(pattern, text, re.M)
    return match[1] if match else default


def report(name):
    return read(f"rpts/{name}.rpt")


def saved_metrics(path):
    text = path.read_text(encoding="utf-8")
    if not text.startswith(top + " "):
        parser.error(f"顶层不匹配: {path}")
    metrics = {}
    corners = []
    for name in ("setup", "hold"):
        row = re.search(rf"^{name}\s+(\S+)\s+最差 slack (\S+) ns  TNS (\S+) ns  违规路径 (\d+)$", text, re.M)
        if not row:
            parser.error(f"缺少 {name} 数据: {path}")
        corners.append(row[1])
        for label, value in zip(("slack(ns)", "TNS(ns)", "paths"), row.groups()[1:]):
            metrics[f"{name} {label}"] = Decimal(value)
    for label, unit in (("Total cell area", ""), ("Total Dynamic Power", " mW"),
                        ("Cell Leakage Power", " uW"), ("compile 总耗时(s)", "")):
        value = field(text, "^" + re.escape(label) + r"\s+([\d.eE+-]+)" + unit + r"(?: |$)")
        metrics[label + unit] = None if value == "N/A" else Decimal(value)
    for key in ("min_capacitance", "max_capacitance", "max_transition", "max_fanout",
                "unconstrained_endpoints", "loops"):
        value = field(text, rf"\b{key}[= ](\d+)")
        metrics[key] = None if value == "N/A" else Decimal(value)
    return corners, metrics


if args.compare:
    old, new = map(saved_metrics, args.compare)
    if old[0] != new[0]:
        parser.error("时序角点不同，请分开复核")
    print(top, *old[0], "请另核对约束、工具版本和活动率")
    print(f"{'Metric':<27} {'Old':>15} {'New':>15} {'New-Old':>15}")
    for key, before in old[1].items():
        after = new[1][key]
        if before is None or after is None:
            print(f"{key:<27} N/A")
        else:
            print(f"{key:<27} {before:>15} {after:>15} {after-before:>+15f}")
    raise SystemExit(0)


qor = report("qor")
log = read("logs/compile.log")
errors = read("logs/compile_err_war.log")
if not re.search(r"^Fatal: 0 \| Error: 0 \| Warning: \d+$", errors, re.M):
    raise SystemExit("请检查编译日志摘要")
area = report(top + ".area")
power = report(top + ".power")
gating = report("clock_gating")
check = report("check_timing_final")
constraints = report(top + ".constraint")
if "DC_STAGE_DONE compile" not in log or "-all_violators" not in constraints:
    raise SystemExit("缺少编译完成标记或全违规报告")
print(top, field(qor, r"^Version:\s*(.*)"), field(qor, r"^Date\s*:\s*(.*)"))
for name, prefix in [("setup", "Design"), ("hold", r"Design \(Hold\)")]:
    timing = report(name)
    slacks = re.findall(r"slack \((?:MET|VIOLATED)\)\s+([-+.\deE]+)", timing)
    totals = re.search(prefix + r"\s+WNS:\s*\S+\s+TNS:\s*(\S+)\s+Number of Violating Paths:\s*(\d+)", qor)
    if not totals or not slacks:
        raise SystemExit(f"无法读取 {name} 时序")
    worst = min(map(float, slacks))
    tns = -abs(float(totals[1])) or 0.0
    corner = field(timing, r"Operating Conditions:\s*(\S+)")
    print(f"{name:5} {corner}  最差 slack {worst:+.5f} ns  TNS {tns:.2f} ns  违规路径 {totals[2]}")

counts = Counter()
section = "unknown"
for line in constraints.splitlines():
    header = re.fullmatch(r"\s*([a-z_]+)(?:/\w+)?(?: \(.*group\))?\s*", line)
    if line.strip().lower().endswith(" constraints"):
        section = "_".join(line.lower().split()[:-1])
    elif header:
        section = header[1]
    # A violating net may be followed by one PIN detail per load.
    if "(VIOLATED" in line and not re.match(r"\s*PIN\s*:", line):
        counts[section] += 1
if not constraints.rstrip().endswith("\n1"):
    raise SystemExit("约束报告未正常结束")
drc = ("min_capacitance", "max_capacitance", "max_transition", "max_fanout")
print("电气违规（排除 PIN 明细）", "  ".join(f"{key}={counts[key]}" for key in drc))
print("其余违规行", {k: v for k, v in counts.items() if k not in drc})
for key, pattern in [("loops", r"(\d+) timing loops"),
                     ("unconstrained_endpoints", r"(\d+) end-points? .*not constrained")]:
    block = field(check, rf"Checking {key}\.\.\.([\s\S]*?)(?=Information: Checking|\Z)", "")
    value = field(block, pattern, "N/A" if not block or "Warning:" in block else "0")
    print(key, value)
for key in ("Total cell area", "Combinational area", "Noncombinational area", "Macro/Black Box area"):
    print(key, field(area, "^" + key + r":\s*(\S+)"))
for key in ("Total Dynamic Power", "Cell Leakage Power"):
    print(key, field(power, key + r"\s*=\s*(\S+\s+\w+)"), "(估算)")
for key in ("Clock gating elements", "gated registers", "ungated registers"):
    print(key, field(gating, "Number of " + key + r"\s*\|\s*([^|\n]+)").strip())
vt = {k: int(v) for k, v in re.findall(r"^DC_VT ([HRL]VT) (\d+)$", log, re.M)}
total = sum(vt.values())
leaves = int(field(log, r"^DC_LEAVES (\d+)", "0"))
if total and len(vt) == 3 and leaves >= total:
    print("VT", "  ".join(f"{k}={v} ({v/total:.2%})" for k, v in vt.items()),
          "未分类", leaves-total)
else:
    print("VT N/A（缺少统计或库后缀不匹配）")
hold = field(log, r"^DC_HOLD (true|false)$")
for step in ("main", "hold"):
    seconds = field(log, rf"^DC_TIME {step} (\d+)$")
    if step == "hold" and hold == "false":
        seconds = "关闭"
    if args.since and seconds == "N/A":
        raise SystemExit(f"缺少 {step} 计时")
    print(step, seconds, "s" if seconds.isdigit() else "")
print("compile 总耗时(s)", field(log, r"^compile wall_seconds=(\d+)"))
print("会话内存(含子进程)", field(log, r"including child processes (\S+ Mbytes)"))
print("compile", field(errors, r"^(Fatal: .*Warning: \d+)"))
