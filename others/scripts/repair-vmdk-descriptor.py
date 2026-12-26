#!/usr/bin/env python3
"""修复 VMware 快照差量 VMDK 描述符损坏（twoGbMaxExtentSparse）。

典型现象：快照差量描述符（如 user-000002.vmdk）尾部被 NUL 覆盖或缺少末尾
extent 行，vmware-vdiskmanager 报 The specified file is not a virtual disk，
VMware 开机或回退快照时报错。脚本只重建损坏的文本描述符，不改动任何
extent 数据或基础盘。

默认只预演，加 --apply 才备份并写入；修复后会用 vmware-vdiskmanager -e
校验盘链。仅支持 twoGbMaxExtentSparse 描述符。

用法：
    ./repair-vmdk-descriptor.py "/path/to/VM" --apply
    ./repair-vmdk-descriptor.py "/path/to/VM/CentOS7.9.vmx" --apply
    ./repair-vmdk-descriptor.py "/path/to/user-000002.vmdk" --apply
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import shutil
import stat
import subprocess
import sys
import time
from dataclasses import dataclass, field
from pathlib import Path

sys.dont_write_bytecode = True

EXTENT_LINE_RE = re.compile(r'^(RW|RDONLY|NOACCESS)[ \t]+([0-9]+)[ \t]+SPARSE[ \t]+"([^"]+)"[ \t]*$')
CID_RE = re.compile(r"^[0-9A-Fa-f]{8}$")
EXTENT_FILE_RE = re.compile(r"-s[0-9]{3}\.vmdk$", re.IGNORECASE)
MAX_DESCRIPTOR_SIZE = 2 * 1024 * 1024
DDB_TAIL = b"\n# The Disk Data Base \n#DDB\n\n"


class RepairError(RuntimeError):
    pass


@dataclass
class Analysis:
    path: Path
    status: str
    reasons: list[str] = field(default_factory=list)
    candidate: bytes | None = None
    missing_extents: list[str] = field(default_factory=list)


def unquote(value: str) -> str:
    value = value.strip()
    if len(value) >= 2 and value[0] == "\"" and value[-1] == "\"":
        return value[1:-1]
    return value


def is_extent_filename(name: str) -> bool:
    return EXTENT_FILE_RE.search(name) is not None


def looks_like_descriptor(path: Path) -> bool:
    try:
        if path.stat().st_size > MAX_DESCRIPTOR_SIZE:
            return False
        with path.open("rb") as fh:
            head = fh.read(4096)
    except OSError:
        return False
    if head.startswith(b"# Disk DescriptorFile"):
        return True
    return b"createType=" in head or b"\nCID=" in head


def discover_descriptors(vm_dir: Path) -> list[Path]:
    result = []
    for child in sorted(vm_dir.iterdir()):
        if not child.is_file():
            continue
        if not child.name.lower().endswith(".vmdk"):
            continue
        if is_extent_filename(child.name):
            continue
        if looks_like_descriptor(child):
            result.append(child)
    return result


def resolve_targets(raw_path: str) -> tuple[Path, Path | None, list[Path]]:
    path = Path(raw_path).expanduser().resolve()
    if not path.exists():
        raise RepairError(f"路径不存在：{path}")
    if path.is_file():
        if path.name.lower().endswith(".vmx"):
            vm_dir = path.parent
            descriptors = discover_descriptors(vm_dir)
            if not descriptors:
                raise RepairError(f"未在 {vm_dir} 找到可识别的 VMDK 文本描述符")
            return vm_dir, path, descriptors
        if path.name.lower().endswith(".vmdk"):
            if is_extent_filename(path.name) or not looks_like_descriptor(path):
                raise RepairError(f"不是可识别的描述符文件：{path}")
            return path.parent, None, [path]
        raise RepairError("请输入虚拟机目录、.vmx 或描述符 .vmdk 路径")
    if path.is_dir():
        vmx_files = sorted(path.glob("*.vmx"))
        if len(vmx_files) > 1:
            raise RepairError(f"{path} 中有多个 .vmx，请指定具体 .vmx 文件")
        vmx = vmx_files[0] if vmx_files else None
        descriptors = discover_descriptors(path)
        if not descriptors:
            raise RepairError(f"未在 {path} 找到可识别的 VMDK 文本描述符")
        return path, vmx, descriptors
    raise RepairError(f"不支持的路径类型：{path}")


def parse_header_fields(lines: list[str]) -> dict[str, str]:
    fields: dict[str, str] = {}
    for line in lines:
        text = line.strip()
        if not text or text.startswith("#"):
            continue
        match = re.match(r"^([A-Za-z][A-Za-z0-9_.]*)=(.*)$", text)
        if match:
            fields[match.group(1)] = match.group(2).strip()
    return fields


def analyze_descriptor(path: Path) -> Analysis:
    try:
        raw = path.read_bytes()
    except OSError as exc:
        return Analysis(path, "error", [f"无法读取文件：{exc}"])

    nul_count = raw.count(b"\x00")
    raw_lines = raw.split(b"\n")
    lines = [line[:-1] if line.endswith(b"\r") else line for line in raw_lines]

    if not lines or lines[0].strip() != b"# Disk DescriptorFile":
        return Analysis(path, "error", ["文件头不是 # Disk DescriptorFile，缺少 CID 等元数据，无法自动重建"])

    marker_idx = None
    for idx, line in enumerate(lines):
        if line.strip() == b"# Extent description":
            marker_idx = idx
            break
    if marker_idx is None:
        return Analysis(path, "error", ["找不到 # Extent description，文件头可能已损坏"])

    header_raw = lines[:marker_idx]
    if any(b"\x00" in line for line in header_raw):
        return Analysis(path, "error", ["文件头含 NUL 字节，无法自动重建"])

    header_texts = [line.decode("utf-8", "replace") for line in header_raw]
    fields = parse_header_fields(header_texts)
    create_type = unquote(fields.get("createType", ""))
    if create_type != "twoGbMaxExtentSparse":
        return Analysis(path, "error", [f"不支持的 createType：{create_type!r}（仅支持 twoGbMaxExtentSparse）"])
    for key in ("CID", "parentCID"):
        if not CID_RE.match(unquote(fields.get(key, ""))):
            return Analysis(path, "error", [f"缺少或无法解析 {key}，无法自动重建"])

    parent_hint = unquote(fields.get("parentFileNameHint", ""))
    if parent_hint and not (path.parent / parent_hint).exists():
        return Analysis(path, "error", [f"父盘不存在：{parent_hint}"])

    parsed: list[tuple[str, str, int]] = []
    seen: set[str] = set()
    in_ddb = False
    for line_b in lines[marker_idx + 1:]:
        if b"\x00" in line_b:
            continue
        text = line_b.decode("utf-8", "replace").strip()
        if not text:
            continue
        if text.startswith("# The Disk Data Base") or text.startswith("#DDB"):
            in_ddb = True
            continue
        if in_ddb or text.startswith("#"):
            continue
        match = EXTENT_LINE_RE.match(text)
        if not match:
            return Analysis(path, "error", [f"extent 区域存在无法解析的行：{text[:80]!r}"])
        access, capacity_text, name = match.groups()
        base = Path(name).name
        if base in seen:
            return Analysis(path, "error", [f"extent 行重复：{base}"])
        seen.add(base)
        parsed.append((name, access, int(capacity_text)))

    stem = path.stem
    pattern = re.compile(r"^" + re.escape(stem) + r"-s([0-9]{3})\.vmdk$", re.IGNORECASE)
    actual: dict[int, str] = {}
    try:
        entries = list(path.parent.iterdir())
    except OSError as exc:
        return Analysis(path, "error", [f"无法读取目录：{exc}"])
    for child in entries:
        match = pattern.match(child.name)
        if match and child.is_file():
            actual[int(match.group(1))] = child.name
    if not actual:
        return Analysis(path, "error", [f"未找到 {stem}-sNNN.vmdk 形式的 extent 文件"])
    nums = sorted(actual)
    if nums != list(range(1, len(nums) + 1)):
        return Analysis(path, "error", [f"extent 文件编号不连续：{nums}"])
    actual_names = [actual[i] for i in nums]
    actual_set = set(actual_names)
    for name, _access, _capacity in parsed:
        if Path(name).name not in actual_set or not (path.parent / name).is_file():
            return Analysis(path, "error", [f"描述符引用了不存在的 extent 文件：{name}"])

    caps = sorted({capacity for _name, _access, capacity in parsed})
    if len(caps) > 1:
        return Analysis(path, "error", [f"现有 extent 行容量不一致：{caps}"])
    capacity = caps[0] if caps else None

    parsed_by_base = {Path(name).name: (access, cap) for name, access, cap in parsed}
    missing = [name for name in actual_names if name not in parsed_by_base]
    reasons = []
    if nul_count:
        reasons.append(f"文件含 {nul_count} 个 NUL 字节")
    if missing:
        shown = ", ".join(missing[:3]) + (" ..." if len(missing) > 3 else "")
        reasons.append(f"缺少 extent 行：{shown}")
    if len(parsed) != len(actual_names):
        reasons.append(f"extent 行数 {len(parsed)}，实际 extent 文件 {len(actual_names)}")
    if not reasons:
        return Analysis(path, "ok")
    if missing and capacity is None:
        return Analysis(path, "error", ["缺少 extent 行且没有可用的容量信息，无法自动重建"])

    extent_lines = []
    for name in actual_names:
        if name in parsed_by_base:
            access, cap = parsed_by_base[name]
        else:
            access, cap = "RW", capacity
        extent_lines.append(f'{access} {cap} SPARSE "{name}"')
    header_bytes = b"\n".join(header_raw)
    candidate = (
        header_bytes
        + b"\n# Extent description\n"
        + ("\n".join(extent_lines)).encode("utf-8")
        + b"\n"
        + DDB_TAIL
    )
    if b"\x00" in candidate:
        return Analysis(path, "error", ["生成的候选描述符仍含 NUL，已中止"])
    return Analysis(path, "repair", reasons, candidate, missing)


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def default_tmp_root() -> Path:
    script_dir = Path(__file__).resolve().parent
    if script_dir.parts[-2:] == ("others", "scripts"):
        return script_dir.parent.parent / "tmp"
    return Path.cwd() / "tmp"


def choose_backup_dir(raw: str | None) -> Path:
    if raw:
        path = Path(raw).expanduser().resolve()
        if path.exists():
            if not path.is_dir():
                raise RepairError(f"备份路径不是目录：{path}")
            if any(path.iterdir()):
                raise RepairError(f"备份目录非空，请指定新的目录：{path}")
        return path
    stamp = time.strftime("%Y%m%d-%H%M%S")
    base = default_tmp_root()
    candidate = base / f"vmdk-repair-{stamp}"
    suffix = 2
    while candidate.exists():
        candidate = base / f"vmdk-repair-{stamp}-{suffix}"
        suffix += 1
    return candidate


def ensure_backup_dir(path: Path) -> None:
    if path.exists():
        if not path.is_dir():
            raise RepairError(f"备份路径不是目录：{path}")
        if any(path.iterdir()):
            raise RepairError(f"备份目录非空，请指定新的目录：{path}")
    else:
        path.mkdir(parents=True, exist_ok=False)


def backup_state(vm_dir: Path, vmx: Path | None, analyses: list[Analysis], backup_dir: Path) -> dict:
    files_dir = backup_dir / "files"
    files_dir.mkdir(parents=True, exist_ok=False)
    candidates: list[Path] = []
    if vmx is not None:
        candidates.append(vmx)
    for suffix in (".vmsd", ".vmxf", ".vmsn"):
        candidates.extend(sorted(vm_dir.glob("*" + suffix)))
    candidates.extend(item.path for item in analyses)
    entries = []
    seen: set[Path] = set()
    for item in candidates:
        if not item.is_file() or item.is_symlink():
            continue
        resolved = item.resolve()
        if resolved in seen:
            continue
        seen.add(resolved)
        try:
            relative = item.relative_to(vm_dir)
        except ValueError:
            relative = Path(item.name)
        if relative.is_absolute() or ".." in relative.parts:
            relative = Path(item.name)
        dest = files_dir / relative
        dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(item, dest)
        entries.append({
            "path": str(item),
            "relative": str(relative),
            "size": item.stat().st_size,
            "sha256": sha256_file(item),
        })
    manifest = {
        "created": time.strftime("%Y-%m-%d %H:%M:%S %z"),
        "vm_dir": str(vm_dir),
        "vmx": str(vmx) if vmx else None,
        "repaired": [str(item.path) for item in analyses if item.status == "repair"],
        "files": entries,
    }
    (backup_dir / "manifest.json").write_text(
        json.dumps(manifest, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )
    return manifest


def write_atomic(path: Path, data: bytes, mode: int) -> None:
    tmp = None
    for index in range(100):
        candidate = path.with_name(f".{path.name}.repair-{os.getpid()}-{index}.tmp")
        try:
            fd = os.open(candidate, os.O_WRONLY | os.O_CREAT | os.O_EXCL, mode)
            tmp = candidate
            break
        except FileExistsError:
            continue
    if tmp is None:
        raise RepairError(f"无法创建临时文件：{path}")
    try:
        with os.fdopen(fd, "wb") as fh:
            fh.write(data)
            fh.flush()
            os.fsync(fh.fileno())
        os.chmod(tmp, mode)
        os.replace(tmp, path)
    finally:
        if tmp.exists():
            try:
                tmp.unlink()
            except OSError:
                pass


def check_chain(tool: str, target: Path) -> tuple[bool, str]:
    try:
        result = subprocess.run(
            [tool, "-e", str(target)],
            capture_output=True,
            text=True,
            timeout=60,
        )
    except subprocess.TimeoutExpired:
        return False, "vmware-vdiskmanager -e 超时"
    except OSError as exc:
        return False, f"无法运行 vmware-vdiskmanager：{exc}"
    output = ((result.stdout or "") + "\n" + (result.stderr or "")).strip()
    ok = result.returncode == 0 and "disk chain is consistent" in output.lower()
    return ok, output


def verify_probe(path: Path, candidate: bytes, vdisk_tool: str | None) -> tuple[bool, str]:
    if not vdisk_tool:
        return True, ""
    probe = path.with_name(f".{path.name}.repair-probe-{os.getpid()}-{time.time_ns()}.vmdk")
    fd = os.open(probe, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    try:
        with os.fdopen(fd, "wb") as fh:
            fh.write(candidate)
            fh.flush()
            os.fsync(fh.fileno())
        return check_chain(vdisk_tool, probe)
    finally:
        try:
            probe.unlink()
        except OSError:
            pass


def scan_processes() -> list[tuple[int, str, list[bytes]]]:
    result = []
    proc = Path("/proc")
    if not proc.is_dir():
        return result
    for entry in proc.iterdir():
        if not entry.name.isdigit():
            continue
        try:
            raw = (entry / "cmdline").read_bytes()
        except OSError:
            continue
        parts = [part for part in raw.split(b"\x00") if part]
        if not parts:
            continue
        try:
            name = Path(parts[0].decode("utf-8", "replace")).name
        except Exception:
            name = ""
        if name in ("vmware", "vmware-vmx"):
            result.append((int(entry.name), name, parts))
    return result


def detect_gui() -> list[int]:
    return [pid for pid, name, _parts in scan_processes() if name == "vmware"]


def find_running(vm_dir: Path, vmrun_tool: str | None) -> list[str]:
    vm_dir_res = vm_dir.resolve()
    found = []
    for pid, name, parts in scan_processes():
        if name != "vmware-vmx":
            continue
        if any(str(vm_dir_res).encode() in part for part in parts):
            found.append(f"PID {pid} (vmware-vmx)")
    if vmrun_tool:
        try:
            result = subprocess.run(
                [vmrun_tool, "-T", "ws", "list"],
                capture_output=True,
                text=True,
                timeout=15,
            )
            if result.returncode == 0:
                for line in result.stdout.splitlines()[1:]:
                    text = line.strip()
                    if not text:
                        continue
                    try:
                        if Path(text).resolve().parent == vm_dir_res:
                            found.append(f"vmrun: {text}")
                    except OSError:
                        pass
        except Exception:
            pass
    return sorted(set(found))


def find_tool(explicit: str | None, name: str) -> str | None:
    if explicit:
        path = Path(explicit).expanduser()
        if not path.exists():
            raise RepairError(f"找不到工具：{path}")
        return str(path)
    return shutil.which(name)


def print_analysis(analyses: list[Analysis]) -> None:
    for item in analyses:
        if item.status == "ok":
            print(f"[正常] {item.path}")
        elif item.status == "repair":
            print(f"[需修复] {item.path}: " + "; ".join(item.reasons))
        else:
            print(f"[错误] {item.path}: " + "; ".join(item.reasons))


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="修复 VMware 快照差量 VMDK 描述符损坏（默认只预演）",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog=(
            "示例：\n"
            "  repair-vmdk-descriptor.py \"/path/to/VM\" --apply\n"
            "  repair-vmdk-descriptor.py \"/path/to/VM/CentOS7.9.vmx\" --apply\n"
        ),
    )
    parser.add_argument("path", help="虚拟机目录、.vmx 或描述符 .vmdk 路径")
    parser.add_argument("--apply", action="store_true", help="备份后真正修复（默认只做 dry run）")
    parser.add_argument("--backup-dir", help="备份目录（默认在仓库 tmp/ 下新建时间戳目录）")
    parser.add_argument("--vmrun", help="vmrun 路径（默认从 PATH 查找）")
    parser.add_argument("--vdiskmanager", help="vmware-vdiskmanager 路径（默认从 PATH 查找）")
    parser.add_argument("--force", action="store_true", help="检测到 VMware GUI 时仍继续（不会跳过运行中虚拟机检查）")
    args = parser.parse_args(argv)

    try:
        vm_dir, vmx, descriptors = resolve_targets(args.path)
        analyses = [analyze_descriptor(path) for path in descriptors]
        print(f"虚拟机目录：{vm_dir}")
        if vmx is not None:
            print(f"VMX：{vmx}")
        print_analysis(analyses)

        errors = [item for item in analyses if item.status == "error"]
        if errors:
            print("\n存在无法自动修复的描述符，未修改任何文件。", file=sys.stderr)
            return 1
        repairs = [item for item in analyses if item.status == "repair"]
        if not repairs:
            print("\n全部文本描述符正常，无需修复。")
            return 0

        vmrun_tool = find_tool(args.vmrun, "vmrun")
        vdisk_tool = find_tool(args.vdiskmanager, "vmware-vdiskmanager")
        running = find_running(vm_dir, vmrun_tool)
        if running:
            message = "目标虚拟机正在运行：" + ", ".join(running)
            if args.apply:
                print(f"\n错误：{message}；请先彻底关机后再运行。", file=sys.stderr)
                return 1
            print(f"\n警告：{message}；实际修复前需要先关机。")

        gui_pids = detect_gui()
        if gui_pids:
            gui_text = "检测到 VMware Workstation GUI 正在运行（PID " + ", ".join(str(pid) for pid in gui_pids) + "）"
            if args.apply and not args.force:
                print(
                    f"\n错误：{gui_text}。请先完全退出 VMware（确认虚拟机已关机），"
                    "再重新运行本脚本；如确认可以继续，可加 --force。",
                    file=sys.stderr,
                )
                return 1
            print(f"\n警告：{gui_text}；建议先完全退出 VMware。")

        backup_dir = choose_backup_dir(args.backup_dir)
        print("\n需要修复：")
        for item in repairs:
            print(f"  - {item.path}: " + "; ".join(item.reasons))
        print(f"\n原描述符将备份到：{backup_dir}")
        if not args.apply:
            print("\n(dry run) 未修改任何文件；确认后加 --apply 执行修复。")
            return 0

        ensure_backup_dir(backup_dir)
        backup_state(vm_dir, vmx, analyses, backup_dir)
        print(f"已备份原状态到：{backup_dir}")
        if not vdisk_tool:
            print("警告：找不到 vmware-vdiskmanager，跳过盘链校验；仅做描述符结构检查。")

        for item in repairs:
            ok, output = verify_probe(item.path, item.candidate, vdisk_tool)
            if not ok:
                print(f"错误：候选描述符校验失败：{item.path}\n{output}", file=sys.stderr)
                return 1

        originals: dict[Path, tuple[bytes, int]] = {}
        changed: list[Path] = []
        try:
            for item in repairs:
                mode = stat.S_IMODE(item.path.stat().st_mode)
                originals[item.path] = (item.path.read_bytes(), mode)
                write_atomic(item.path, item.candidate, mode)
                changed.append(item.path)
            for item in repairs:
                after = analyze_descriptor(item.path)
                if after.status != "ok":
                    raise RepairError(f"修复后结构检查失败：{item.path}: " + "; ".join(after.reasons))
                if vdisk_tool:
                    ok, output = check_chain(vdisk_tool, item.path)
                    if not ok:
                        raise RepairError(f"修复后盘链校验失败：{item.path}\n{output}")
            for item in repairs:
                print(f"已修复：{item.path}")
        except Exception as exc:
            rollback_failed = False
            for path in reversed(changed):
                data, mode = originals[path]
                try:
                    write_atomic(path, data, mode)
                except Exception as rollback_exc:
                    rollback_failed = True
                    print(f"回滚失败：{path}: {rollback_exc}", file=sys.stderr)
            suffix = "（回滚未完全成功，请用备份手工恢复）" if rollback_failed else "，已恢复原描述符"
            print(f"错误：{exc}；{suffix}", file=sys.stderr)
            print(f"备份位于：{backup_dir}", file=sys.stderr)
            return 1

        print("\n修复完成。请重新打开 VMware，启动虚拟机或重试原操作。")
        print(f"备份与 manifest.json 在：{backup_dir}")
        return 0
    except RepairError as exc:
        print(f"错误：{exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
