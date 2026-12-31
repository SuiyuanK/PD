#!/usr/bin/env python3
"""只读汇总 ICC2 01～09 证据。默认 python3 scripts/qor_summary.py，详见 --help。"""
import argparse
import json
import re
from pathlib import Path

STAGES = "import_netlist floorplan power_routing place_opt cts cts_opt route route_opt chipfinish".split()
NUM = r"[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?"


def audit(root, number, top, experiment, clocks):
    name = STAGES[number - 1]
    stage = f"{number:02}"
    directory = root / "rpts" / name
    if experiment:
        directory = root / ("reports" if number == 6 else "reports" + stage)
    lib = root / "nlib" / f"{top}_{stage}_{name}.nlib"
    gaps, violations = [], []
    row = dict(stage=stage, name=name, library=str(lib), reports=str(directory),
               missing=gaps, findings=violations, source=None)
    for file in (lib / "lib.ndm", lib / top / "design.ndm"):
        if not file.is_file() or not file.stat().st_size:
            gaps.append(f"缺少 {file.relative_to(root)}")
    if number >= 3 and not directory.is_dir():
        gaps.append(f"缺少报告目录 {directory.relative_to(root)}")
        return row
    if number <= 2:
        gaps.append("仅核对 NDM 文件，需另查导入日志或 IO/生成时钟检查")
        return row

    def read(path):
        path = directory / path
        label = str(path.relative_to(directory))
        if not path.is_file() or not path.stat().st_size:
            gaps.append(label)
            return ""
        text = path.read_text(errors="replace")
        if re.search(r"^\s*(Error|Fatal):", text, re.M):
            violations.append(f"{label} 含错误")
        design = re.search(r"^Design\s*:\s*(\S+)", text, re.M)
        if design and design[1] != top:
            gaps.append(f"{label} 顶层不符 {design[1]}")
            return ""
        return text

    def count(key, text, pattern):
        matches = re.findall(pattern, text, re.M)
        if key == "route_open" and len(set(matches)) == 1:
            matches = matches[:1]  # check_routes 在连通检查和最终摘要中各打印一次
        if len(matches) != 1:
            gaps.append(key)
            return
        row[key] = int(matches[0])
        if row[key]:
            violations.append(f"{key}={row[key]}")

    # 独立回读优先。一旦有回读目录，不能用主会话的数字补齐残缺的回读。
    rb = number >= 5 and (directory / "readback").is_dir()
    prefix = "readback/" if rb else ""
    pg = "check_pg_connectivity.rpt" if number <= 5 else prefix + "pg.rpt"
    if number == 9 and not rb:
        pg = "check_pg_connectivity.rpt"
    connectivity = read(pg)
    floating = {}
    for net, block in re.findall(r"Verify net (\S+) connectivity(.*?)(?=Verify net |\Z)",
                                 connectivity, re.S):
        entries = re.findall(r"Number of floating (.+?):\s*(\d+)", block)
        if len(entries) != 7:
            gaps.append(f"{net} 浮空统计不完整")
        floating[net] = {kind: int(n) for kind, n in entries}
        for kind, n in entries:
            if int(n):
                violations.append(f"{net} floating {kind}={n}")
    row["floating"] = floating
    if not {"VDD", "VSS"} <= floating.keys():
        gaps.append("VDD/VSS 连通性")
    if number == 3:
        count("pg_drc", read("check_pg_drc.rpt"), r"Total number of errors found:\s*(\d+)")
        via = read("check_pg_missing_vias.rpt")
        values = re.findall(r"Number of missing vias:\s*(\d+)", via)
        if not floating or len(values) != len(floating):
            gaps.append("PG 缺孔统计不完整")
        else:
            row["missing_vias"] = sum(map(int, values))
            if row["missing_vias"]:
                violations.append(f"missing_vias={row['missing_vias']}")
        return row

    legality = "readback/legality.rpt" if rb and number >= 6 else "check_legality.rpt"
    count("legality", read(legality), r"^Total Violations(?:[ \t]+\d+){3}[ \t]+(\d+)[ \t]*$")
    if number >= 5 and not rb:
        gaps.append("没有独立回读")
    source = "report_qor.rpt"
    if number == 5:
        source = "readback/after.qor.rpt"
    elif rb:
        source = "readback/qor.rpt"
    row["source"] = source
    qor = read(source)
    for mode in ("Setup", "Hold"):
        matches = re.findall(rf"^Design[ \t]+\({mode}\)[ \t]+({NUM}|--)[ \t]+({NUM})[ \t]+(\d+)[ \t]*$",
                             qor, re.M)
        if len(matches) != 1 or matches[0][0] == "--":
            if mode == "Setup" or number >= 6:
                gaps.append(f"{mode} 未分析或统计不唯一")
            continue
        wns, tns, nve = matches[0]
        row[mode] = dict(wns=float(wns), tns=float(tns), nve=int(nve))
        if int(nve) or float(wns) < 0 or float(tns) < 0:
            violations.append(mode)
    area = re.search(rf"^Cell Area \(netlist\):\s*({NUM})", qor, re.M)
    if area:
        row["area"] = float(area[1])
    else:
        gaps.append("netlist area")
    count("qor_nets", qor, r"^Nets with DRC Violations:\s*(\d+)")
    if rb:
        for clock in clocks:
            for kind in (["setup"] if number == 5 else ["max", "min"]):
                path = f"readback/{clock}.{kind}.rpt"
                text = read(path)
                if text and not re.search(rf"^\s*slack\s+\([^)]+\)\s+{NUM}", text, re.M):
                    gaps.append(f"{path} 缺少有效 slack")
    if number >= 6:
        scenario = read(prefix + "scenarios.rpt" if rb or number == 6 else "restored.rpt")
        flags = re.findall(r"^\s*(true|false)\s+(true|false)\s+(true|false)\s+", scenario, re.M)
        for idx, label in [(1, "Setup"), (2, "Hold")]:
            if not any(f[0] == f[idx] == "true" for f in flags):
                gaps.append(f"缺少活动 {label} 场景")
    # 04 的原始清单和后续阶段的逐脚检查口径不同，仅统计当前清单。
    tie = directory / "tie_cells.rpt"
    if experiment:
        tie = root / ("read" if number == 6 else "read" + stage) / "map.rpt"
    if number not in (5, 9):
        if tie.is_file():
            mapping = tie.read_text(errors="replace").splitlines()
            row["ties"] = sum(line.startswith("DRIVER ") for line in mapping)
            row["loads"] = sum(line.startswith("LOAD ") for line in mapping)
            if not row["ties"] or not row["loads"]:
                gaps.append("Tie 清单缺少驱动或负载")
        else:
            gaps.append("缺少 Tie 清单")
    if experiment:
        for phase in ("run", "read"):
            work = root / (phase if number == 6 else phase + stage)
            status, log = work / "status", work / "log"
            if not status.is_file() or not log.is_file():
                gaps.append(f"{work.name} 缺少退出状态或日志")
                continue
            if status.read_text().strip() != "0":
                violations.append(f"{work.name} 退出异常")
            text = log.read_text(errors="replace")
            if re.search(r"^\s*(Error:|Fatal\b)", text, re.M | re.I):
                violations.append(f"{work.name} 日志含错误")
            if phase == "read":
                count_line = re.search(r"^DELAY_COUNT (\d+)$", text, re.M)
                if count_line:
                    row["delay_cells"] = int(count_line[1])
                    listing = directory / "readback/delay.rpt"
                    if not listing.is_file() or len(listing.read_text().splitlines()) != row["delay_cells"]:
                        gaps.append("DEL 清单缺失或数量不一致")
    if number >= 7:
        routes = read("check_routes.rpt")
        count("geometry", routes, r"^Total number of DRCs = (\d+)")
        count("antenna", routes, r"^Total number of antenna violations = (\d+)")
        count("route_open", routes, r"^Total number of open nets = (\d+)")
        block = routes.partition("DRC-SUMMARY:")[2].split("\n\n", 1)[0]
        types = re.findall(r"^[ \t]+(.+?) :[ \t]+(\d+)$", block, re.M)
        row["drc_types"] = {key: int(value) for key, value in types}
        if sum(row["drc_types"].values()) != row.get("geometry"):
            gaps.append("几何 DRC 分类与总数不符")
        lvs = read("check_lvs.rpt")
        for key, label in [("short", "short violations"), ("open", "open nets"),
                           ("floating_route", "floating route violations")]:
            count(key, lvs, rf"^Total number of {label} is (\d+)")
    if number == 9:
        # verbose 报告可能有许多 PIN 行。按场景逐网去重，同时核对尾部统计，避免截断误判。
        electrical = row["electrical"] = {}
        for sc in ("func_ss0p99v125c_cmax", "func_ff1p21vm40c_cmin"):
            electrical[sc] = {}
            for kind in ("max_capacitance", "max_transition", "min_capacitance"):
                label = f"{prefix}report_constraint.{kind}.{sc}.rpt"
                text = read(label)
                nets = set(re.findall(r"^\s*Net:\s+(\S+)", text, re.M))
                total = re.findall(r"Total number of violation\(s\):\s*(\d+)", text)
                if (total != [str(len(nets))] or text.split()[-1:] != ["1"]
                        or re.findall(r"Scenario:\s*(\S+)", text) != [sc]
                        or f"-{kind}" not in text):
                    gaps.append(f"{label} 场景或统计不完整")
                    continue
                electrical[sc][kind] = len(nets)
                if nets:
                    violations.append(f"{sc} {kind}={len(nets)}")
        for name in ("ss.sdc", "ff.sdc"):
            if not (directory / name).is_file() or not (directory / name).stat().st_size:
                gaps.append(name)
        for ext in ("v.gz", "pg.v.gz", "def.gz", "lef", "tlef", "gds", "oasis"):
            path = root / "outputs" / f"{top}.{ext}"
            options = [path]
            if ext in ("gds", "oasis"):
                options.append(path.with_suffix(f".{ext}.gz"))
            if sum(f.is_file() and f.stat().st_size > 0 for f in options) != 1:
                gaps.append(f"缺少或重复的 {ext} 输出")
    return row


