# AGENTS.md

## 这是什么仓库

Tcl/Shell 驱动的数字 IC 后端参考流程（DC / Formality / ICC2 / PrimeTime / StarRC / Calibre / RedHawk）。**不是软件工程**：根目录没有 build、lint、CI 或测试命令，验证方式是运行最小受影响阶段并检查工具日志与产物。

检出内容**不能端到端跑通**：这套流程最初用于同一个嵌赛项目，后来按其他设计的需求分阶段复用，目前各阶段的配置尚未统一（`00_dc` 至 `03_fm_post_pr` 默认 `soc_pad_wrapper`；`eco`、`04_pt`、`05_pv`、`06_power` = `image_icb`）。跨阶段前先统一顶层模块、网表/SDC/SVF/DEF/GDS/SPEF 文件名、库、角点和上下游路径。绝对路径和设计名都是配置，不是默认值。

流程细节以 [README.md](README.md) 为准。一般学习笔记与脚本冲突时以脚本为准。

涉及 ICC2 Floorplan、Macro 摆放或迁移旧布局时，先读 [宏单元摆放指南](doc/macro_placement.md)。按当前网表核对宏清单及遗留阻塞区，保留手工布局意图。实际项目验证出可复用经验或反例后，按文末模板持续完善指南。

规划 PAD Ring、估算或调整 Core / IO 电源 PAD 时，先读 [电源 PAD 数量估算及摆放](doc/power_pad_estimation.md)。区分课件算例与项目参数，分别记录供电和回流依据、各边数量及 APR 后验证结果，持续更新指南。

## 环境约束

- 仅限带许可证的 Linux/Unix EDA 环境；Bash/C shell 包装器、`tee`、商业 EDA 二进制不能在 Windows PowerShell 下运行。
- 绝大多数脚本用相对路径，**必须在所属阶段目录内执行**（`02_pr` 的 Tcl 直接 `source scripts/...`，换目录即失败）。
- Tcl 是 Synopsys EDA Tcl（`.vscode/settings.json` 里 `synopsys-eda-tcl` 方言），不是通用 Tcl。
- 本地输入与检查点需按阶段实查，包括相邻 RTL 目录、`00_dc/outputs/` 的网表、PR 约束副本、`02_pr/nlib/` 和 `/mnt/hgfs/Em/40NM`（PT 库、StarRC `.smc`、RedHawk `.gsr` 大量引用，本机不存在）。这些不是 bug，不要"顺手修成"相对路径。

## EDA 虚拟机运行规则

以下规则仅适用于仓库作者自行配置的 `EDA_CentOS7.9` 虚拟机，仅在本机缺少所需 EDA 工具时使用。其他用户请自行配置环境。完整规则见 [EDA 虚拟机运行规则](doc/EDA虚拟机运行规则.md)。

