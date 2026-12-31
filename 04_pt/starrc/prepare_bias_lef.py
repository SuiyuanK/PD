#!/usr/bin/env python3
"""为 VHSC40 + ICC2 write_def 生成 StarRC 专用 LEF。默认仅检查，--out 指定新目录。"""
import argparse
import gzip
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
BIAS = {"VNW": ("VDD", "nwell", "POWER"), "VPW": ("VSS", "pwell", "GROUND")}


def used_cells(path):
    """仅支持本流程逐行实例声明、单电源域的显式井连接。"""
    cells, connections = {}, {pin: set() for pin in BIAS}
    section = rail = None
    opener = gzip.open if path.suffix == ".gz" else open
    with opener(path, "rt") as stream:
        for line in stream:
            if line.startswith("COMPONENTS "):
                section = "cells"
                count = int(line.split()[1])
            elif line.startswith("END COMPONENTS"):
                if len(cells) != count:
                    raise ValueError("COMPONENTS count mismatch")
                section = None
            elif line.startswith("SPECIALNETS "):
                section = "pg"
            elif line.startswith("END SPECIALNETS"):
                break
            elif section == "cells" and line.lstrip().startswith("- "):
                _, name, cell, *_ = line.split()
                cells[name] = cell
            elif section == "pg":
                if line.lstrip().startswith("- "):
                    rail = line.split()[1]
                for name, pin in re.findall(r"\(\s*(\S+)\s+(VNW|VPW)\s*\)", line):
                    if rail != BIAS[pin][0] or name not in cells or name in connections[pin]:
                        raise ValueError(f"Unexpected connection: {rail} {name} {pin}")
                    connections[pin].add(name)
        else:
            raise ValueError("Missing END SPECIALNETS")
    names = connections["VNW"]
    if not names or names != connections["VPW"]:
        raise ValueError("Missing or unmatched VNW/VPW connections")
    print(f"{len(names)} instance pairs")
    return {cells[name] for name in names}


def adapt(lef, lib, remaining):
    # 仅接受本库格式。必须逐 pin 确认 device_layer，不为器件层虚构 PORT/RECT。
    text = lib.read_text(encoding="latin1")
    models = dict(re.findall(r"^  cell\((\S+)\) \{(.*?)^  \}", text, re.M | re.S))
    raw = lef.read_bytes().decode("latin1")
    newline = "\r\n" if "\r\n" in raw else "\n"
    before = len(remaining)

    def patch(match):
        name, body = match[1], match[0]
        if name not in remaining:
            return body
        extra = []
        for pin, (_, kind, use) in BIAS.items():
            pg = re.search(r"pg_pin\(" + pin + r"\)\s*\{([^}]*)\}", models.get(name, ""))
            if (not pg or not re.search(r"pg_type\s*:\s*" + kind + r"\s*;", pg[1])
                    or not re.search(r"physical_connection\s*:\s*device_layer\s*;", pg[1])):
                raise ValueError(f"{lib}: check {name}/{pin}")
            if re.search(r"^\s*PIN\s+" + pin + r"\s", body, re.M):
                raise ValueError(f"{name}/{pin} already exists")
            extra.extend([f"  PIN {pin}", "    DIRECTION INOUT ;", f"    USE {use} ;", f"  END {pin}"])
        anchor = "  PIN VDD" + newline
        if body.count(anchor) != 1:
            raise ValueError(f"Missing unique VDD pin: {name}")
        remaining.remove(name)
        return body.replace(anchor, newline.join(extra) + newline + anchor)

    result = re.sub(r"^MACRO (\S+).*?^END \1[ \t]*\r?$", patch, raw, flags=re.M | re.S)
    print(f"{lef.name}: {before - len(remaining)} macros")
    return result.encode("latin1")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("design_def", type=Path)
    parser.add_argument("--lef-dir", type=Path, default=ROOT / "02_pr/data/lef")
    parser.add_argument("--smic", type=Path, default=ROOT / "40NM/S40/smic")
    parser.add_argument("--out", type=Path, help="新建目录，不覆盖现有目录")
    args = parser.parse_args()
    if args.out and args.out.exists():
        parser.error(f"Output already exists: {args.out}")
    remaining = used_cells(args.design_def)
    outputs = {}
    for vt in ("hvt", "rvt", "lvt"):
        name = f"scc40nll_vhsc40_{vt}"
        lef = args.lef_dir / (name + "_ant.lef")
        libs = list(args.smic.glob(f"SCC*/*/liberty/1.1v/{name}_ss_v0p99_125c_basic.lib"))
        if len(libs) != 1:
            raise ValueError(f"Expected one {name} Liberty, found {len(libs)}")
        outputs[lef.name] = adapt(lef, libs[0], remaining)
    if remaining:
        raise ValueError(f"Unmatched cells: {sorted(remaining)[:10]}")
    if args.out:
        args.out.mkdir()
        for name, data in outputs.items():
            with (args.out / name).open("xb") as stream:
                stream.write(data)


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError) as exc:
        raise SystemExit(str(exc)) from exc