def display(rows):
    def timing(row, mode):
        data = row.get(mode)
        return "{wns:.9g}/{tns:.9g}/{nve}".format(**data) if data else "—"

    print("阶段  Setup WNS/TNS/NVE       Hold WNS/TNS/NVE        Area       QoR网  几何DRC  QoR来源")
    for row in rows:
        print(f"{row['stage']}    {timing(row,'Setup'):<23} {timing(row,'Hold'):<23} "
              f"{row.get('area','—')!s:<11} {row.get('qor_nets','—')!s:<5} "
              f"{row.get('geometry','—')!s:<6} {row['source'] or '—'}")
    for row in rows:
        for label, key in [("待核", "missing"), ("发现", "findings")]:
            if row[key]:
                print(row["stage"], label, "，".join(row[key]))
        if "ties" in row:
            print(row["stage"], "Tie", row["ties"], "负载", row["loads"], "DEL", row.get("delay_cells", "—"))
        if row.get("drc_types"):
            print(row["stage"], "几何分类", row["drc_types"])
    print("— 表示不适用或无数据。只核对已有报告和文件，不能证明数据库可读、同轮或签核通过。")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path.cwd(), help="02_pr 或隔离实验根目录")
    parser.add_argument("--experiment", action="store_true", help="使用实验布局 reports(06)、reports07、reports08")
    parser.add_argument("--stage", nargs="+", choices=[f"{i:02}" for i in range(1, 10)])
    parser.add_argument("--top", default="soc_pad_wrapper")
    parser.add_argument("--clocks", nargs="+", default=["ref_clk", "sys_clk", "cpu_clk"])
    parser.add_argument("--json", action="store_true", help="输出完整 JSON 到标准输出")
    parser.add_argument("--strict", action="store_true", help="所选阶段缺证据或有违规时返回 1")
    args = parser.parse_args()
    root = args.root.resolve()
    if not root.is_dir():
        parser.error("根目录不存在")
    if args.experiment and (not args.stage or min(args.stage) < "06" or "09" in args.stage):
        parser.error("实验布局请指定 --stage 06 或 --stage 07 08")
    stages = map(int, args.stage) if args.stage else range(1, 10)
    rows = [audit(root, i, args.top, args.experiment, args.clocks) for i in stages]
    if args.json:
        print(json.dumps(rows, ensure_ascii=False, indent=2))
    else:
        print("实验" if args.experiment else "标准", root, args.top)
        display(rows)
    return int(args.strict and any(r["missing"] or r["findings"] for r in rows))


if __name__ == "__main__":
    raise SystemExit(main())