- **按需启动**：只有需要本机未安装的 EDA 软件（例如 FM、ICC2）时才启动虚拟机；本机已有工具优先在本机运行，不要常开虚拟机待命。
- **无 GUI 启动**：先用 `vmrun -T ws list` 确认状态。关机时 Codex 优先用 `systemctl --user start eda-centos79.service`，等待 SSH 和 Linux_D 共享目录就绪。可随时打开 VMware 查看桌面。使用 `vmrun -T ws stop ... soft` 正常关机，不用 systemctl stop。如用户手动回退遇到文件占用，见 [EDA 虚拟机运行规则](doc/EDA虚拟机运行规则.md)。
- **宿主机音频避让**。用上述用户服务冷启动，直接通过 GUI 或 `vmrun` 冷启动会绕过音频钩子。启动后核对本次 `EDA audio:` 日志和 `EffectiveCPUs`。服务退出并确认恢复前，清理 `tmp/` 时必须保留 `tmp/eda-centos79.service-*.json`，否则无法自动恢复线程亲和性。详见[音频避让与恢复](doc/EDA虚拟机运行规则.md#宿主机音频避让与恢复)。
- **SSH 与共享文件夹**：`ssh eda_centos79` 连接到 `master@192.168.57.10`（主机名 `icpc`）；共享文件夹 `Linux_D` 对应宿主机 Data 盘 `/run/media/vv/Data`，客户机内通常为 `/mnt/hgfs/Linux_D`。需要保留的工程、结果、日志必须先放入 `Linux_D` 或通过 SSH 传回宿主机；回退快照会丢弃虚拟机内部磁盘上的改动。
- **阶段验收**：每阶段结束，在虚拟机 `master` 的 `$(xdg-user-dir DESKTOP)/验收.txt` 更新该阶段的验收命令。每次新增或更新记录时，将最新记录放在文件标题下方第一条，其余记录按更新时间从新到旧排列。按阶段分段保留历史和用户笔记，区分终端与工具命令，列出结果路径、检查重点和未解决项。只读查看，避免重跑或覆盖结果。关机前核对文本。
- **任务结束**：只正常关机，确认 `vmrun -T ws list` 不再显示本机。快照由用户自行回退，Agent 不执行回退（含故障修复后）。退出 VMware 主窗口、托盘和 `vmware-vmx`；如需彻底关闭 VMware 后台服务，再执行 `sudo systemctl stop vmware-networks vmware-usbarbitrator`（下次使用前用 `systemctl start` 恢复，不要 `disable`）；`vmware-networks`、`vmware-usbarbitrator` 未停止也没关系，虚拟机关机且 `vmware`/`vmware-tray`/`vmware-vmx` 已退出时它们不会读写虚拟机文件。不要删除快照 `0` 或基础虚拟盘，也不要长期保留其他快照。
- **故障处理（已确认的 NTFS3/VMDK 描述符损坏）**：开机或回退报 `The file specified is not a virtual disk` 时，**直接按下面步骤调用修复脚本，不要删除快照或磁盘，也无需先询问**：先退出 VMware 并确认虚拟机已关机，在 PD 仓库根目录 `/run/media/vv/Data/Projects/PD` 运行 `./others/scripts/repair-eda-centos79-vmdk.sh`（默认自动备份并修复，只想检查可加 `--dry-run`；脚本检测到 VM 或 GUI 运行时会拒绝执行）修复描述符，复核盘链，快照操作留给用户。已确认的直接机制是 NTFS3 的 MFT 初始化数据长度未持久化，具体内核代码缺陷与触发条件待定位，详见 TMP 仓库 `VMware维护/VMDK描述符损坏问题交接.md`。不要移除 `~/.vmware/config` 中的 `diskLib.sparseMaxFileSizeCheck = "FALSE"`。

## 命令

DC 统一使用 SS 标准单元库做逻辑映射，SRAM 和 IO 使用 SS 链接视图。FF 只通过 `set_min_library` 配对用于最小延迟分析，不列入映射候选。所有手工选单元和替换操作都必须限定到 SS 库并验证唯一匹配，禁止用跨角通配符选取替换目标。

在 PD 项目跑 DC 时，直接在 `00_dc/` 执行 `./run_dc.sh`，新结果留在原目录。每次启动新一轮前先确认没有在跑的 DC，将旧网表、报告、生成日志和其他上轮产物移到项目根目录 `tmp/` 下新建的唯一子目录。保留脚本、RTL、库、约束及 `logs/extract_error_warning.py`。使用 `compile` 或 `auto` 时，保留本轮要复用的未映射 DDC、原始 SVF、`WORK/.rtl_ready` 和 `WORK/.cache/read.start`。不要用 `clean.sh` 代替迁移。

```bash
cd 00_dc && ./run_dc.sh                       # dc_shell-xg-t；开关在 run_dc.sh 的 export 里，Tcl 用 getenv 读取
python3 00_dc/scripts/rtl_filelist.py --root ../LZR_ASIC --check  # 从 PD 根目录检查三份清单，默认预览，确认后用 --write
cd 01_fm_post_dc && ./run_fm.sh               # fm_shell -64bit；看 verify 结论，不看 shell 退出码
cd 02_pr && icc2_shell -f scripts/01_import_netlist.tcl
cd 04_pt/starrc && ./run_starrc.sh            # 11 个角点全部 `&` 后台启动，无 wait
cd 04_pt/sta/<corner> && pt_shell -f run_pt.tcl
cd 05_pv/drc && ./run_drc.sh                  # Calibre DRC + Antenna
cd 06_power/apldi/hvt && sh apldi.cmd         # apldi / aplmerge，产物在 06_power/apldi/outputs/
cd 06_power/ele_static_power && redhawk -f run_static_power.tcl
```

日志排错：DC 的 read、compile 不论成功或失败，都应使用 `00_dc/logs/extract_error_warning.py` 提取诊断。入口会自动调用，运行后核对本轮 `*_err_war.log` 和原日志，向用户提供摘要路径与重点警告。若中断未生成，手动传入本轮日志补提取。两个 FM 入口共用 DC 的提取脚本，摘要写入各阶段的 `log/`。

## 阶段陷阱

- **ICC2（`02_pr`）**：`01`…`09` 是依赖顺序，不是批处理。每步 `copy_lib` 上一阶段 `nlib/${design}_NN_*.nlib` 后再改，不能跳步或空会话直跑。`00_common_design_settings.tcl` 是共享 source，不是入口。`02_floorplan`/`03_power_routing` 需要反复迭代。01 至 04 检测到已有目标库会停止，03 和 04 还会分别保护已有的 rpts/power_routing 和 rpts/place_opt。05 起仍有 `file delete -force` 删除同名 NDM/报告目录的操作；`09_chipfinish.tcl` 删除并重建 `outputs/`。`scripts/teacher/` 是参考材料，不要与主流程混用。用 `02_pr/scripts/prepare_sdc.py` 预览 DC 约束适配，`--write` 写出独立 PR 副本。默认注释 `set_max_area`、`set_max_fanout`、`set_case_analysis` 和 `set_ideal_network`。需保留理想网络时用 `--keep-ideal-network`。有 DFT 或其他模式选择时用 `--keep-case-analysis` 保留并逐项核对。默认读取 `02_pr/data/<设计名>.pr.sdc`，可通过 `PR_SDC` 指定。更新 DC 后重新生成并核对日志实际加载路径。06 至 08 在 SS Setup 基础上加载 FF Hold，两个角共用 func 模式，避免重复定义时钟。
- **PR 后 FM** 在 `03_fm_post_pr/` 先执行 `./run_fm.sh --check`，核对 DC 网表与 PR 导入版本一致后执行 `./run_fm.sh`。实现侧使用 Chip Finish 的 `outputs/<顶层>.v.gz`。检查本轮日志、黑盒、匹配统计和 verify 结论。
- **StarRC/PT**：`run_starrc.sh` 返回 ≠ 提取完成，等全部后台任务并检查 `*_err_war`/`short.sum`/`open.sum`/`mf_sta*.sum` 与 11 份 SPEF。`run_pt.sh` 顺序跑 20 个角点，无 fail-fast、无汇总，单角点重跑才是常规做法。`04_pt/sta/clear.sh` 会删除每个角点目录里除 `run_pt.tcl` 外的所有文件。
- **当前 PT/StarRC 消费的是 `eco/` 的 `image_icb` 输出**（`eco/outputs/*.v.gz`、`eco/nlib/*.nlib`、`04_pt/starrc/*/*.cmd`），不是 `02_pr` 的 `soc_pad_wrapper`。
- **PV（`05_pv`）**：ICW 合并、Calibre 合并、DRC、LVS、Dummy 各自独立，不自动串联。`run_icw.csh` 无 shebang，且先删 `../data/pr_outputs` 再复制 `02_pr/outputs`；`merge.tcl`、`drc.cmd`/`ant.cmd` 内有 `/mnt/hgfs/...`、`/home/master/Desktop/04_pv/...` 等机器路径和旧 `04_pv` 目录名；`merge_dummy.tcl` 只合并外部生成的 `Dummy.gds`。
- **ECO（`eco/`）**：`fix_drc.tcl`/`fix_hold.tcl`/`fix_stup.tcl` 会用 `write_changes` **覆盖** `eco/scripts/fix_ecotiming.tcl`，它不是稳定输入。`eco/scripts/09_chipfinish.tcl` 直接 `open_lib nlib/${design}_09_chipfinish.nlib`（不是 copy），并删重建 `outputs/`、`rpts/`。ECO 改了网表/布局后必须重跑 StarRC → PT → 受影响的 PV/Power，不能只重跑 PT。
- **APL-DI/RedHawk**：`apldi.cmd` 一次生成 `.cdev`/`.pwcdev`/`.spiprof`，只覆盖其配置的 FF/SS 角点；换库、VT 或角点要重新生成。`*.gsr` 里 SPEF 仍写 `../../03_pt/starrc/...`（实际目录是 `04_pt`），DEF 取 `eco/outputs`，并带容错选项——不要让它们掩盖 LEF/DEF/库不一致。
- **`07_signoff_check/`** 是已加载设计的交互会话片段，不是独立脚本：`01_check_net_length.tcl` 会插入 buffer 改设计；`check_dcap_ecocap.tcl` 的选择是覆盖而非累加。

## 修改与提交

- **保留原作者注释**。修改、重构或拆分脚本时，只要原注释没有错误，就保留原文，包括设计依据、参数解释、排错经验和已注释的备选命令，供后续维护者和 Agent 查阅。代码迁移时将相关注释一并移到对应位置。旧设计或特定工具版本的说明可补注适用范围。存疑时先核实，确认有误后优先就地纠正并说明依据。提交前检查差异，避免误删注释。
- 改设计名、输出名、角点、库或目录后，全仓库搜索下游消费者（Formality、ICC2、StarRC/PT、PV、ECO、RedHawk 的 `.gsr`/`.cmd`/`.smc`）。
- 会删除/重建本地目录的脚本：`00_dc/clean.sh`、编号 ICC2/ECO 阶段、PV 合并脚本。执行前确认待保留结果。
- 不提交 PDK、`.db`、LEF/tech 文件、NDM、GDS/OASIS、提取数据库和大网表；`.gitignore` 已覆盖大部分路径（`eco/data/lef/` 里 13 个 LEF 是历史遗留，不要照此新增）。提交前看 `git status`，生成物噪声要区分。
- 单分支 `main` 直接提交，日志沿用中文 `feat:`/`fix:`/`chore:` 风格。
- shell 返回 0、`tee` 成功、日志文件存在都不能证明跑通；必须看工具真实退出状态、完整日志中的 error/unresolved、以及预期产物能否被下游读取。
