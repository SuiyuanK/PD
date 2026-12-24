#!/usr/bin/env python3
"""Summarize DC logs by diagnostic code, with original line numbers."""
import argparse
from collections import Counter
from pathlib import Path
import re
import sys

LEVELS = ("Fatal", "Error", "Warning")
START = re.compile(r"^\s*(Fatal(?: error)?|Error|Warning)\s*:\s*(.*)$", re.I)
CODE = re.compile(r"\(([A-Za-z][\w-]*-\d+)\)\s*$")


def messages(stream):
    pending = None
    for number, line in enumerate(stream, 1):
        match = START.match(line)
        if pending:
            first, level, message = pending
            # DC can put the diagnostic code on an indented continuation line.
            if not match and line[:1].isspace() and line.strip() and number <= first + 8:
                message += " " + line.strip()
                if not CODE.search(message):
                    pending = first, level, message
                    continue
                yield first, level, message
                pending = None
                continue
            yield pending
            pending = None
        if match:
            level = match[1].split()[0].capitalize()
            record = number, level, match[2].strip()
            if CODE.search(record[2]):
                yield record
            else:
                pending = record
    if pending:
        yield pending


def summarize(log):
    counts = Counter()
    samples = {}
    with log.open(encoding="utf-8", errors="replace") as stream:
        for line, level, message in messages(stream):
            code = CODE.search(message)
            key = (level, code[1] if code else message)
            counts[key] += 1
            samples.setdefault(key, (line, message))

    totals = {lvl: sum(n for (level, _), n in counts.items() if level == lvl)
              for lvl in LEVELS}
    summary = " | ".join(f"{lvl}: {totals[lvl]}" for lvl in LEVELS)
    lines = [f"Log: {log.name}", summary, "按编号汇总，行号指向原日志首例。"]
    for level in LEVELS:
        keys = [key for key in counts if key[0] == level]
        if keys:
            lines.extend(["", f"[{level}] {totals[level]} 条，{len(keys)} 组"])
        for key in sorted(keys, key=lambda k: (-counts[k], samples[k][0])):
            line, message = samples[key]
            label = key[1] if CODE.search(message) else "无编号"
            lines.append(f"{label:<14} {counts[key]:>6} 次  L{line}  {message}")

    out = log.with_name(log.stem + "_err_war.log")
    out.write_bytes(("\n".join(lines) + "\n").encode("utf-8"))
    print(f"{summary} -> {out}")
    return bool(totals["Fatal"] or totals["Error"])


def main():
    parser = argparse.ArgumentParser(description="汇总单个 DC 日志或目录中的日志")
    parser.add_argument("target", nargs="?", type=Path, default=Path(__file__).resolve().parent)
    parser.add_argument("--fail-on-error", action="store_true", help="发现 Error 或 Fatal 时返回 1")
    args = parser.parse_args()
    target = args.target
    candidates = target.rglob("*.log") if target.is_dir() else [target]
    logs = sorted(p for p in candidates if p.is_file() and not p.name.endswith("_err_war.log"))
    if not logs:
        parser.error(f"没有找到原始日志: {target}")
    failed = False
    for log in logs:
        try:
            failed |= summarize(log)
        except OSError as exc:
            parser.error(str(exc))
    return int(args.fail_on_error and failed)


if __name__ == "__main__":
    sys.exit(main())
