#!/usr/bin/env python3
"""Generate plain, project-relative DC file lists without reordering existing entries."""
import argparse
import difflib
import os
import sys
from collections import defaultdict
from fnmatch import fnmatchcase
from pathlib import Path

SOURCES = {".v": "rtl_verilog.list", ".sv": "rtl_sverilog.list"}
INCLUDES = "rtl_include.list"
SKIP = {"tb", "sim", "testbench", "simulation", "work", "outputs", "tmp"}


def is_testbench(path):
    name = path.stem.lower()
    return name == "tb" or name.startswith("tb_") or name.endswith(("_tb", "_testbench"))


def scan(root, excludes):
    lists = {key: set() for key in (*SOURCES.values(), INCLUDES)}
    headers = defaultdict(list)

    def raise_error(error):
        raise error

    for folder, dirs, files in os.walk(root / "rtl", onerror=raise_error):
        dirs[:] = [d for d in dirs if not d.startswith(".") and d.lower() not in SKIP]
        for filename in files:
            path = Path(folder, filename).relative_to(root)
            rel = path.as_posix()
            ext = path.suffix.lower()
            if any(fnmatchcase(rel, pattern) for pattern in excludes):
                continue
            if ext in SOURCES and not is_testbench(path):
                lists[SOURCES[ext]].add(rel)
            elif ext in {".h", ".vh", ".svh"}:
                lists[INCLUDES].add(path.parent.as_posix())
                headers[filename].append(rel)
            else:
                continue
            if any(c.isspace() for c in rel):
                raise ValueError(f"文件清单不支持含空白的路径: {rel}")
    if not any(lists[key] for key in SOURCES.values()):
        raise ValueError("rtl/ 下未找到源文件，拒绝生成空清单")
    for name, paths in sorted(headers.items()):
        if len(paths) > 1:
            print(f"警告: 同名头文件 {name}，请核对搜索顺序: {sorted(paths)}", file=sys.stderr)
    return lists


def plan(root, lists):
    changes = {}
    for name, found in lists.items():
        target = root / name
        if target.is_symlink():
            raise ValueError(f"拒绝写入符号链接: {target}")
        old = target.read_text(encoding="utf-8").splitlines() if target.exists() else []
        ordered = []
        seen = set()
        for line in old:
            entry = line.strip()
            if not entry:
                continue
            if (entry.startswith(("#", "//", "+", "-", "$", "/"))
                    or any(c.isspace() for c in entry) or ".." in Path(entry).parts):
                raise ValueError(f"{name} 仅支持相对路径，保留原文件: {line}")
            entry = Path(entry).as_posix()
            if entry in seen:
                print(f"重复条目: {name}: {entry}", file=sys.stderr)
            elif entry in found:
                ordered.append(entry)
            seen.add(entry)
        ordered.extend(sorted(found - seen))
        print(f"{name}: {len(ordered)}")
        if old != ordered or not target.exists():
            changes[target] = "".join(item + "\n" for item in ordered)
            print("\n".join(difflib.unified_diff(old, ordered, name, name, lineterm="")))
    return changes


def main():
    parser = argparse.ArgumentParser(description="扫描工程 rtl/，默认预览差异，不写文件")
    parser.add_argument("--root", type=Path, default=Path.cwd(), help="包含 rtl/ 的工程根目录")
    parser.add_argument("--exclude", action="append", default=[], help="排除相对路径 glob，可重复")
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument("--dry-run", action="store_true", help="仅预览（默认）")
    modes.add_argument("--check", action="store_true", help="存在清单差异时返回 1")
    modes.add_argument("--write", action="store_true", help="更新有差异的清单，包括移除未扫描到的旧条目")
    args = parser.parse_args()
    root = args.root.resolve()
    try:
        changes = plan(root, scan(root, args.exclude))
        if args.write:
            for target, content in changes.items():
                target.write_bytes(content.encode("utf-8"))
                print(f"已更新 {target}")
        return int(args.check and bool(changes))
    except (OSError, ValueError) as error:
        parser.error(str(error))


if __name__ == "__main__":
    sys.exit(main())
