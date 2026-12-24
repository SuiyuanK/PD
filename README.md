# 数字 IC 物理设计（数字后端）参考流程

本仓库收录了学习和项目实践中的数字 IC 后端脚本。各阶段来自不同项目，脚本、约束和学习笔记都可能保留旧设计的假设。复用时先看实际入口和输入，再用本次工具日志、报告和输出验证。

主要工具包括 Synopsys Design Compiler、Formality、IC Compiler II（ICC2）、PrimeTime、StarRC，Siemens EDA（Mentor）Calibre，以及 Ansys/Apache RedHawk。

> [!IMPORTANT]
> 当前检出内容不能直接从 RTL 一路跑到签核。最近在 Linux 上验证了 [DC 全芯片综合](#dc-run) 和成品 DDC 回读。Formality、ICC2 和后续阶段尚未用这批输出串联验证。

## 复用前先确认

运行任何阶段前，先核对以下项目专属内容：

1. 顶层模块、RTL、综合网表、SDC、SVF 和 DEF/GDS/OASIS；
2. 标准单元、I/O 单元、SRAM/宏单元的时序库、物理库和模型；
3. PVT 角点、RC 角点与多模式多角点（MCMM）场景；
4. 电源/地网络、层栈、Floorplan、I/O/Pad 规划及签核规则；
5. 阶段 NDM 数据库、寄生文件、报告和下游消费路径；
6. 工具版本、许可证、Linux 挂载路径及其他机器相关设置。

仓库不包含所有项目所需的 RTL、PDK、专有库和大型生成物。不要将脚本内的设计名、绝对路径或工艺版本视为可移植默认值。

## 项目配置与流程关系

### 当前保留的项目配置

| 阶段或区域 | 当前配置 | 复用时的含义 |
| --- | --- | --- |
| `00_dc/` | `soc_pad_wrapper` | 默认从 `00_dc/` 相对路径 `../../LZR_ASIC` 读取 RTL，约束为 `data/soc_pad_wrapper.tcl`。 |
| `01_fm_post_dc/` | `CNN` | 仍指向 `../../RTL`。先统一顶层、RTL 版本、库、网表和 SVF。 |
| `02_pr/` | `soc_pad_wrapper` | ICC2 物理实现主流程示例；其导入网表及工艺输入需要按项目准备。 |
| `03_fm_post_pr/` | `conv` | 后 PR Formality 的独立配置，当前设计名、路径、压缩网表和 Tcl 变量存在需同步适配的项。 |
| `eco/`、`04_pt/`、`05_pv/`、`06_power/` | 多以 `image_icb` 为例 | 后期 ECO/签核项目配置，不能自动消费 `02_pr/` 的 `soc_pad_wrapper` 输出。 |

下图表示阶段之间需要传递的数据。即使两个阶段的顶层同名，也要检查它们是否使用同一版网表和约束。

### 主线与 ECO 反馈闭环

```text
RTL
 │
 ├─ 00_dc              RTL 综合（DC）
 ├─ 01_fm_post_dc      RTL ↔ 综合网表等价验证（Formality）
 ├─ 02_pr              ICC2 物理实现：导入、Floorplan、Power Routing、
 │                      布局、CTS、布线、优化与 Chip Finish
 ├─ 03_fm_post_pr      综合后 ↔ PR 后网表等价验证（按项目适配）
 ├─ 04_pt/starrc       寄生参数提取（RC Extraction）
 ├─ 04_pt/sta          静态时序分析（Static Timing Analysis，STA）
 │    │
 │    ├─ 若 PT 存在 timing/hold/setup 等违例
 │    │  └─ eco          ECO 修复 → 回到 04_pt/starrc 与 04_pt/sta 复查
 │    │
 ├─ 05_pv              物理验证（Physical Verification，PV）
 │    │
 │    ├─ 若 PV 存在 DRC 等违例
 │    │  └─ eco          ECO 修复 → 回到 04_pt/starrc、04_pt/sta 与 05_pv 复查
 │    │
 ├─ 06_power           RedHawk 电源完整性、IR drop 与 EM 分析
 └─ 07_signoff_check   辅助签核检查
```

`eco/` 不是固定的末端步骤：它以已有实现 NDM 数据库和 PT/PV 检查报告为输入。ECO 影响网表、布局或布线时，应重新执行受影响的提取、STA、PV、Power 及辅助签核检查。`others/` 保存辅助工具、库生成脚本和参考资料，不是生产流程阶段。

## 运行环境与目录约定

流程面向具备许可证的 Linux/Unix EDA 环境。Bash/C shell 包装器、`tee`、后台作业及商业 EDA 二进制程序不能在 Windows PowerShell 中直接执行。大多数脚本使用相对路径，必须从所属阶段目录启动。

```text
PD/
├─ 00_dc/                  RTL 综合
├─ 01_fm_post_dc/          综合后形式等价验证
├─ 02_pr/                  ICC2 物理实现主流程
├─ 03_fm_post_pr/          PR 后形式等价验证
├─ 04_pt/starrc/           StarRC 寄生参数提取
├─ 04_pt/sta/              PrimeTime 多角点 STA
├─ 05_pv/                  GDS 合并、DRC/Antenna、LVS、Dummy Fill 资料
├─ 06_power/               APL-DI、RedHawk 电源完整性与 EM
├─ 07_signoff_check/       ICC2/PrimeTime 会话内检查片段
├─ eco/                    PT/PV 违例的后期 ECO 修复
├─ others/                 辅助工具和参考材料
└─ doc/                    课程与流程资料
```

常见目录用途：

- `data/`：阶段输入、项目本地工艺或设计数据；
- `nlib/`、`*.nlib`：ICC2 的阶段 NDM 数据库；
- `outputs/`：正式阶段输出；
- `rpts/`、`reports/`：工具报告；
- `logs/`、`log/`：日志；
- `WORK/`、`tmp_work/`：工具工作目录。

这些命名是仓库约定，不保证所有阶段均提供完整、相互兼容的实现。

## 按阶段使用

以下命令以仓库根目录为起点，各阶段独立执行。运行前检查可能被覆盖的同名结果。

<a id="dc-run"></a>
### 1. RTL 综合（DC）

#### 首次运行

在 PD 项目跑 DC 时，直接在 `00_dc/` 执行 `./run_dc.sh`，新结果留在原目录。每次启动新一轮前先确认没有在跑的 DC，将旧网表、报告、生成日志和其他上轮产物移到项目根目录 `tmp/` 下新建的唯一子目录。保留脚本、RTL、库、约束及 `logs/extract_error_warning.py`。使用 `compile` 或 `auto` 时，保留本轮要复用的未映射 DDC、原始 SVF 和校验清单。不要用 `clean.sh` 代替迁移。该迁移由运行者执行，脚本不会自动搬移旧结果。

入口 [run_dc.sh](00_dc/run_dc.sh) 自动切换到 `00_dc/`，调用 [dc.tcl](00_dc/scripts/dc.tcl)。需要 Bash、`flock`、`sha256sum`、`dc_shell-xg-t` 和可用的 DC 许可证。运行前先检查以下三项。

1. **RTL**。默认目录为 `../../LZR_ASIC`，相对于 `00_dc/` 解析。也可用环境变量 `rtlDir` 指定绝对路径。核对根目录的 `rtl_verilog.list`、`rtl_sverilog.list` 与 `rtl/`，检查遗漏、重复、仿真文件、编译顺序、宏和头文件搜索路径。清单中的 `rtl/...` 相对于 `$rtlDir`，源码中直接引用的 `config.h` 由 `$rtlDir/rtl` 提供。当前设计无需单独列出 UART 和 CPU 的 IP 子目录。当前顶层在 SystemVerilog 清单中。入口按清单内容自动选择语言，无需手动开关。
2. **工艺库**。按 Tcl 的 `target_library` 和 `link_library` 准备 `data/lib/`。当前映射使用三种 VT 的标准单元库，存储器和 PAD 库用于链接。专有库需自行准备。
3. **设计约束**。核对 [soc_pad_wrapper.tcl](00_dc/data/soc_pad_wrapper.tcl) 与 RTL。当前输入 100 MHz，系统二分频为 50 MHz，CPU 三分频约 33.33 MHz，高电平持续 10 ns。换设计时还要复核 PUF 层级检查、环振时钟、PAD、复位和 `dc.tcl` 中的专用单元替换。

[历史约束](00_dc/data/ref/) 是早期学习时根据当时资料手工编写的示例，DC 不会自动加载。复用时按当前 RTL、接口规格和工艺库重新核对时钟、复位、I/O 延迟、驱动与负载、时序例外，缺少依据的数值应标注为暂定。实际使用的约束放在 `00_dc/data/<顶层>.tcl`。

```bash
cd 00_dc
./run_dc.sh all
```

#### 生成和核对 RTL 清单

在 `00_dc/` 下使用 [rtl_filelist.py](00_dc/scripts/rtl_filelist.py)（Python 3.8+，标准库）。`--root` 指向含 `rtl/` 的工程目录，省略时使用当前工作目录。清单位于工程根目录，每行一条相对路径。

```bash
python3 scripts/rtl_filelist.py --root ../../LZR_ASIC --dry-run
# 确认增删符合设计意图后再写入
python3 scripts/rtl_filelist.py --root ../../LZR_ASIC --write
python3 scripts/rtl_filelist.py --root ../../LZR_ASIC --check
```

- 默认只预览。`--check` 一致返回 0，有差异返回 1，参数或扫描错误返回 2。DC 不会自动重写清单。
- `.v`、`.sv` 分别写入 `rtl_verilog.list`、`rtl_sverilog.list`。`.h`、`.vh`、`.svh` 所在目录去重后写入 `rtl_include.list`。DC 按该表顺序搜索头文件，该表为空或缺失时回退到 `$rtlDir/rtl`。新增或修改头文件目录表会使 DDC 缓存失效。
- 扫描仅覆盖 `rtl/`，跳过隐藏目录、常见仿真目录和测试文件名。可重复传入 `--exclude 'rtl/ip/example/*'`，每次使用相同过滤条件。写入时保留仍匹配的旧条目顺序，追加按名称排序的新条目，移除重复和未匹配条目。人工排除的文件若未指定过滤条件会被重新加入。检查 package 顺序和同名头文件后再综合。

#### 配置与自动识别

日常配置集中在 `run_dc.sh` 顶部的「用户配置区」，包括 RTL 根目录、顶层、核数、默认运行模式及优化选项。通过该入口启动 DC，脚本会在本次日志目录生成三份清单副本，去掉空行及以 `#` 或 `//` 开头的整行注释，保留有效条目的原始顺序。

缺失或清理后为空的语言清单会跳过。两份源码清单均无条目时，脚本在启动 DC 前报错。头文件目录单独判断，不调用 `analyze`。自动识别只依据清单，新增 RTL 后请先核对清单。

#### 选择运行模式

| 命令 | 行为 |
| --- | --- |
| `./run_dc.sh all` | 强制重新读取 RTL，再启动独立 DC 会话综合。首次运行或需要完整计时时使用。 |
| `./run_dc.sh read` | 只做 RTL 分析、展开、链接和设计检查，生成未映射 DDC、对应 SVF 和校验清单。 |
| `./run_dc.sh compile` | 校验缓存后重新加载约束并综合。缓存缺失或不匹配时退出，适用于只调整约束的迭代。 |
| `./run_dc.sh auto` 或 `./run_dc.sh` | 缓存有效时执行编译，否则完整重跑。 |

缓存由 `outputs/<顶层>_unmapped.{ddc,svf,sha256}` 组成。脚本检查顶层、DC 入口路径与文件、`run_dc.sh`、`scripts/dc.tcl`、已有的清单、`rtl/` 和 `data/lib/` 下的文件，以及 DDC 和 SVF 本身。仅修改设计约束不会使缓存失效。直接编辑 `run_dc.sh` 的配置区也会触发重读。外部 include 文件、工具启动配置等可能未被覆盖，变更后用 `all`。

#### 如何判断本轮是否可交付

- **运行状态**。查看 `logs/<时间戳>.<随机后缀>/` 下实际执行阶段的 `read.log`、`compile.log` 和 `times`。入口检查管道状态、错误行、阶段完成标记及部分关键产物的大小和更新时间。每个 DC 阶段结束后自动调用 [extract_error_warning.py](00_dc/logs/extract_error_warning.py)，在本轮目录生成 `read_err_war.log` 或 `compile_err_war.log`。先看 Fatal、Error 和各类 Warning 的次数，再按首例行号回查原日志。手动运行 `python3 logs/extract_error_warning.py 日志文件或目录` 可重新汇总，指定目录时递归处理。摘要不覆盖时序和设计规则报告。
- **时序和覆盖**。在 `rpts/` 查看 `setup.rpt`、`hold.rpt`、`clock_final.rpt`、`check_timing_final.rpt` 和 `<顶层>.constraint.rpt`。前两份保留五位小数。核实未约束端点、环路断弧和电气违规，区分面积、功耗零目标与真实设计限制。
- **面积和门控**。查看 `qor.rpt`、`area_hierarchy.rpt`、`clock_gating.rpt` 和 `<顶层>.power.rpt`。功耗比较应使用一致的活动率和库条件。
- **交付物**。编译阶段先从未映射 SVF 复制出新的最终 SVF，再追加本轮优化记录。`outputs/` 生成同一顶层的 `.v`、`.ddc`、`.sdc`、`.svf` 和 `_post_dc.sdf`。Formality 使用最终 SVF 和对应网表。ICC2 的输入目录需另行核对。

> [!WARNING]
> 只有日志按次分目录。`WORK/`、`rpts/` 和 `outputs/` 会复用，单跑 `read` 后可能仍有上次的成品网表。[clean.sh](00_dc/clean.sh) 会从调用者当前目录删除 `outputs/`、`rpts/`、`WORK/`、`alib*`、`filename*`、`default.svf` 和 `command.log`，保留 `logs/`。运行前确认工作目录和待保留结果，综合期间不要清理。

#### SS / FF 库配对与复核

编译时在读入 DDC 前用 `set_min_library` 配对 10 组库。标准单元沿用 basic 模型，三种 VT 和 PAD 的最大延迟角为 SS 0.99 V、125 °C，最小延迟角为 FF 1.21 V、−40 °C。六份 SRAM 采用原 SS 0.90 V 和项目 PT 快角对应的 FF 1.21 V。当前网表没有这些 SRAM 实例，改用宏前须按供电规格重新选择角点。库放在 `00_dc/data/lib/`，不提交 Git。查看 `rpts/libraries.rpt` 及 setup、hold 报告的 Operating Conditions 确认生效。

回读原 SS 单角综合的网表，保留原约束时，SS 最差 Setup 为 +0.00026 ns，FF 最差 Hold 为 −0.20206 ns。显式加入 FF 后尚未重新综合。旧设计全局最大电容约 0.01245 pF，低于 PBS4RN/PAD 自身的 3.824 pF。库最小总负载 9.824 pF，外加 6 pF 仅用于试算，实际需结合板级负载和接口时序重新约束。

#### 全芯片实测记录

在 Linux 上用 DC X-2025.06-SP4 分别从 RTL 开始运行。两轮使用相同的 50 个 Verilog 文件、1 个 SystemVerilog 文件、库和设计约束。按两次 DC 会话的 elapsed time 相加计时。

| 并行上限 | RTL 读取 | 综合及导出 | 合计 |
| --- | ---: | ---: | ---: |
| 8 核 | 20 分 18 秒 | 48 分 14 秒 | 68 分 32 秒 |
| 16 核 | 19 分 50 秒 | 62 分 55 秒 | 82 分 45 秒 |

本次 16 核总耗时增加 20.7%。两次超线程状态和报告项有差异，不能单独归因于核数。当前脚本上限为 8，实际并行度随阶段变化。比较性能时固定工具、硬件状态、报告项和输入，分开记录读取与编译时间。

**正式综合对照**。三次使用同一份未映射 DDC 和原始 SVF，约束、综合策略和报告项一致。两次 8 核运行使用相同脚本。下表按 DC 会话计时，只计编译及导出，不包含 RTL 读取和独立回读检查。

| 超线程 | 并行上限 | 编译及导出耗时 | 累计 CPU 时间 | DC 报告内存（含子进程） |
| --- | --- | ---: | ---: | ---: |
| 关闭 | 8 核 | 52 分 51 秒 | 5687 秒 | 6363 MB |
| 开启 | 8 核 | 57 分 13 秒 | 6121 秒 | 6257 MB |
| 开启 | 16 核 | 62 分 55 秒 | 11395 秒 | 7744 MB |

**测试平台与超线程勘误**。本机为第 13 代 Intel Core i5-13500HX。Intel 在[规格更新第 42 页（RPL081）](https://cdrdv2-public.intel.com/740518/740518_033.pdf#page=42)中记录了这一代处理器的超线程问题。开启 HT 后，在特定微架构条件下，同一物理核上的一个逻辑线程执行长延迟指令时，可能延迟另一个逻辑线程的指令执行。Intel 指出 BIOS 可能缓解该问题。本次测试未确认触发 RPL081，不能据此将耗时差异归因于该勘误。8 核与 16 核是 DC 的并行上限，两者对比时 HT 均开启。

同为 8 核时，关闭超线程少用 4 分 22 秒（7.6%）。开启超线程时，8 核比 16 核少用 5 分 42 秒（9.1%）。每种配置仅测一次，结果可能受温度和后台负载影响。上表采用相同报告项，与早期 48 分 14 秒的旧脚本记录分开比较。仓库默认上限为 8 核。

三次正式综合的网表及 SDC 去掉注释后分别一致，最差 Setup、Hold 和单元面积也一致。三份成品 DDC 重新读取并链接后均有 515 个时钟、0 个未映射单元。以下数据来自引入 FF 前的单角基准。

- SS 角最差 Setup 为 +0.00026 ns，位于 PUF，最差 Hold 为 +0.01825 ns。仍需快角和布线后检查。
- 256 个时序环路需对照环振实例逐一核实。UART_RX、UART_TX 两个端点未约束最大延迟，外部 SRAM 延迟为临时预算。
- 462 条最大电容违规和 191 条最小电容违规待处理。面积和漏电零目标各产生一条额外违规。生成网表仅表示综合完成。

### 2. 综合后形式等价验证（Formality）

入口：`01_fm_post_dc/run_fm.sh` 与 `scripts/run_fm.tcl`。

```bash
cd 01_fm_post_dc
./run_fm.sh
```

**先调整配置再执行上面的命令。** [run_fm.sh](01_fm_post_dc/run_fm.sh) 仍使用 `CNN` 和 `../../RTL`，网表和 SVF 均取自 `../00_dc/outputs`。对当前设计需改为 `soc_pad_wrapper` 并对齐 RTL 清单、宏、库和本轮最终 SVF。若 DC 在独立目录运行，还需同步修改两个输入目录。

该包装器会清理旧日志、重建临时工作目录。验收时检查 Formality 最终 `verify` 结论与完整日志，不要只看 Shell 返回状态。

### 3. ICC2 物理实现（PR）

`02_pr/scripts/` 的编号脚本表示正常依赖顺序：

```text
01_import_netlist.tcl   导入网表、约束并创建初始 NDM 数据库
02_floorplan.tcl        布局规划（Floorplan）
03_power_routing.tcl    电源网络（Power Routing）
04_place_opt.tcl        布局优化（Placement Optimization）
05_cts.tcl              时钟树综合（Clock Tree Synthesis，CTS）
06_cts_opt.tcl          CTS 后优化
07_route.tcl            布线（Routing）
08_route_opt.tcl        布线后优化（Route Optimization）
09_chipfinish.tcl       Chip Finish 与交付物输出
```

`00_common_design_settings.tcl` 是由编号阶段 source 的共享配置，不是独立入口。`01_import_netlist.tcl` 使用共享配置中的网表路径。[共享配置](02_pr/scripts/00_common_design_settings.tcl) 指向 `02_pr/data/soc_pad_wrapper.v` 和 `02_pr/data/soc_pad_wrapper.sdc`，不会自动跟随 DC 输出更新。导入前核对两份文件的版本，并审查 DC 的理想网络与复位约束。

#### PR 的状态门控与迭代

不能从 `01` 到 `09` 一次性无脑运行。先建立初始数据库：

```bash
cd 02_pr
icc2_shell -f scripts/01_import_netlist.tcl
```

随后围绕 `02_floorplan.tcl` 与 `03_power_routing.tcl` 反复调整、运行和检查。迭代依据至少包括：利用率、宏单元、I/O/Pad、供电拓扑、层栈、IR drop、EM、拥塞与时序结果。每轮必须确认相关 NDM 数据库、日志、QoR 和检查报告；基础物理架构稳定后，才按实际需要逐阶段推进 Placement、CTS、Routing 和 Chip Finish。

每个后续阶段依赖前一阶段的 NDM 数据库，不能从空会话跳过前序状态直接运行。多个阶段会删除同名目标 NDM 数据库并重建报告；`09_chipfinish.tcl` 会删除、重建 `02_pr/outputs/`，再写出压缩网表、DEF、GDS/OASIS、LEF 等交付物。

> [!WARNING]
> 当前 `09_chipfinish.tcl` 中 tech LEF 的输出变量需要结合实际产物检查；不要仅以脚本结束判断 `.tlef` 已正确生成。

`scripts/teacher/` 是替代/参考材料，不能在未核对设计假设、库和数据库格式的前提下与主编号阶段混用。

### 4. PR 后形式等价验证（Formality）

入口文件存在：

```bash
cd 03_fm_post_pr
./run_fm.sh
```

但当前配置是运行前阻断项，而非可直接执行的连续入口。适配时应一起核对：

- `TOP_MODULE=conv` 与当前 PR 默认 `soc_pad_wrapper` 不一致；
- `post_pr_Dir` 指向 `../02_pr/data`，而 PR Chip Finish 写入 `../02_pr/outputs`；
- PR 输出使用压缩 `.v.gz` 网表，读取规则需相应调整；
- `scripts/run_fm.tcl` 定义 `TOPDIR`，但后续使用 `${topDir}`；
- DC 输出设计名、PR 设计名、库和黑盒策略必须统一。

完成上述适配后，再检查 Formality 的匹配、未解析模块和最终等价结果。该包装器同样会重建日志与临时工作目录。

### 5. 寄生参数提取与 STA

一般依赖顺序是先完成 StarRC 的 RC Extraction，再让 PrimeTime 使用对应寄生参数：

```bash
cd 04_pt/starrc
./run_starrc.sh

cd ../sta
./run_pt.sh
```

`run_starrc.sh` 会后台启动其配置的多个角点，但没有 `wait`；脚本返回仅表示任务已提交。开始 STA 前，确认所有提取任务结束，并逐个检查日志、寄生文件及 short/open 结果。

`run_pt.sh` 顺序运行多个角点，没有 fail-fast 或统一状态汇总。可在单个已适配角点中执行：

```bash
cd 04_pt/sta/<CORNER_DIRECTORY>
pt_shell -f run_pt.tcl
```

当前 StarRC/STA 脚本使用 `image_icb` 和 `eco/nlib/image_icb_09_chipfinish.nlib` 等后期项目配置，不是 `02_pr/soc_pad_wrapper` 输出的自动下游。验证时检查库、网表、SDC、寄生文件、时钟/例外约束、unconstrained path、setup/hold、transition、capacitance 与所有工具错误。

### 6. 物理验证（PV）

`05_pv/` 中存在多条需要按项目适配的路径，它们不会自动串联：

- `merge/icw/run_icw.csh`：删除本地 `data/pr_outputs` 和日志后，复制 `02_pr/outputs` 并执行 ICW 合并；脚本没有 shebang，应使用现场支持的 Unix Shell 显式启动；
- `merge/Calibredrv/merge.tcl`：Calibre 合并配置，当前包含 `image_icb`、外部路径和旧 `04_pv` 目录；
- `drc/run_drc.sh`：依次执行 Calibre DRC 与 Antenna；
- `lvs/`：LVS 相关脚本，包含机器相关的网表路径；
- `dummy/`：Dummy Fill 工艺资料；`merge_dummy.tcl` 只合并外部产生的 `Dummy.gds`，不生成 Dummy Fill。

DRC/Antenna 入口：

```bash
cd 05_pv/drc
./run_drc.sh
```

按项目配置 GDS、网表、规则文件、层映射、顶层名称和输出扩展名。ICW 当前匹配压缩 GDS 文件名，而 ICC2 Chip Finish 的输出命名也需实际核验；Calibre 合并、DRC runset 和 ICW 输出之间没有自动连接。

> [!WARNING]
> GDS 合并相关脚本会删除并重建本地中间目录和日志。执行前检查输入与待保留结果。

### 7. RedHawk、APL-DI

APL-DI（design-independent）是 RedHawk 设计分析前的标准单元库准备流程，不等同于某个设计的静态/动态功耗分析。仓库在 `06_power/apldi/{hvt,lvt,rvt}/` 中为 HVT、LVT、RVT 提供了示例 `apldi.conf` 和 `apldi.cmd`。

按实际项目使用的工艺库、VT 库和角点执行：

1. 修改 `apldi.conf` 中的 LEF、CDL/SPICE、Liberty、器件模型、VDD/VSS、PVT 角点、仿真器、并行度及工作目录；
2. 确认 `06_power/data/celllist/<vt>/` 与所用库一致；
3. 从对应 VT 目录以现场支持的 POSIX Shell 执行 `apldi.cmd`；
4. 检查 `apldi`、`aplmerge` 产生的 `.cdev`、`.pwcdev` 和 `.spiprof`，并只在匹配的 RedHawk 配置中使用它们。

例如：

```bash
cd 06_power/apldi/hvt
sh apldi.cmd
```

当前脚本定义的产物仅覆盖其列出的 FF/SS 角点；更换工艺库、VT、器件模型、供电或角点后，应重新生成匹配结果。

RedHawk Tcl 入口为 `ele_static_power/run_static_power.tcl`、`ele_dynamic_power/run_dynamic_power.tcl` 与 `ele_signal_em/run_signalem.tcl`。常见调用形式示例：

```bash
cd 06_power/ele_static_power
redhawk -f run_static_power.tcl
```

实际启动程序和参数依赖已安装 RedHawk 版本。当前 GSR 配置读取 `image_icb` ECO DEF，并保留旧 `../../03_pt/starrc/` 寄生路径和容错选项；它不能直接分析 `02_pr/soc_pad_wrapper`，也不应在未核对 LEF/DEF/库一致性时依赖容错选项掩盖错误。`write_timing_file.tcl` 同样包含机器相关的 Ansys 路径和 `image_icb` 会话设置。

### 8. ECO 与辅助签核检查

PT 或 PV 报告发现 timing、hold、setup、DRC 等违例后，可在已有实现数据库的可恢复副本上开展 ECO：

1. 保存当前 NDM 数据库、网表、报告与违例输入；
2. 按问题选择 `eco/scripts/fix_drc.tcl`、`fix_hold.tcl` 或 `fix_stup.tcl`；
3. 这些脚本会写入并覆盖 `eco/scripts/fix_ecotiming.tcl`，不要将它当作稳定、独立的固定输入；
4. 使用 `eco/scripts/09_chipfinish.tcl` 完成合法化、ECO 布线、输出与报告；该脚本会改动数据库并重建 `eco/outputs/`、`eco/rpts/`；
5. 重新执行受影响的 STA、PV 与必要的 Power 分析，确认修复未引入新违例。

当前 ECO 以 `image_icb` 为例，需替换为目标项目的 NDM、库、约束和检查输入后才能使用。

`07_signoff_check/` 是已加载设计的 ICC2/PrimeTime 交互会话片段：

- `01_check_net_length.tcl`：对超长 clock/signal net 插入 buffer 后生成报告，会修改当前设计；
- `check_vt_ratio.tcl`：统计不同 VT 单元的数量与面积，比例需由调用者据此计算；
- `check_dcap_ecocap.tcl`：依次改变 GUI 当前选择，后一次选择会覆盖前一次选择，不是统一的累计选择集合。

## 验证与提交边界

仓库没有根目录 build、lint、CI 或自动测试命令。每次变更应运行最小受影响阶段或角点，并检查：

1. 工具真实退出状态，以及 `tee`、后台任务对状态判断的影响；
2. 完整日志中的 error、warning、unresolved reference 和缺失输入；
3. 预期 NDM、网表、寄生文件、报告等产物是否生成且能被下游读取；
4. Formality 等价结果；
5. STA 约束完整性、setup/hold、transition、capacitance；
6. PV 的 DRC、Antenna、LVS、short/open；
7. RedHawk 的库、VT、角点、活动率、IR drop 和 EM 输入一致性。

修改设计名、输出文件名、角点、库或目录后，必须搜索下游 Formality、ICC2、StarRC/PrimeTime、PV、ECO 和 RedHawk 消费者。提交前使用 `git status` 检查生成物；不要提交 PDK、`.db`、LEF、NDM、技术文件、GDS/OASIS、提取数据库、大型网表或其他专有数据。

## 参考资料

- [`doc/dc.docx`](doc/dc.docx)：数字集成电路课程中对老师提供的 DC 脚本所作的注释与学习资料；
- [`doc/pr.docx`](doc/pr.docx)：数字集成电路课程中对老师提供的 PR 脚本所作的注释与学习资料；
- [`doc/PPT/`](doc/PPT/)：课程讲义和演示资料；
- [`SMIC_IO_Cell_Categories_CN.md`](SMIC_IO_Cell_Categories_CN.md)：SMIC I/O 单元分类参考。

这些课程文档针对老师提供的脚本编写，和仓库内本人持续调整的脚本并非逐行对应。阅读时应以当前目录中的脚本及其实际配置为准。
