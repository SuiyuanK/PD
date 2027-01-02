# PD · 数字 ASIC 后端流程

我最初为自己的嵌赛项目写了这套 Tcl、Shell 和 Python 脚本，用它跑完了从 RTL 综合到版图验证的完整后端流程。

后来，我把这套流程用到了其他设计上。各个设计的交付要求不同，有的只需要用 DC 做综合，有的要一直做到 Calibre 版图验证。我按需调整了相应阶段的脚本，所以仓库里各阶段的配置可能对应不同的设计。复用时，请先核对顶层、工艺库、时钟和目录。

**GitHub 上维护的是后端流程脚本、配置示例和使用文档。** 复用时请自行准备设计源码、获授权的工艺库、EDA 工具和许可证。网表、报告、版图库、截图和交付包由各项目在本地生成并保存。下文的设计名、路径和实测数据用于说明脚本如何配置和验收。

[流程总览](#主线与-eco-反馈闭环) · [复用环境](#复用环境) · [DC](#综合与约束) · [FM](#两次形式验证) · [ICC2](#物理实现) · [提取与签核](#提取与签核) · [本地运行示例](#本地运行示例)

## 主线与 ECO 反馈闭环

```text
RTL
 │
 ├─ 00_dc              Design Compiler 综合 RTL，生成网表、SDC 和 SVF
 ├─ 01_fm_post_dc      Formality 等价验证（RTL ↔ 综合网表）
 ├─ 02_pr              ICC2 物理实现
 │   ├─ 01～03         导入网表 → Floorplan → Power Routing
 │   ├─ 04～06         Placement → CTS → 时钟树优化
 │   └─ 07～09         布线 → 布线优化 → Chip Finish
 │       └─ eco        复制验收通过的 09 版图库，保留原版供对照
 │
 ├─ 03_fm_post_pr      Formality 等价验证（综合网表 ↔ PR 后网表）
 ├─ 04_pt/starrc       StarRC 提取寄生参数，生成各角点 SPEF
 ├─ 04_pt/sta          PrimeTime 静态时序分析
 │   └─ Setup / Hold 违例 → eco 修复 → 重新提取寄生参数并复查 STA
 │
 ├─ 05_pv              Calibre 物理验证（DRC、天线、LVS）
 │   └─ 版图违例 → eco 修复 → 重新提取并复查 STA、PV
 │
 ├─ 06_power           RedHawk 电源完整性分析（IR Drop、EM）
 │   └─ 供电网络违例 → eco 修复 → 复查寄生参数、STA、PV 和电源完整性
 │
 └─ 07_signoff_check   辅助签核检查
```

先排查输入、约束和分析模型，确认需要改版图后再进入 `eco/`。**网表有变更时回到 `03_fm_post_pr` 重做等价验证，布线或金属填充有变更时回到 `04_pt/starrc` 重新提取**，再用同一版交付物复查受影响的阶段。具体操作见[后续交接](#后续交接)。

## 使用前准备

| 要运行的阶段 | 需要自行准备 | 运行后在本地生成 |
|---|---|---|
| DC 综合 | RTL、头文件、标准单元及所用 IP 的时序库，按项目修改约束 Tcl | 网表、DDC、SVF、SDF、SDC 和综合报告 |
| Formality | 对应版本的参考设计、实现网表、库和所需引导文件 | 等价验证日志与诊断摘要 |
| ICC2 | 同轮 DC 网表与 SDC、NDM 参考库、工艺文件、RC 模型和层映射 | 各阶段 NLIB、布局布线报告、DEF、GDS/OASIS 和分角 SDC |
| StarRC、PT、Calibre、RedHawk | 同版布局布线交付物，以及各工具所需的提取模型、规则、库视图和分析条件 | 寄生参数、时序、物理验证及电源分析结果 |

按交付要求选择阶段。例如只做综合时，从 [DC 入口](00_dc/run_dc.sh) 和 [库配置](00_dc/scripts/00_setup.tcl) 开始。若从中间阶段接入，先取得对应的上游文件。Git 不保存空目录，脚本引用的库目录、工作目录和输出目录可能需要自行创建。

## 本地运行示例

近期，我让 GPT-6.3 Astra 用我原先写的脚本，从 DC 综合到 ICC2 Chip Finish 重新跑了一遍流程。AI 根据各阶段的日志和报告，对这套脚本做了一轮整体优化，重点改进了 RTL 文件清单生成、时序约束、工艺库与角点配置、脚本模块划分以及各阶段的结果检查。

**目前进度（2027-01-02）**

新约束下的全芯片 DC 综合、综合后 Formality 验证和 ICC2 01～09 已完成。Formality 报告 `Verification SUCCEEDED`，224,987 个比较点通过。AI 已将本轮结果更新到本地 `02_pr/`，逐库打开了正式版 01～09，并确认参考库均从正式目录加载。

下表列出本轮最差时序裕量。DC 和 ICC2 的时序模型不同，08、09 取正式版图库独立回读结果。

| 阶段 | Setup（ps） | Hold（ps） | 验收记录 |
|---|---:|---:|---|
| DC 全芯片综合 | +0.030 | −1092.670 | 201 条 Hold 违规路径，未约束端点 0，256 个环路需按 PUF 实例核对 |
| 08 Route Opt | +2.074 | +0.039 | Setup、Hold 违规端点均为 0，电气违规网络 153 条 |
| 09 Chip Finish | +0.990 | +0.258 | Setup、Hold 违规端点均为 0，电气违规网络 283 条 |

- 设计采用 40 nm、`1P9M_2TM_ALPA2`，Die 为 2208 × 2208 µm，Core 为 1596 × 1596 µm。122 个信号 PAD、48 个电源及地 PAD。当前版本用寄存器实现片内存储，没有 SRAM 硬宏。
- AI 在 08 做了多轮布线优化和局部 ECO。09 最后将共用单元 `U18429` 从 HVT 换为同尺寸 LVT，消除了 `ext_ram_data[31:28]` 的 4 个 Setup 违规，未放宽约束。默认脚本不会自动重放这些针对具体实例的调整。
- 09 的布局合法性、ICC2 布线 DRC、天线、开路、短路及 PG 浮空检查均为 0。SS 最大电容违规 127 条、最大转换时间违规 37 条，FF 最小电容违规 120 条。扣除重复的 1 条网，共 283 条网待 PrimeTime 复核。
- AI 将建库流程合并为 [build_ndm.tcl](02_pr/data/lib/ndm/build_ndm.tcl)。新脚本在独立目录生成了 10 个 NDM，131 个时序视图的源 DB 名称和 PVT 参数与正式库一致。ICC2 链接当前网表后，SS、FF 两个场景的 `report_pvt` 均无不匹配。验证期间保留了原正式参考库。

**下一步**按[后续交接](#后续交接)复制 09 到独立 ECO 工作库，先做 PR 后 Formality，再用 StarRC 提取寄生参数并运行 PrimeTime。当前时序裕量很小，仍需签核复查。完整 Calibre DRC/LVS 还需匹配 9MT_2TM 的 IO GDS，本地只有 7MT_1TM 版本。

### 运行后查看本地结果

以下命令从仓库根目录读取本地结果。仅在对应阶段已完成且路径匹配时执行。更换设计时将示例中的 `soc_pad_wrapper` 替换为自己的顶层名。

```bash
cat 00_dc/rpts/qor_summary.rpt
grep -E 'Verification (SUCCEEDED|FAILED)|Passing compare points' 01_fm_post_dc/log/fm.log
cd 02_pr
python3 -B scripts/qor_summary.py --stage 08 09
# 本轮正式库复核报告单独保存，08 的常规汇总只读取主会话结果。
grep '^Design  ' logs/rebind/official/{08,09}.qor
ls -lh outputs/
```

在有 ICC2 许可证的环境中，从 `02_pr/` 启动 `icc2_shell`，再输入以下 Tcl。只读查看无需运行 09 脚本。

```tcl
open_lib nlib/soc_pad_wrapper_09_chipfinish.nlib
open_block soc_pad_wrapper -read
start_gui
```

| 09 基准文件（相对 `02_pr/`） | 用途 |
|---|---|
| `nlib/soc_pad_wrapper_09_chipfinish.nlib` | Chip Finish 保存的物理数据库，供 ECO 复制 |
| `outputs/soc_pad_wrapper.v.gz` | 逻辑网表，供 PR 后 FM 和 PT 使用 |
| `outputs/soc_pad_wrapper.pg.v.gz` | 含电源连接的网表，供物理验证准备 |
| `outputs/soc_pad_wrapper.def.gz` | 含 PAD 端子的完整布局布线数据 |
| `outputs/soc_pad_wrapper.gds.gz`、`outputs/soc_pad_wrapper.oasis` | 设计层级流文件，尚需合并真实库版图 |
| `outputs/soc_pad_wrapper.lef`、`outputs/soc_pad_wrapper.tlef` | 芯片抽象视图、技术 LEF |
| `rpts/chipfinish/{ss,ff}.sdc` | 与当前布线对应的分角约束 |
| `rpts/chipfinish/`、其下的 `readback/` | 主会话与独立回读报告。几何检查见主会话，时序优先看回读 |

## 后续交接

将同一轮验收通过的 09 版图库、网表、约束和版图作为交接基线。修改 RTL 或约束后，重新运行受影响的阶段，核对时钟覆盖、复位释放、时序、电气和布线检查。保留原版，在独立的 ECO 工作库中修复，避免混用不同版本的网表、约束和寄生。

| 顺序 | 目录 | 开始前检查与完成条件 |
|---|---|---|
| 1 | [eco](eco/) | 用 ICC2 `copy_lib` 将正式 09 复制到 `eco/nlib/soc_pad_wrapper_09_chipfinish.nlib`。先检查目标不存在，复制后在新会话核对顶层、参考库、场景、时钟和 QoR |
| 2 | [03_fm_post_pr](03_fm_post_pr/) | 比较原 DC 网表与 09 逻辑网表，检查黑盒、未匹配点、错误和 verify 结论 |
| 3 | [04_pt](04_pt/) | 用 09 DEF 重新提取，先核对 SS/CMAX 与 FF/CMIN，再扩展到已确认的模式与角点 |
| 4 | [05_pv](05_pv/) | 先核对 IO 库金属栈。取得兼容视图后再正式合并、验证 DRC、天线、LVS 和金属填充 |
| 5 | [06_power](06_power/) | 重新核对模型、供电点和活动率，分别检查静态 IR、动态 IR 与 EM。缺少的输入单列 |
| 6 | [07_signoff_check](07_signoff_check/) | 在已加载的设计上选择性检查。逐条辨别查询和修改命令 |

**接收库与执行修复分开。** [ECO 公共配置](eco/scripts/00_common_design_settings.tcl) 仍指向 `image_icb`。[旧 ECO 入口](eco/scripts/09_chipfinish.tcl) 会直接打开库、删除填充、加载 `fix_ecotiming.tcl` 并重建输出。不要用它复制数据库。先迁移顶层、工艺、库、路径及场景，再审查每条修复命令。

下游发现问题后，先判断是输入、约束、模型还是物理实现引起。需要改版图时回到 ECO 副本，保留父版本和变更清单。修复后重新合法化、布线、填充和连接电源，导出同一版本的全套文件。网表有变化时重做 FM，布线或填充有变化时重新提取，再复验 STA 和受影响的 PV、功耗项目。旧 SPEF 不能用于新布局。

## 复用环境

- 使用 Linux、Bash、Python 3、Tcl 及有许可证的 EDA 工具。`prepare_sdc.py` 还使用 Python 的 tkinter/Tcl 接口。Synopsys Tcl 除显式预检模式外应由对应工具解释。
- 本次用过 DC X-2025.06-SP4、Formality U-2022.12-SP1、ICC2 T-2022.03。跨版本时以本机帮助、日志和回读为准。作者的 CentOS 虚拟机是个人配置，其他使用者自行准备环境。详见 [EDA 虚拟机运行规则](doc/EDA虚拟机运行规则.md)。
- 从所属阶段目录执行。以下命令块分别标明起点，不能把所有步骤拼成一个批处理。运行前核对脚本里的 `source`、绝对路径、共享盘、工具环境、许可证和可用空间。
- 新设计先确认 RTL 清单、顶层、宏、时钟、复位、IO 模式及负载。再对齐标准单元、IO、SRAM 的 Liberty/DB、NDM、LEF、GDS、工艺层栈及 RC 文件。相同单元名不足以证明不同视图兼容。
- 保存有价值的基线后再清理。临时实验放根目录 `tmp/` 的独立子目录。运行中不要修改正在加载的 Tcl 及其依赖。换项目时全仓查旧设计名，尤其是 `image_icb`、`/mnt/hgfs/Em` 和旧阶段号。

## 综合与约束

### 先检查清单

在 `00_dc/` 下，示例 RTL 根目录为 `../../LZR_ASIC`，指向仓库外的设计工程，使用前修改 `rtlDir` 和下方命令中的路径。清单路径相对 RTL 根目录。生成器会扫描目录，人工维护的排除项和文件顺序要先复核。

```bash
python3 -B scripts/rtl_filelist.py --root ../../LZR_ASIC --check
# 确认增删符合设计意图后才执行
python3 -B scripts/rtl_filelist.py --root ../../LZR_ASIC --write
```

`rtl_verilog.list` 和 `rtl_sverilog.list` 列源文件，`rtl_include.list` 提供头文件搜索目录。入口自动跳过没有有效内容的语言清单。检查漏收的 IP、误收的测试平台、同名模块、宏定义及包依赖。不要靠追加一串旧 IP 路径掩盖清单问题。

### 配置、运行和恢复

[run_dc.sh](00_dc/run_dc.sh) 顶部配置 RTL 根目录、顶层、8 核上限、Ultra、时钟门控、面积、功耗和 Hold 修复。阶段由 [dc.tcl](00_dc/scripts/dc.tcl) 调度。

| 脚本 | 主要职责 |
|---|---|
| [00_setup](00_dc/scripts/00_setup.tcl) | 指定 SS 标准单元映射库，SRAM、IO 使用 SS 链接视图 |
| [01_read_rtl](00_dc/scripts/01_read_rtl.tcl) | 读入、展开、链接，生成配套的未映射 DDC 和 SVF |
| [02_compile](00_dc/scripts/02_compile.tcl) | FF 仅通过 `set_min_library` 配对，加载约束、综合及增量 Hold 修复，保存 post_compile 检查点 |
| [03_reports](00_dc/scripts/03_reports.tcl) | 输出时序、功耗、面积、门控及多阈值统计 |
| [04_export](00_dc/scripts/04_export.tcl) | 名称转换、结束 SVF 记录、检查和导出 |

在 `00_dc/` 选一种运行方式。首次运行或换设计时选 `all`。

```bash
./run_dc.sh all       # 重新读 RTL 并综合
./run_dc.sh read      # 只展开和链接
./run_dc.sh compile   # 要求读取缓存有效
./run_dc.sh auto      # 默认。缓存失效时自动重新读取
```

[clean.sh](00_dc/clean.sh) 先用 `./clean.sh --dry-run` 预览。确认没有在跑的 DC 和下游使用者，再按需执行。常规清理保留读取缓存，`./clean.sh all` 还会移走 WORK、读取结果和相关缓存。移至 `tmp/` 的文件可能被清空。复用时保留同轮 unmapped DDC/SVF、`WORK/.rtl_ready` 和 `WORK/.cache/read.start`。不确定 RTL 或库是否变化时全量读取。

检查 `logs/read.log`、`logs/compile.log`、自动提取的 `*_err_war.log` 和 `rpts/qor_summary.rpt`。中断时可执行 `python3 -B logs/extract_error_warning.py logs/compile.log`。导出阶段失败时先检查成对的 `*_post_compile.ddc` 和 `*_post_compile.svf`，在独立会话恢复后处理，记录实际回放范围。

### 本设计的约束依据

[顶层约束](00_dc/data/soc_pad_wrapper.tcl) 和 [PUF 后处理](00_dc/data/soc_pad_wrapper_post.tcl) 随设计调整。`data/ref/` 只保留旧项目参考。

- 无 PLL 版本的输入为 100 MHz。系统二分频到 50 MHz，CPU 三分频到约 33.33 MHz，高电平 10 ns。CPU 和系统同源，每 60 ns 有重合上升沿。保留 AXI FIFO、UART 中断和 TEE 路径检查。
- 保留五级环振结构。256 个 RO 的 0.52 ns 周期属于分析假设，不能当成实测频率。核对每个环路与实例、分频及采样关系。手工换单元限定 SS 库并要求唯一匹配。
- 新约束在 DC 就将系统和 CPU 生成时钟分别定义在分频器 `clk_50m_reg/Q`、`clk_33m_reg/Q`。核对展开和映射后 Q 脚、主时钟、波形以及 CTS 后首级延迟。数据输入端口保留 10 个库 fanout load 的限制，排除 clk 和 reset。
- 外部 reset 高有效，直接复位分频器和系统同步器。取消该端口的常量、全局假路径、理想网及网络保护，打开 DC 的 `enable_recovery_removal_arcs`。暂用相对 ref_clk 的 0 ns 输入延迟检查释放边沿，查看 `00_dc/rpts/reset_release_{max,min}.rpt` 中的 recovery/removal，另查同步器输出。空报告或单一相位下通过都不能证明异步释放安全。
- DC 外部负载 6 pF、数据输入转换 0.5 ns 是缺少板级规格时的假设。DC 与 PR 布线阶段均设置 clk 0.30 ns、reset 0.50 ns。不得通过微调负载消除报表上的违规。
- UART 支持软件选择 Normal、IrDA、T=0、T=1。只切到第一级同步器，级间仍分析。UART_RX 的 TIM-216 需结合扇出复查。UART_TX 还有直接采样路径，暂按相对 sys_clk 的 0 ns 输入延迟检查，两个端口输出预算 0～10 ns。可选 USART 稳态场景见 `uart_sclk_scenario`，默认不固定工作模式。
- 高扇出估算使用阈值 1000 和 0.0015 pF。旧设置 60 和 0.01 pF 曾把一个 127 负载的 DCache 网络估到约 0.61 pF，按库引脚计算约 0.083 pF。这个案例不能校准所有网络。`set_max_fanout` 另按库定义的 fanout load 检查。

### 为什么默认 8 核

本机 i5-13500HX 在相同报告项下的历史对照如下。每组只测一次，记录的是编译及导出耗时。并行上限不代表所有阶段能占满核心。

| 超线程 | DC 上限 | 耗时 |
|---|---:|---:|
| 关闭 | 8 | 52 分 51 秒 |
| 开启 | 8 | 57 分 13 秒 |
| 开启 | 16 | 62 分 55 秒 |

保留 [Intel 规格更新 RPL081，第 42 页](https://cdrdv2-public.intel.com/740518/740518_033.pdf#page=42) 作为本机超线程勘误参考。本次没有证据表明该勘误导致耗时差异。换机器后固定输入、机器状态和报告项再测。

## 两次形式验证

分别在对应阶段目录先运行 `./run_fm.sh --check`，核对输入版本，再运行 `./run_fm.sh`。检查 `log/fm.log` 和错误警告摘要。确认顶层、库、黑盒、未匹配点、被拒绝的引导项、验证范围和最终结论。

| 入口 | 参考侧 | 实现侧 |
|---|---|---|
| [01_fm_post_dc](01_fm_post_dc/run_fm.sh) | 与 DC 共用清单和头文件目录的 RTL | 同轮 DC 网表，配套 SVF 用于引导 |
| [03_fm_post_pr](03_fm_post_pr/run_fm.sh) | PR 导入时使用的 DC 网表 | `02_pr/outputs/soc_pad_wrapper.v.gz` |

DC 2025 写网表时记录的 `guide_file_info` 曾让 FM 2022 报 3 条 CMD-007，即使比较点已通过。现在在最后一次 `change_names` 后、写出网表前执行 `set_svf -off`。同一检查点回放后错误归零，仍需核对门控引导、未驱动输出和自动设置的影响。不要拼接不同时期的 SVF。

## 物理实现

### 从 DC 接入

[公共配置](02_pr/scripts/00_common_design_settings.tcl) 集中定义顶层、工艺、参考库、RC、SDC 与 Hold 起点。[初始化脚本](02_pr/scripts/initialization_settings.tcl) 包含层方向和从 ICC 迁移的天线规则。迁移工艺时按新库复核层名、方向、过孔与天线规则。

在 `02_pr/` 下先预览。确认模式和例外后再写 PR 副本，保留原始 DC SDC。

```bash
python3 -B scripts/prepare_sdc.py --dry-run
python3 -B scripts/prepare_sdc.py --write
PR_CHECK_ONLY=1 tclsh scripts/01_import_netlist.tcl
```

- [prepare_sdc.py](02_pr/scripts/prepare_sdc.py) 默认注释 `set_max_area`、`set_max_fanout`、`set_case_analysis`、`set_ideal_network`。涉及扫描测试、DFT 或模式选择时先用 `--keep-case-analysis` 逐条复核。建树前需保留理想网络时选 `--keep-ideal-network` 并明确解除时机。逐项检查原有 false path。
- 本设计检查两路分频时钟的 Q 脚定义，遇到旧版层级输出时迁移到对应 Q 脚，保留 `-edges {1 3 7}` 和 0.30 ns 不确定度。只对 RO、ro_div4 到 sys_clk 的 0～10 ns 预算加入 `-ignore_clock_latency`。反向路径另查。预算不能证明异步采样安全。
- 导入前核实 `data/soc_pad_wrapper.pr.sdc` 与本次 DC 对应。`PR_SDC` 可显式指定副本。预检只查输入和可读性，正式导入后仍要检查链接、单位、库与时钟。

### 分阶段运行

每行都是一个独立阶段。先在 `02_pr/` 用 `icc2_shell -f scripts/01_import_netlist.tcl` 导入，之后逐行替换脚本名，在新会话中运行。检查上一阶段的库和报告后再继续。已有目标时先确认使用者并成套归档。不要把表格拼成自动循环。

| 脚本 | 主要检查 |
|---|---|
| [01_import_netlist](02_pr/scripts/01_import_netlist.tcl) | DC 网表、技术文件、NDM 参考库、TluPlus、顶层和链接 |
| [02_floorplan](02_pr/scripts/02_floorplan.tcl) | Die / Core 边界、PAD 顺序、四角、间隙、供电分布和实际宏清单 |
| [03_power_routing](02_pr/scripts/03_power_routing.tcl) | Ring、Mesh、PAD 引线、缺失过孔、PG DRC、各电源网连通性 |
| [04_place_opt](02_pr/scripts/04_place_opt.tcl) | 合法性、拥塞、Tie 扇出、固定 PAD、分频器反馈和 PUF 路径 |
| [05_cts](02_pr/scripts/05_cts.tcl) | 树根、分频支路、门控 CK、时钟归属、插入延迟和偏斜 |
| [06_cts_opt](02_pr/scripts/06_cts_opt.tcl) | SS Setup、FF Hold、Tie 重分组、PG 和全时钟路径 |
| [07_route](02_pr/scripts/07_route.tcl) | 信号走线、天线、开短路、布线后 IO、SI 和电气限制 |
| [08_route_opt](02_pr/scripts/08_route_opt.tcl) | 场景状态、优化收益、时序和电气回退、时钟延迟、分角 SDC |
| [09_chipfinish](02_pr/scripts/09_chipfinish.tcl) | Decap、Filler、PG、最终 DEF / 网表 / 流文件和抽象视图 |

### Floorplan、供电与 Placement

- [PAD 脚本](02_pr/scripts/pad.tcl) 保留人工顺序。切换设计先读 [宏单元摆放指南](doc/macro_placement.md) 和 [电源 PAD 数量估算及摆放](doc/power_pad_estimation.md)。有宏时重新核对坐标、朝向、引脚通道和阻塞区。旧 FFT 坐标不适用于当前设计。
- 当前 V5-A 方案有 4 个 PVDD1RN 和 4 个 PVSS1RN。前者从 M2～M5 引出，后者从 M2、M3 引出。每层 4 根 4.5 µm 短线，中心距 5 µm，汇流后左右用 TM1、上下用 TM2 的 9 µm 主干接 Core Ring。IO 域独立供电。先建 Mesh 再按实际空隙落线。左侧 1.68 µm 偏移只适用于这一版 PAD。检查 PORT、OBS、同网过孔和电流分配。
- [Tie 脚本](02_pr/scripts/04_tie_cells.tcl) 用 HVT PULL0/PULL1 驱动常量，限制扇出 16。FILLTIE 是 Tap Cell，用于井和衬底连接。不要用 `*TIE*` 选择常量驱动。后续允许内部重新分组，保留 04 的 `rpts/place_opt/tie_cells.rpt` 逐脚复查 IO。本轮 08 检查到 2,176 个 Tie、12,937 个负载，最大扇出 16。
- 建树前曾出现分频器 Q 同时驱动大扇出时钟和反馈而使负载严重高估。用临时理想网做敏感性对照后，正式实现保留 RTL 和原约束，建树后再查反馈。只看建树前 WNS 容易误判。

### CTS 与 Hold 修复

05 对 `ref_clk` 主树设置目标偏斜 0.050 ns、目标延迟 0.500 ns 和 M5～M7 的 2W2S 规则。生成时钟从主树核对，PUF 分开检查。历史上主会话的 CPU 路径报告曾显示零端点，独立回读恢复 163,941 个端点。因此要逐域查看路径，不能只数 515 个时钟。

`PR_HOLD_START` 默认 `06`。SS 为 0.99 V、125 °C、CMAX，FF 为 1.21 V、−40 °C、CMIN。两个角共享 func 模式。要对照延后修复，从同一个 05 库开始，06、07、08 全程保持 `PR_HOLD_START=08`。切换 07 的参数无法撤销 06 已插入的单元。

| 修复起点 | 首轮 08 Setup TNS（ns） | Hold TNS（ns） | Hold 违规端点 |
|---|---:|---:|---:|
| 06 | −50.78 | −54.02 | 2288 |
| 08 | −513.94 | −177.26 | 1710 |

当前设计选择 06 起修主要依据两项 TNS。延后方案在 06、07 实现期间停用 FF，也会少查该角的电气限制。核对 `active.rpt` 和 `restored.rpt`。

### 06 CTS Opt 后仍有严重 Setup 违例时

先展开完整时钟路径，确定逻辑级数、线延迟与时钟偏斜各占多少。以同一父库分开试四种方法，比较上下游 Setup/Hold、拥塞和 DRC。

1. 连线主导时用 Bound 拉近起终点和关键中间逻辑，重新布局。
2. 上一级 Setup 和当前 Hold 有余量时，尝试提前发射时钟。
3. 下一级 Setup 和当前 Hold 有余量时，尝试推迟捕获时钟。
4. 多条路径互相牵制时，在副本中单独测试 CCD。

手动调整前用 `report_clock_balance_points` 查看已有平衡点。可用 `write_script -include {cts_balance_point cts_exception} -format icc2 -output <新目录>` 导出已有约束。工具不会据此计算所需的偏斜。旧 `clock_auto_exceptions.tcl` 含其他项目的 141 个 SRAM 引脚，保持禁用，未确认当年的自动生成条件。

T-2022.03 中使用 `set_clock_balance_points` 时保留原有内部延迟、边沿、模式和角点。原补偿为零且单位为 ns 时，发射端提前 150 ps 可试 `-delay 0.150`，捕获端推迟可另试 `-delay -0.150`。从 04 副本恢复，在建树前加载，重跑 05、06，以实际 CK 到达时间验证方向与效果。不要批量套用全部模式和时钟。同一寄存器自反馈共享 CK，移动其时钟通常不能改善相对时序。

### 布线后优化与检查点

07、08、09 可通过 `PR_ROUTE_WORK` 指向已创建的独立工作目录，正式目标库和交付目录仍受原脚本控制。相接 PAD 启用 `extract.abut_as_routed` 前核实引脚与走线。开启 SI 与 CCS 接收端电容后，在优化和 ECO 后重新计算时钟延迟并按场景导出 SDC。

常规 08 从 07 复制并运行一次 `route_opt`。示例中的 08 则接收了经过多轮优化的本地检查点。只有已准备同设计、同工艺的检查点且目标为空时，才从 `02_pr/` 使用以下入口。来源会写入本地的 `rpts/route_opt/input.txt`。

```bash
PR_ROUTE_CHECKPOINT=/path/to/soc_pad_wrapper_approved.nlib icc2_shell -f scripts/08_route_opt.tcl
```

该入口跳过优化，重新计算时序并生成报告。复制后应在独立会话验证场景和网表。历史优化先把 Hold 违规端点从 53 减到 2，再对 17 个 FF 端点临时加严 30 ps，优化后撤销对应 `set_path_margin`。最后把 3 个 HVT BUFV4RO 替换为同尺寸 BUFV4RQ 并做 ECO 布线。08 的 StarRC + PT SI 两角对照为 Setup +16.942 ps、Hold +16.110 ps。SS/FF 最小电容违规分别有 869/989 条，涉及无负载加法器 S 输出和 FF 额外 120 个 PAD，尚未豁免。

**功耗实验**使用相同默认活动传播，未提供 SAIF/VCD。场景的功耗标志关闭时使用 `report_power -force`，不能据此断定优化过程启用了全部功耗目标。POW-069、POW-046 分别涉及翻转被置零和查表外推。以下仅用于相对比较。

| 08 副本 | SS 总功耗（mW） | FF 总功耗（mW） | SS 最大电容 / 转换时间违规网络 |
|---|---:|---:|---:|
| 保留的基准 | 53.25990 | 71.69303 | 0 / 0 |
| 1355 个 LVT 缓冲器换 HVT | 53.24672 | 71.68598 | 1195 / 1059 |
| 338 个低负载 LVT 缓冲器换 RVT | 53.25727 | 71.69128 | 0 / 0 |

HVT 组新增电气违规，RVT 组 SS 总功耗只降低约 0.005%，均未采用。挑选同尺寸单元时还要检查输入电容、实际负载和库输出限制。

### Chip Finish 填充与回读

先插入 Decap，立即连接 PG，清理冲突后做 ECO 布线，再插普通 Filler 并重连 PG。本轮 09 独立回读统计到 276,800 个 Decap 和 432,933 个普通 Filler。

**旧约束下的填充对照实验**

以下数据来自上一轮版图，仅用于比较填充顺序和类型的影响。279,129 个 Decap 中，先连 PG 后删除 1,137 个，旧顺序删除 273,902 个。日志只列前 50 个删除实例，按汇总和 DEF 核对。没有对应宏时记录 VDDCE、VDDPE、VSSE 的命中数，避免向连接命令传空集合。换用宏时必须复核供电脚。

最终 277,992 个 Decap 和 437,075 个 Filler 分别占行面积约 29.18% 和 8.30%。按 LEF 实际尺寸折算，共覆盖 2,990,502 个可填位置。填满空位不能证明去耦容量和 IR/EM 达标。

08 与 09 的 492,675 条 DEF NETS、原有 544,628 个组件记录和逻辑网表正文一致。以下从同一 09 拷贝，分别删除指定填充，不重新布线，重新提取并分析。

| 填充状态 | SS 最大电容网络 | SS 转换时间网络 | Setup（ps） | Hold（ps） |
|---|---:|---:|---:|---:|
| 无新增填充 | 0 | 0 | 11.415 | 21.162 |
| 仅普通 Filler | 24 | 8 | 11.333 | 21.217 |
| 仅 Decap | 74 | 39 | 7.201 | 20.212 |
| 正式 09 | 99 | 45 | 6.226 | 20.267 |

两组单类填充有 30 条违规重叠，29 条只在同时填充时出现。正式 09 最差最大电容超出 2.447 fF，转换时间超出 14.858 ps。保留完整填充，待新提取结果确认是否需要 ECO。

在 `02_pr/` 用新会话回读。以下命令分别使用对应的已保存库，已有回读报告时不要覆盖。09 可将变量指向项目 `tmp/` 下尚不存在的新目录，汇总脚本默认读取正式目录。

```bash
PR_CTS_READBACK=1 icc2_shell -f scripts/05_cts.tcl
PR_CTS_OPT_READBACK=1 icc2_shell -f scripts/06_cts_opt.tcl
PR_CHIPFINISH_READBACK=rpts/chipfinish/readback icc2_shell -f scripts/09_chipfinish.tcl
python3 -B scripts/qor_summary.py --stage 08 09 --strict
```

[QoR 汇总](02_pr/scripts/qor_summary.py) 只读 01～09 现有证据，支持 `--json`。已有回读目录时优先读它，残缺数据不从主会话补齐。09 按场景和网络去重，核对六份报告尾部总数。当前 `--strict` 因电气违规返回 1。另查主会话的 `check_routes.rpt`、`check_lvs.rpt`、电源连通、`CHIPFINISH_DONE` 和独立回读的 `CHIPFINISH_READ_DONE`，所有完成标记都需结合完整日志判断。

## 提取与签核

### 04 · StarRC 和 PrimeTime

旧 [StarRC 批处理](04_pt/starrc/run_starrc.sh) 同时启动多个后台任务，返回时提取可能仍在进行。[PT 入口](04_pt/sta/run_pt.sh) 无参数时走旧项目批处理。先为当前设计准备单角配置并核对输入，避免直接运行这些默认流程。`04_pt/sta/clear.sh` 会删除角点目录中的文件。

本项目曾遇到 StarRC S-2021.06-SP2 从 NDM 推导出 122 个 M1 虚拟端点（EX-414）。改用含 PAD 所属端子的完整 DEF，再对照真实层和坐标。标准单元 LEF 缺少 VNW/VPW 声明时触发 SX-2146。在仓库根目录准备 **提取专用副本**。

```bash
def=02_pr/outputs/soc_pad_wrapper.def.gz
python3 -B 04_pt/starrc/prepare_bias_lef.py "$def"
mkdir -p tmp
work=$(mktemp -d ./tmp/starrc.XXXXXXXX) &&
  python3 -B 04_pt/starrc/prepare_bias_lef.py "$def" --out "$work/lef"
```

[prepare_bias_lef.py](04_pt/starrc/prepare_bias_lef.py) 仅适用当前 DEF 排版和 VDD/VSS 单电源域。依据 SPECIALNETS 与 SS Liberty 的 nwell、pwell 和 device_layer 补无金属几何的偏置脚。不要写回 PDK。只有核实 SX-2095 来自这些无几何偏置脚后才能归类。井偏置声明不能修复 IO GDS 缺失金属。

1. 按角准备命令文件。`TOP_DEF_FILE` 指向同轮 DEF，`LEF_FILE` 顺序列技术 LEF、修正的 HVT/RVT/LVT、IO 和实际宏 LEF。避免重复加载原标准单元 LEF 或 `NDM_DATABASE`。
2. 逐任务核对退出状态、提取日志、`short.sum`、`open.sum`、`mf_sta*.sum` 和 SPEF 的顶层、单位、端口和时间戳。核实端口注释率及点到点寄生覆盖。
3. 在 `04_pt/sta/` 下将两个变量设为本轮实际生成的 SPEF 绝对路径，文件名分别以 `.CMAX.gz`、`.CMIN.gz` 结尾。以下命令仅跑两个代表角。

```bash
net=../../02_pr/outputs/soc_pad_wrapper.v.gz
sdc=../../02_pr/rpts/chipfinish
./run_pt.sh soc_pad_wrapper ss "$net" "$sdc" "${CMAX_SPEF:?请先指定本轮 CMAX 文件}"
./run_pt.sh soc_pad_wrapper ff "$net" "$sdc" "${CMIN_SPEF:?请先指定本轮 CMIN 文件}"
```

PT 工作目录见终端的 `PT work`。逐角核对链接、时钟定义点、例外、IO 延迟、SI、寄生标注、Setup/Hold 和电气规则。旧版 PT 读取 SDC 2.2 时需验证兼容性。ICC2 的 `write_sdc` 曾跳过乘法降额，应对照 PT 生效值。不要继承旧设计将全部 IO 设为 false path 的处理。

### 05 · Calibre 和版图合并

两份流文件均经 Calibre 读取，顶层为 `soc_pad_wrapper`，边界为 (−306, −306) 至 (1902, 1902) µm。DEF 和 LEF 的 124 个端口同名，122 个信号端口在转换原点后层和矩形一致。复用抽象视图前复核 FRAM-066 的 M4/M5 大阻塞与 LEFW-007 的反向线宽提示。

上一轮用 `-hierarchy design_lib` 导出的 GDS/OASIS 各有 846 个未定义引用。按名称可找到 HVT 309、LVT 359、RVT 167、IO 11 个。本轮合并前需重新统计。**本地 IO GDS 是 7MT_1TM，当前设计使用 9MT_2TM。** 库文件缺少项目映射中 M7、TM1 对应的 67、120 层图形。原厂发布说明列出了 `SP40NLLD2RN_3P3V_V0p5_9MT_2TM.gds`，本地未找到。

- 正式合并等待匹配视图或工艺方确认的兼容版本。现有库仅可在隔离目录做差异实验。合并成功、同名或外形尺寸一致都不能证明层栈兼容。
- 旧 [合并脚本](05_pv/merge/Calibredrv/merge.tcl) 引用其他工程及七层 IO。ICW、Calibre 合并、DRC、Antenna、LVS 和 Dummy 各自独立。先检查旧绝对路径和清理命令，再按当前顶层准备输入。
- 曾因层映射表末尾 CRLF 空行出现 GDS-017，报错后工具仍生成文件。09 只规范化临时映射副本，原厂文件保持不变。核对规则数、顺序、单位、顶层、空引用及真实库几何。金属密度填充与 09 的标准单元 Filler 是不同步骤，金属填充后需要重新评估提取与签核。

### 06 · 电源完整性与最终检查

先核对 [APL-DI](06_power/apldi/) 的工艺、VT、PVT 与单元覆盖。换库或角点后重新生成相关模型。检查 RedHawk 的 `.gsr` 是否仍引用旧 `03_pt`、旧顶层或旧 SPEF，避免容错设置掩盖输入错误。

供电点、封装、活动率、温度和电流假设随报告记录。分别检查 Core 与 IO 的回流路径、PAD 引线、过孔阵列、Ring 和 Mesh。静态压降、动态压降及信号 EM 各有输入要求，不能用几何连通代替。最后复核 [07_signoff_check](07_signoff_check/) 中每段命令的作用，部分会插入缓冲器或修改选择集合。

## 仓库维护

- 修改入口、库、设计名或输出路径时查遍下游消费者。保留作者原有的参数依据、备选命令与排错注释。旧设计的经验注明适用范围。
- 按最小受影响阶段验证，记录工具版本、父库、场景、变更、日志与回读结果。仓库没有统一的根目录构建命令。
- 提交前用 `git status --short` 和 `git diff --cached --name-only` 逐项核对。只提交可分发的脚本、配置和文档。工艺库、厂商规则、设计源码及运行产物留在本地，包括 `40NM/`、`tmp/`、`pr_result/` 及其压缩包。
- [忽略规则](.gitignore) 默认只放行指定位置的脚本和文档。新增入口时用 `git check-ignore -v --no-index <路径>` 检查。历史提交中存在已跟踪的工艺文件和旧设计产物，修改忽略规则不会停止跟踪或清除历史。用 `git ls-files -ci --exclude-standard` 复查，避免批量暂存。
- 其他参考见 [项目操作规则](AGENTS.md)、[IO 单元分类](SMIC_IO_Cell_Categories_CN.md) 和 [项目资料](doc/)。历史资料与当前实现有差异时，通过源文件、库手册和实测结果确认。
