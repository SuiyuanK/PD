# 数字 IC 物理设计（数字后端）参考流程

本仓库收录了学习和项目实践中的数字 IC 后端脚本。各阶段来自不同项目，脚本、约束和学习笔记都可能保留旧设计的假设。复用时先看实际入口和输入，再用本次工具日志、报告和输出验证。

主要工具包括 Synopsys Design Compiler、Formality、IC Compiler II（ICC2）、PrimeTime、StarRC，Siemens EDA（Mentor）Calibre，以及 Ansys/Apache RedHawk。

> [!IMPORTANT]
> 当前检出内容不能直接从 RTL 一路跑到签核。最近在 Linux 上验证了 [DC 全芯片综合](#dc-run) 和成品 DDC 回读。第四轮在虚拟机中检查了综合后 Formality 和 ICC2 网表导入，验证范围见各节。尚未完成布局布线及签核。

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
| `01_fm_post_dc/` | `soc_pad_wrapper` | 与 DC 共用 RTL 清单处理，读取最终网表和 SVF。 |
| `02_pr/` | `soc_pad_wrapper` | 默认读取 DC 输出目录中的网表和 SDC，物理库和工艺输入需另备。 |
| `03_fm_post_pr/` | `soc_pad_wrapper` | 比较 DC 逻辑网表与 Chip Finish 导出的压缩逻辑网表。 |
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

在 PD 项目跑 DC 时，直接在 `00_dc/` 执行 `./run_dc.sh`，新结果留在原目录。每次启动新一轮前先确认没有在跑的 DC，将旧网表、报告、生成日志和其他上轮产物移到项目根目录 `tmp/` 下新建的唯一子目录。保留脚本、RTL、库、约束及 `logs/extract_error_warning.py`。使用 `compile` 或 `auto` 时，保留本轮要复用的未映射 DDC、原始 SVF、`WORK/.rtl_ready` 和 `WORK/.cache/read.start`。`run_dc.sh` 自动迁移同阶段旧日志与摘要，其他产物需在启动前单独迁移。

入口 [run_dc.sh](00_dc/run_dc.sh) 自动切换到 `00_dc/`，调用 [dc.tcl](00_dc/scripts/dc.tcl)。需要 Bash、`flock`、`dc_shell-xg-t` 和可用的 DC 许可证。运行前先检查以下三项。

1. **RTL**。默认目录为 `../../LZR_ASIC`，相对于 `00_dc/` 解析。也可用环境变量 `rtlDir` 指定绝对路径。核对根目录的 `rtl_verilog.list`、`rtl_sverilog.list` 与 `rtl/`，检查遗漏、重复、仿真文件、编译顺序、宏和头文件搜索路径。清单中的 `rtl/...` 相对于 `$rtlDir`，源码中直接引用的 `config.h` 由 `$rtlDir/rtl` 提供。当前设计无需单独列出 UART 和 CPU 的 IP 子目录。当前顶层在 SystemVerilog 清单中。入口按清单内容自动选择语言，无需手动开关。
2. **工艺库**。按 Tcl 的 `target_library` 和 `link_library` 准备 `data/lib/`。当前映射使用三种 VT 的标准单元库，存储器和 PAD 库用于链接。专有库需自行准备。
3. **设计约束**。核对 [soc_pad_wrapper.tcl](00_dc/data/soc_pad_wrapper.tcl) 与 RTL。当前输入 100 MHz，系统二分频为 50 MHz，CPU 三分频约 33.33 MHz，高电平持续 10 ns。换设计时还要复核 PUF 层级检查、环振时钟、PAD、复位和 `data/<顶层>_post.tcl` 中的专用单元替换。

[历史约束](00_dc/data/ref/) 是早期学习时根据当时资料手工编写的示例，DC 不会自动加载。复用时按当前 RTL、接口规格和工艺库重新核对时钟、复位、I/O 延迟、驱动与负载、时序例外，缺少依据的数值应标注为暂定。实际使用的约束放在 `00_dc/data/<顶层>.tcl`。

```bash
cd 00_dc
./run_dc.sh all
```

#### DC 脚本结构

只有五个综合阶段编号。`run_dc.sh` 负责配置和阶段选择，`dc.tcl` 在 read 和 compile 两个会话中分别加载 `00_setup.tcl`。read 执行 01，compile 执行 02 至 04。

| 综合阶段 | 作用 |
|---|---|
| `scripts/00_setup.tcl` | 路径、SS 映射库与链接库、RTL 展开设置 |
| `scripts/01_read_rtl.tcl` | analyze、elaborate、link、检查、输出未映射 DDC/SVF |
| `scripts/02_compile.tcl` | FF 配对、高扇出模型、加载顶层约束、综合、Hold 修复和检查点 |
| `scripts/03_reports.tcl` | 命名转换前的时序、面积、功耗、门控、VT 统计 |
| `scripts/04_export.tcl` | 重命名、关闭 SVF、最终时钟和时序检查、导出网表与约束 |

| 入口与辅助脚本 | 作用 |
|---|---|
| `scripts/dc.tcl` | 选择 read 或 compile 会话 |
| `scripts/dc_runtime.sh` | 运行环境、锁、缓存和日志 |
| `scripts/rtl_filelist.py` | 手动生成或检查 RTL 清单，运行入口不会自动重写清单 |
| `scripts/rtl_inputs.sh` | 检测有效语言清单，与 FM 共用 |
| `scripts/rtl_paths.tcl` | 解析 RTL 头文件目录，与 FM 共用 |
| `data/<顶层>_post.tcl` | 按顶层选择可选后处理。本设计必须携带 `soc_pad_wrapper_post.tcl` 以执行 PUF 替换 |
| `scripts/qor_summary.py` | 汇总综合报告，可手动对比两轮结果 |

跨机器运行 FM 时，需同时携带 DC 的 `rtl_inputs.sh` 和 `rtl_paths.tcl`。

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

日常配置集中在 `run_dc.sh` 顶部的「用户配置区」，包括 RTL 根目录、顶层、核数、默认运行模式及优化选项。DC 直接读取 RTL 工程根目录下的清单，日志目录不保存清单副本。语言检测忽略空行和整行注释。源码清单使用 DC 支持的文件列表语法，建议每行一个相对路径。LZR_ASIC 工程根目录也可以直接执行 `python3 rtl_filelist.py --write`。

缺失或清理后为空的语言清单会跳过。两份源码清单均无条目时，脚本在启动 DC 前报错。头文件目录单独判断，不调用 `analyze`。自动识别只依据清单，新增 RTL 后请先核对清单。

#### 选择运行模式

| 命令 | 行为 |
| --- | --- |
| `./run_dc.sh all` | 强制重新读取 RTL，再启动独立 DC 会话综合。首次运行或需要完整计时时使用。 |
| `./run_dc.sh read` | 只做 RTL 分析、展开、链接和设计检查，生成未映射 DDC、对应 SVF 和完成标记。 |
| `./run_dc.sh compile` | 校验缓存后重新加载约束并综合。缓存缺失或不匹配时退出，适用于只调整约束的迭代。 |
| `./run_dc.sh auto` 或 `./run_dc.sh` | 缓存有效时执行编译，否则完整重跑。 |

读取前清空 `WORK/.rtl_ready`，成功并复查输入后才写入有效标记。复用时检查顶层、RTL 根目录、DC 路径、三份清单的存在状态、大小和修改时间。以 `WORK/.cache/read.start` 为基准检查 RTL 目录树、库目录树、DC 可执行文件及 `scripts/` 下 dc、00_setup、rtl_paths、01_read_rtl 四份 Tcl 和 rtl_inputs.sh 的修改时间，并确认未映射 DDC、SVF 非空且来自本轮读取。修改核数、综合开关或设计约束可复用缓存。

旧版缓存首次需用 `all` 重建。保留时间戳的文件替换、外部头文件或启动环境变化可能漏判，此时手动运行 `all`。

#### 比较两次综合

在 `00_dc/` 执行下列命令，将 OLD 替换为实际迁移目录。按新值减旧值计算差值，顶层或时序角点不一致时拒绝比较。版本、功耗活动率、约束和并发负载仍需人工核对。

```bash
python3 -B scripts/qor_summary.py soc_pad_wrapper --compare ../tmp/OLD/rpts/qor_summary.rpt rpts/qor_summary.rpt
```

#### 如何判断本轮是否可交付

- **运行状态**。查看 `logs/read.log` 和 `logs/compile.log`，每阶段耗时写在日志末尾。阶段起始时间标记放在 `WORK/.cache/`。入口检查管道状态、错误行、阶段完成标记及部分关键产物的大小和更新时间。每个 DC 阶段结束后自动调用 [extract_error_warning.py](00_dc/logs/extract_error_warning.py)，在 `logs/` 生成 `read_err_war.log` 或 `compile_err_war.log`。先看 Fatal、Error 和各类 Warning 的次数，再按首例行号回查原日志。手动运行 `python3 logs/extract_error_warning.py 日志文件或目录` 可重新汇总，指定目录时递归处理。摘要不覆盖时序和设计规则报告。
- **综合汇总**。compile 成功后自动生成 `rpts/qor_summary.rpt`，请核对日期。可在 `00_dc/` 执行 `python3 -B scripts/qor_summary.py soc_pad_wrapper` 复查同一轮报告。手动复查不检查时间戳。旧日志缺少分段耗时或 VT 统计时显示 N/A。主综合、增量 Hold 分别计时，compile 总耗时还包含读 DDC、报告和导出，不含 RTL 读取阶段。内存采用 DC 会话统计，未测系统峰值。
- **统计口径**。最差 slack 取 setup/hold 明细，TNS 和违规路径数取 report_qor，TNS 以负值表示。电气违规按报告主条目计数，排除同一网络下的 PIN 明细。单元面积不含布线。VT 在 PUF 替换后按当前库的 `_12TH40`、`_12TR40`、`_12TL40` 后缀统计，占比只计算匹配的叶实例。功耗未导入实测活动率，仅供同条件对照。
- **时序和覆盖**。在 `rpts/` 查看 `setup.rpt`、`hold.rpt`、`clock_final.rpt`、`check_timing_final.rpt` 和 `<顶层>.constraint.rpt`。前两份保留五位小数。核实未约束端点、环路断弧和电气违规，区分面积、功耗零目标与真实设计限制。
- **面积和门控**。查看 `qor.rpt`、`area_hierarchy.rpt`、`clock_gating.rpt` 和 `<顶层>.power.rpt`。功耗比较应使用一致的活动率和库条件。
- **交付物**。编译阶段先从未映射 SVF 复制出新的最终 SVF，再追加本轮优化记录。`outputs/` 生成同一顶层的 `.v`、`.ddc`、`.sdc`、`.svf` 和 `_post_dc.sdf`。Formality 使用最终 SVF 和对应网表。ICC2 默认读取同目录的网表与 SDC。

> [!WARNING]
#### 清理 DC 产物

[clean.sh](00_dc/clean.sh) 定位到脚本目录，和 `run_dc.sh` 共用 `WORK/.dc.lock`。每次实际迁移都在项目 `tmp/dc_clean.XXXXXXXX/` 下保留原相对路径。该目录随时可能被清空。确认下游 FM、ICC2 不再读取这些文件后再迁移。

```bash
# 在 00_dc/ 下执行
./clean.sh --dry-run       # 预览常规清理
./clean.sh                 # 迁移编译产物，保留读取缓存
./clean.sh all --dry-run   # 预览完整清理
./clean.sh all             # 同时迁移读取产物和库缓存
```

- 常规清理迁移 `outputs/` 下的网表、映射结果、检查点、约束与延迟文件，`rpts/*.rpt`、compile 日志和摘要、compile.start、default.svf、command.log、filenames.log。保留 `*_unmapped.ddc`、`*_unmapped.svf`、read 日志和摘要、WORK 读取缓存及 alib 库缓存。缓存有效时可接着运行 `./run_dc.sh compile`。
- 完整清理额外迁移未映射 DDC/SVF、read 日志和摘要、WORK 内容（保留锁和空的 .cache 目录）及 `alib-数字` 目录。下次用 `./run_dc.sh all` 或 `auto` 重新读取。两种模式均保留日志提取脚本和设计输入。
- 工具仅识别约定的产物路径。单独执行 read 不会清除旧网表。手动启动的 EDA 进程未必持有入口锁，操作前仍需检查。

#### SS / FF 库配对与复核

DC 统一使用 SS 标准单元库做逻辑映射，SRAM 和 IO 使用 SS 链接视图。FF 只通过 `set_min_library` 配对用于最小延迟分析，不列入映射候选。所有手工选单元和替换操作都必须限定到 SS 库并验证唯一匹配，禁止用跨角通配符选取替换目标。

编译时在读入 DDC 前用 `set_min_library` 配对 10 组库。标准单元沿用 basic 模型，三种 VT 和 PAD 的最大延迟角为 SS 0.99 V、125 °C，最小延迟角为 FF 1.21 V、−40 °C。六份 SRAM 采用原 SS 0.90 V 和项目 PT 快角对应的 FF 1.21 V。当前网表没有这些 SRAM 实例，改用宏前须按供电规格重新选择角点。库放在 `00_dc/data/lib/`，不提交 Git。查看 `rpts/libraries.rpt` 及 setup、hold 报告的 Operating Conditions 确认生效。

回读原 SS 单角综合的网表，保留原约束时，SS 最差 Setup 为 +0.00026 ns，FF 最差 Hold 为 −0.20206 ns。本轮取消了低于 PAD 自身电容的全局上限。PBS4RN/PAD 自身电容为 3.824 pF，库最小总负载为 9.824 pF。外加 6 pF 和输入转换时间 0.5 ns 均为教学假设，无实测板级数据。

8 核重新综合耗时 78 分 44 秒（读取 18 分 18 秒，编译及导出 60 分 26 秒）。替换 55 个 PUF 寄存器后，SS 最差 Setup 为 +0.00011 ns（reg2out），FF 最差 Hold 为 −0.06793 ns（cpu_clk）。约束报告仍有 196 条 Hold、71 条最小电容违规及面积、漏电两项零目标违规。检查点和最终 DDC 均已回读链接，515 个时钟、0 个未映射单元，单元引用中未发现 FF 库。未做 Formality 等价验证或布线后签核。

完成映射和可选 Hold 修复后，DC 在手工换单元前保存 `outputs/<顶层>_post_compile.ddc` 和同名 `.svf`。这对文件用于后处理故障排查。交付时使用最终网表和最终 SVF。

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

#### UART / USART 约束（上述基准之后更新）

保留软件配置的 Normal、IrDA、T=0 和 T=1 模式。两个双向端口只有到接收同步器第一级数据脚的路径设为 false path，级间照常检查。当前 UART_RX 输入只到第一级，因此有意保留缺少输入延迟的 TIM-216。换 RTL 后需重新检查扇出。

UART_TX 还有直接采样错误状态的路径，暂用相对 sys_clk 的 0 ns 输入延迟检查。两端口输出延迟按 max 10 ns、min 0 ns 估算。以上为教学假设，需结合对端响应窗口核实直接采样的安全性，不能据此认定协议时序通过。

在独立 DC 分析会话加载设计和约束后，可调用 `uart_sclk_scenario 2 0`，参数为稳定的 fi_di_reg（2 至 255）及 mode_reg[3]（0 或 1）。假设 T=0 或 T=1 已启用时钟，周期为 (fi_di_reg + 1) × 20 ns，最快 60 ns。时钟定义在 UART_RX 的 PAD 数据输入脚。切换场景前执行 `remove_clock [get_clocks uart_sclk]`。默认综合不固定分频或极性，导出 SDC 不含这个可选时钟。

#### 双角增量 Hold 对照实验

本机 i5-13500HX，HT 关闭，DC X-2025.06-SP4。使用更新后的 UART 约束、SS 映射、FF 最小延迟分析。共享一次 RTL 展开（18 分 59 秒），校验两份 unmapped DDC/SVF 内容一致，在独立工作目录并发执行 compile，每组上限 8 核。两组主综合分别用时 51 分 52 秒和 51 分 55 秒。资源竞争会影响计时，未测同条件串行加速比。

| 指标 | A 增量修复开启 | B 关闭 |
|---|---:|---:|
| compile 阶段 | 74 分 46 秒 | 57 分 02 秒 |
| Setup 最差 slack (ns) | +0.00004 | +0.00028 |
| Hold 最差 slack / TNS (ns) | -0.06793 / -1.09 | -0.22803 / -1337.97 |
| Hold 违规路径 | 190 | 14077 |
| 最小脉宽违规 | 0 | 108 |
| 单元面积 | 2163021.24 | 2139211.47 |
| 动态功耗估值 (mW) | 37.6355 | 36.5659 |
| 漏电估值 (µW) | 163.9902 | 106.9277 |
| LVT 实例数 | 4512 | 786 |

保留 A 为默认，增量修复耗时 18 分 17 秒。两组未约束端点均为 0，仍有 256 个环振时序环路、125 条最大转换时间、1 条最大电容和 71 条最小电容违规。两组最大电容违规均位于 dcache/n57120。比较时按网络去除 PIN 明细，PUF 最小脉宽单列。B 仅用于实验。复用缓存时注意清单路径的相对与绝对写法必须一致。

#### 门控与多阈值单元复核（3.5、3.6）

上表 A、B 都使用旧高扇出参数 60 / 0.01 pF，字母仅表示 Hold 修复开关。两组均开启门控，不能从这组对照推算门控本身节省的功耗。

- 两份网表各有 12,883 个 `CLKLANQV0_12TH40`。DC 报告门控寄存器 218,603 / 224,801（97.24%）。报告提示未识别原有门控（PWR-947），此处按工具插入的门控统计。
- 仅统计数据阵列 mem_reg 的门控实例，DCache 有 8,192 个，ICache 有 2,048 个，共占全芯片门控的 79.5%。展开日志指向 `rtl/ip/ram_wrap/cache_sram.v`。两边均有 8 个 256×32 位 bank，DCache 支持按字节写，ICache 四个写使能相同。保留当前寄存器实现时，不宜单为减少门控数量而提高全局门控位宽门槛。
- A / B 的 HVT、RVT、LVT 实例数分别为 476803 / 470421、1522 / 1268、4512 / 786。LVT 净增 3726 个，其中 `BUFV2RD_12TL40` 从 0 增至 3317 个。HVT 延迟单元 `DEL4V0_12TH40` 从 0 增至 4804 个。实例数不能直接换算为漏电贡献。
- A 比 B 的漏电估值高 57.06 µW，其中组合逻辑增加 55.35 µW。A 的 clock_network 组占总功耗 59.84%，含寄存器时钟脚内部功耗。报告提示部分时序单元输出未标注活动率（PWR-415），此数据仅用于同条件估算，不能当作 CTS 后的时钟树功耗。

#### 高扇出模型与 Hold 缓冲器对照（3.7～3.9）

旧 A 网表固定不变时，阈值 1000（仍用 0.01 pF）和 0 均使 dcache/n57120 使用库引脚负载，125 条最大转换和 1 条最大电容违规消失。该网只有 127 个负载，不能据此判断更高扇出网络的模型精度。

2026-12-25 重新展开 RTL（1477 秒），两组共享经比对的 unmapped DDC/SVF，各 8 核并行。均使用 1000 / 0.0015 pF，SS 映射、FF 最小延迟、门控和增量 Hold。仅对照组在主综合结束后对 SS LVT 库的 BUFV2RD_12TL40 设置 set_dont_use。下表与上轮关闭 Hold 的 B 组分开。

| 指标 | 本轮正式组 | 本轮禁用单一缓冲器 |
|---|---:|---:|
| 主综合 / Hold / compile 总秒数 | 3990 / 3610 / 7929 | 3989 / 3797 / 8075 |
| Setup 最差 slack (ns) | +0.00053 | +0.00076 |
| Hold 最差 slack / TNS (ns) | -0.14658 / -14.04 | -0.14658 / -14.05 |
| CPU / SYS Hold 违规路径 | 129 / 172 | 112 / 171 |
| 总单元面积 | 2159053.90 | 2159186.05 |
| 动态功耗估值 (mW) | 37.5135 | 37.5364 |
| 漏电估值 (µW) | 184.1188 | 186.4329 |
| LVT 总数 | 4433 | 6070 |
| LVT BUFV2RD / BUFV1RD | 3227 / 0 | 0 / 4851 |

两份最终 DDC 分别回读并 link，均有 515 个时钟、0 个未映射单元、0 个未约束端点。复核最差 slack 和违规数一致。仍需关注 256 个时序环路及 UART_RX 的 TIM-216。两组均无最大电容和最小脉宽违规，最小电容违规 71 条，最大转换违规 126 条。重映射后最差转换超限 0.12461 ns，分布已超出 DCache。最差 Hold 位于 sys_clk 的 integrity_checker 写地址寄存器到 u_tag_store 缓存寄存器。

保留正式组设置，暂不加入缓冲器禁用规则。限制单一型号后漏电估值上升约 1.26%，最差 Hold 未改善。新模型相比旧 A 的最大转换超限减轻，但 Hold 与漏电退步。两轮运行耗时受资源竞争影响。后续结合布局寄生和真实活动率复核，不能据此宣称时序收敛或功耗达标。

### 2. 综合后形式等价验证（Formality）

运行前确认最终网表与 SVF 来自同一轮成功综合，RTL 和清单与展开时一致。使用 `01_fm_post_dc/data/lib` 的 TT 逻辑视图。入口依赖 Bash、flock、Python 3 和已授权的 fm_shell。预检只需 Bash、基础命令和 tclsh，检查清单、包含目录、库文件、网表和 SVF 的存在性。

```bash
cd 01_fm_post_dc
./run_fm.sh --check
./run_fm.sh
```

可通过 `TOP_MODULE`、`rtlDir`、`DC_OUTPUTS` 指定顶层、RTL 工程和成套输出目录，路径相对于阶段目录。旧 FM 工作目录与日志移到 `../tmp/fm.*`。查看 `log/fm.log` 和 `log/fm_err_war.log`，核对 SVF guidance、未匹配点、失败点和中止点。仅有工具退出码 0 不足以通过。入口同时要求 verify 成功标记和无错误日志。

#### 第四轮全芯片交接验证

本机 DC X-2025.06-SP4，虚拟机 Formality U-2022.12-SP1，顶层 `soc_pad_wrapper`。保留第三轮正式输出，从配套的 post_compile DDC 和 SVF 回放换单元、报告和导出，未重跑全量综合。回放替换 24 个 PUF 寄存器。Verilog 和 SDF 除日期外逐字节一致，SDC 的 4,833 条命令及出现次数相同，顺序有变化，不能仅凭此断定约束生效情况完全相同。

| 输入 | 等价比较 | FM 日志 | 入口结果 |
|---|---|---|---|
| 第三轮原始网表和 SVF | 224,987 通过，0 失败 | 3 错误，14 警告 | 失败 |
| 第四轮回放网表和 SVF | 224,987 通过，0 失败 | 0 错误，14 警告 | 通过，4,093 秒 |

原始 SVF 在写网表时记录的 `guide_file_info` 触发 CMD-007。现于最后一次 change_names 后、写出网表前关闭 SVF。若仍用第三轮输出，原错误会重现。跨目录验证请用 `DC_OUTPUTS` 指向配对的回放产物。

回放版有 12,883 条门控实例 hier_map 和 1 条 ununiquify 被拒绝。两组均有 290 个 RTL DFF 和 12,883 个实现侧门控锁存器未直接匹配。等价结论限于 synopsys_auto_setup 的处理规则，包括反向门控处理、未驱动信号按综合处理及不直接验证未驱动输出。检查 FM-140 的 DesignWare 路径、库电源模型，以及 FMR_ELAB-147 提示的 `div.v:82`、`btb.v:191`、`secure_boot_checker.v:116` 三处数组下标风险。等价通过不能排除 RTL 仿真差异。

### 3. ICC2 物理实现（PR）

`02_pr/scripts/` 的编号脚本表示正常依赖顺序：

```text
01_import_netlist.tcl   导入网表、链接并保存初始 NDM 数据库
02_floorplan.tcl        布局规划（Floorplan）
03_power_routing.tcl    电源网络（Power Routing）
04_place_opt.tcl        布局优化（Placement Optimization）
05_cts.tcl              时钟树综合（Clock Tree Synthesis，CTS）
06_cts_opt.tcl          CTS 后优化
07_route.tcl            布线（Routing）
08_route_opt.tcl        布线后优化（Route Optimization）
09_chipfinish.tcl       Chip Finish 与交付物输出
```

在 `02_pr/` 下运行 [prepare_sdc.py](02_pr/scripts/prepare_sdc.py) 预处理约束。默认注释顶层的 `set_max_area`、`set_max_fanout`、`set_case_analysis` 和 `set_ideal_network`，保留时钟定义及 `set_false_path`。有 DFT 扫描或其他模式选择时，先用 `--keep-case-analysis` 保留模式常量再分场景核对。若需沿用理想网络，追加 `--keep-ideal-network` 并确认后续解除约束的阶段。当前默认加载 `data/<设计名>.pr.sdc`。若同名副本内容不同，脚本会拒绝覆盖。先核实上轮文件并移至项目 `tmp/` 的独立目录，或用 `-o` 指定新文件并设置 `PR_SDC`。

```bash
python3 scripts/prepare_sdc.py --dry-run  # 预览，不写文件
python3 scripts/prepare_sdc.py --write    # 生成 data/soc_pad_wrapper.pr.sdc
```

[共享配置](02_pr/scripts/00_common_design_settings.tcl) 默认从 `../00_dc/outputs` 读取逻辑网表。更换 `DC_OUTPUTS` 后要从同一轮产物重新生成 PR 副本，并核对日志中 `PR SDC` 的实际路径。第 01 步检查工艺、RC、网表、SDC 与 NDM 路径，遇到已有目标库会停止。若技术文件为 CRLF，读取时在项目 tmp 下生成 LF 副本，保留原文件。没有 SRAM 电源脚时打印提示，预期有宏时需核对映射。第 02 步起通过场景脚本加载 SDC，导入网表成功不代表 SDC 已生效。检查理想网络、复位、时钟和场景设置后再推进。

#### 功能模式与双角约束

- 每个编号阶段先加载公共配置，在打开 Block 后执行一次 `initialization_settings.tcl`。场景脚本不再重复设置天线规则、过孔映射和 PG 连接。当前布线层范围为 M2 至 M7，保留 M1 引脚接入设置。
- 02 至 05 使用 `func_ss0p99v125c_cmax` 做 Setup。06 至 08 再加载 `func_ff1p21vm40c_cmin` 做 Hold。09 继承 08 的数据库。这里只覆盖一套功能模式及两个分析角，未覆盖扫描模式或全部签核角。
- `scenario_setup.tcl` 重建场景并加载完整 PR SDC。两个角共用 `func` 下的时钟和路径例外。`scenario_hold.tcl` 从 SS 场景导出可复用的约束到项目 `tmp/`，排除时钟定义、路径组、例外和 PVT 等，再为 FF 设置独立电压、温度和 CMIN。若各角的 IO 预算、时钟裕量或降额不同，改用专用约束并逐角复查。
- ICC2 T-2022.03 回读导入库副本时，旧版重复加载 SDC 产生 257 条 UIC-034。改后两角各 515 个时钟，参考、系统和 CPU 周期为 10、20、30 ns。回写对比时须检查时钟、IO 延迟、负载和降额，特别是 `write_sdc` 会提示跳过乘法降额。当前 0.95/1.05 的 early/late 设置已在两角回写中核对。
- 保留层次引脚 UIC-018 供复查。256 个 PUF 环路在时序分析中被断弧。外部 reset 的 false path 覆盖系统复位同步器 2 个及分频器 4 个异步复位端点，分频器直接异步释放的风险须与 RTL 设计者确认。布局前使用零互连延迟，不能作为收敛或签核依据。
- 本轮导入库中，50 MHz 分频寄存器 Q 同时驱动时钟网络和取反反馈。SS 场景报告扇出 1723、负载 1000 pF，反馈 Slack 为 −5159.43 ns。只在副本中对两个分频器 Q 施加 `set_ideal_network -no_propagate` 后，50 MHz 反馈 Slack 为 +8.37 ns。该对照仅定位负载敏感性。正式 SDC 保持默认注释策略，布局优化前检查高扇出模型，CTS 后用实际时钟树复核反馈路径。

#### PR 的状态门控与迭代

不能从 `01` 到 `09` 一次性无脑运行。先建立初始数据库：

```bash
cd 02_pr
PR_CHECK_ONLY=1 tclsh scripts/01_import_netlist.tcl
icc2_shell -f scripts/01_import_netlist.tcl
```

#### 02 Floorplan

确认 01 检查点和 PR SDC 对应同一轮输入。检查 [PAD 顺序](02_pr/scripts/pad.tcl)、[宏布局](doc/macro_placement.md) 和 [电源 PAD 假设](doc/power_pad_estimation.md)，再在 `02_pr/` 下执行 `icc2_shell -f scripts/02_floorplan.tcl`。脚本检测到已有 02 库时停止，重跑前先保留所需结果并移走上轮库。

当前 `soc_pad_wrapper` 使用 1596 × 1596 µm Core、2208 × 2208 µm Die。122 个信号 PAD 与 48 个供电及地 PAD 按四边排列。脚本以 Die 的实际边界生成 guide，并检查 42 µm 间距下的容纳能力。用于旧 FFT 设计的宏坐标和阻塞区默认停用。新设计有宏时先复查清单与坐标，切勿直接启用旧方案。

检查日志中的 IO 报告路径、生成时钟主时钟关联、面积、Tap 和边界单元数量。核对 `check_io_placement` 四项结果，回读保存的库检查位置和时钟。通过这些检查后仍要在后续阶段验证电源连通性、拥塞、器件摆放合法性与时序。

#### 03 电源布线

在 `02_pr/` 下执行 `icc2_shell -f scripts/03_power_routing.tcl`。已有 03 库或 `rpts/power_routing/` 时脚本停止。重跑前同时移走这两项，保留 02 库。

当前 `soc_pad_wrapper` 采用 V5-A。4 个 PVDD1RN 从 M2 至 M5 引出，4 个 PVSS1RN 从 M2 和 M3 引出，每层 4 根 4.5 µm 短线，中心距 5 µm。短线在 PAD 外汇流，左右通过 TM1、上下通过 TM2 的 9 µm 主干接同名 Core Ring。IO 域独立供电。没有硬宏时跳过 SRAM 环和引脚连接。

先建 Mesh，再按实际条带中心选择空隙。换库、改环宽或改变 PAD 位置时，复核 LEF PORT、OBS、短线间距、同网过孔和厚金属间隙。左侧 `CORE_PVDD1RN_0` 的 1.68 µm 偏移只适用于当前布局，最窄端口边距约 0.12 µm。脚本检查每层引线数量，仍须检查非首选方向的走线、入口与汇流端的连接以及每层实际电流。详见[电源 PAD 指南](doc/power_pad_estimation.md)。

核查 `check_pg_missing_vias.rpt`、`check_pg_drc.rpt` 和 `check_pg_connectivity.rpt`。将 `pg_geometry.rpt` 与相同选项下的 02 几何检查逐项比较。用 `pg_networks.rpt` 区分主网和孤立支路，用 `pad_constants.rpt` 核查直接接 VDD/VSS 的信号输入。标准单元 PG 引脚留到摆放后复查。信号 PAD 的常量控制脚需核对 tie 单元，不能当作电源 PAD 直接拉线。

随后围绕 `02_floorplan.tcl` 与 `03_power_routing.tcl` 反复调整、运行和检查。迭代依据至少包括：利用率、宏单元、I/O/Pad、供电拓扑、层栈、IR drop、EM、拥塞与时序结果。每轮必须确认相关 NDM 数据库、日志、QoR 和检查报告；基础物理架构稳定后，才按实际需要逐阶段推进 Placement、CTS、Routing 和 Chip Finish。

#### 04 布局优化

在 `02_pr/` 执行 `icc2_shell -f scripts/04_place_opt.tcl`。输入为 03 库，已有 `nlib/soc_pad_wrapper_04_place_opt.nlib` 或 `rpts/place_opt/` 时停止。重跑前先移走这两项，保留 03。批处理可将 `PR_PLACE_WORK` 指向已创建的独立工作目录，脚本加载场景后再切换，报告仍写入正式目录。

本版开启自动密度控制，拥塞驱动填充后的整体利用率上限为 0.70。通过 `utilization_before.rpt` 与 `report_utilization.rpt` 对照。检查 `check_legality.rpt`、`check_mv_design.rpt`、重新全局试布线的 `report_congestion.rpt` 和 `check_pg_connectivity.rpt`。PG 检查包含全部标准单元引脚。对照 `pg_networks.rpt` 的主网单元数和未连接端口列表，逐实例查常量信号脚与真实供电脚，不能只看 floating 总数。门控合并后复核时钟、控制脚和约束覆盖。

04.1 已包含在 04 中，`04_tie_cells.tcl` 仅供主脚本调用。主布局完成后，单独放开 HVT 的 `PULL0_12TH40` 和 `PULL1_12TH40`，普通与扫描输入共用 `tie_fanout_limit`（默认 16）。固定 PAD 上剩余的 IE、OEN 按实例和电平分组，在同层次接入 Tie。增量合法化后恢复库单元限制，重连 PG，逐脚核对电平、扇出与 PAD 位置，再保存 04 库。主布局的 OPT-200 不能单独作为最终插入结论。

检查 `rpts/place_opt/tie_cells.rpt` 末行 PASS、PG 和合法性报告。当前版本实验基准为 2,065 个 Tie（含 122 个 IO 用 Tie）和 12,937 个负载，换设计时重新清点 VDD/VSS、输入脚名和 PAD 类型。逐脚核对不能代替布局布线后的 Formality 验证。

当前只启用 SS Setup。用 `report_qor.rpt`、`report_timing.full.rpt`、`constraints.rpt` 和 `check_timing.rpt` 分开核对分频器反馈、PUF 预分频器、普通数据路径及 IO。CTS 后复查分频器建树前负载。未启用 Hold 的报告不能用于判断保持时间收敛。

每个后续阶段依赖前一阶段的 NDM 数据库，不能从空会话跳过前序状态直接运行。多个阶段会删除同名目标 NDM 数据库并重建报告；`09_chipfinish.tcl` 会删除、重建 `02_pr/outputs/`，再写出压缩网表、DEF、GDS/OASIS、LEF 等交付物。

> [!WARNING]
> 当前 `09_chipfinish.tcl` 中 tech LEF 的输出变量需要结合实际产物检查；不要仅以脚本结束判断 `.tlef` 已正确生成。

`scripts/teacher/` 是替代/参考材料，不能在未核对设计假设、库和数据库格式的前提下与主编号阶段混用。

### 4. PR 后形式等价验证（Formality）

先确认 DC 网表与 ICC2 导入版本一致，且 Chip Finish 已成功导出本轮逻辑网表。两侧共用 `03_fm_post_pr/data/lib/` 的 10 份 TT 库。默认顶层为 `soc_pad_wrapper`，可在入口配置区或环境变量中指定 `TOP_MODULE`、`DC_OUTPUTS` 和 `PR_OUTPUTS`。

```bash
cd 03_fm_post_pr
./run_fm.sh --check   # Bash、tclsh、gzip，检查文件及压缩流，无需 FM
./run_fm.sh           # 还需 flock、Python 3 及带许可证的 fm_shell
```

参考侧读 `../00_dc/outputs/<顶层>.v`。实现侧只解压 `../02_pr/outputs/<顶层>.v.gz` 到本轮 `tmp/fm_post_pr.*/`，不使用 `.pg.v.gz`、LVS 网表或 RTL 到 DC 的 SVF。预检不验证库内容、顶层、网表版本或等价性。

正式运行前将上轮 FM 工作目录和指定日志移至本轮临时目录的 `previous/`。查看 `log/fm.log` 和 `log/fm_err_war.log`，核对链接、黑盒、未匹配、中止和失败比较点。入口要求工具和日志管道正常退出、日志无 Fatal/Error 且本轮出现独立的 `FM_VERIFY_PASS` 行。缺少逻辑模型时先查明原因，避免用自动黑盒掩盖问题。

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
