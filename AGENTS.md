# AGENTS.md

## What this repo is

Tcl/Shell-driven digital IC physical-design (digital backend) reference flow for Synopsys DC, Formality, ICC2, PrimeTime, StarRC, Siemens Calibre, and Ansys RedHawk. It is **not a software package**: no root build, lint, CI, or test commands exist. Validate changes by running the smallest affected stage/corner and checking real tool logs, reports, and artifacts.

The checked-in stage directories do **not** form one runnable design. Project configurations are mixed (`00_dc`/`01_fm_post_dc` = `CNN`, `02_pr` = `soc_pad_wrapper`, `03_fm_post_pr` = `conv`, `eco`/`04_pt`/`05_pv`/`06_power` = `image_icb`). Before crossing a stage boundary, reconcile top module, netlist/SDC/SVF/DEF/GDS/SPEF names, libraries, corners, and output consumers. Treat all absolute paths and project names as config, never defaults.

Detailed Chinese workflow guidance: [README.md](README.md). Read it before touching flow scripts.

## Environment constraints

- Linux/Unix EDA environment only; scripts require a licensed toolchain. Bash/C-shell wrappers and `tee` do not run under Windows PowerShell.
- Most scripts use relative paths — run them **from their own stage directory**.
- Repository Tcl is Synopsys EDA Tcl (`synopsys-eda-tcl` dialect per `.vscode/settings.json`), not generic Tcl.

## Key commands

```bash
cd 00_dc && ./run_dc.sh            # DC synthesis; adapt rtlDir/TOP_MODULE/switches first
python scripts/find_rtl.py         # from RTL source root: writes rtl_verilog.list + rtl_sverilog.list next to itself
cd 01_fm_post_dc && ./run_fm.sh    # verify Formality's final verify result, not shell exit code
cd 02_pr && icc2_shell -f scripts/01_import_netlist.tcl
cd 04_pt/starrc && ./run_starrc.sh # launches corners in background WITHOUT wait
cd 04_pt/sta/<corner> && pt_shell -f run_pt.tcl
cd 06_power/apldi/hvt && sh apldi.cmd
cd 06_power/ele_static_power && redhawk -f run_static_power.tcl
```

## Stage gotchas

- **ICC2 (`02_pr`)**: numbered scripts `01_import_netlist.tcl`…`09_chipfinish.tcl` are dependency order, not a batch to run blindly. `00_common_design_settings.tcl` is shared source, not an entry. Iterate on `02_floorplan.tcl`/`03_power_routing.tcl`; later stages require the prior NDM database. Several stages force-delete their target NDM/report dirs; `09_chipfinish.tcl` rebuilds `02_pr/outputs/` — verify actual LEF artifacts, `outputs/` may not match declared paths. `scripts/teacher/` is reference material, not mixable with main numbered stages.
- **StarRC/PT**: `run_starrc.sh` returns before corners finish — wait for all background jobs and check logs, parasitic files, short/open results. `run_pt.sh` runs corners sequentially with no fail-fast; single-corner runs are the norm. Current extraction/STA consume `image_icb` ECO NDM, not `02_pr` output.
- **03_fm_post_pr** is knowingly blocked: fix `conv` vs `soc_pad_wrapper`, `post_pr_Dir`, `.v.gz` compressed netlist reading, and `TOPDIR`/`topDir` Tcl mismatch together, not piecemeal.
- **PV (`05_pv`)**: ICW merge (`run_icw.csh`, no shebang), Calibre merge, DRC, LVS, and Dummy paths do not auto-connect; multiple scripts delete/recreate local dirs, contain machine paths and stale refs. `merge_dummy.tcl` only merges an externally produced `Dummy.gds`.
- **ECO (`eco/`)**: `fix_drc.tcl`/`fix_hold.tcl`/`fix_stup.tcl` **overwrite** `eco/scripts/fix_ecotiming.tcl` — do not treat it as a stable fixed input. `09_chipfinish.tcl` mutates design state and rebuilds outputs/reports. After ECO, re-run affected PT/PV/Power checks.
- **APL-DI/RedHawk**: outputs only cover configured FF/SS corners; regenerate on library/VT/corner changes. GSR files keep stale `03_pt` parasitic paths and tolerant options — do not let them mask LEF/DEF/library mismatches.

## Editing boundaries

- Search all downstream Formality/ICC2/PT/PV/ECO/RedHawk consumers when renaming designs, corners, libs, or output filenames.
- `00_dc/clean.sh`, Formality wrappers, numbered ICC2/ECO stages, and PV merge scripts delete/recreate local dirs — preserve needed results before running.
- Never commit PDK files, `.db`, LEF/tech libs, NDM databases, GDS/OASIS, extraction DBs, or large generated netlists. Check `.gitignore` and `git status` first; `git status` noise (`doc/*.md`, etc.) is intentional.
- Shell completion of `tee`, a wrapper, or a created log alone proves nothing — inspect tool exit status, full logs, and expected artifacts.
