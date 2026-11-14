04_pt 分两大步：StarRC 提取 → PrimeTime STA。
前置：输入从哪来
- 网表：eco/outputs/image_icb.v.gz（eco/scripts/09_chipfinish.tcl 产出）
- 布局数据：eco/nlib/image_icb_09_chipfinish.nlib（NDM）
- SDC：04_pt/data/image_icb.tcl
- 库：/mnt/hgfs/Em/40NM/...

Step 1：StarRC 寄生提取（04_pt/starrc/）
cd 04_pt/starrc && ./run_starrc.sh
run_starrc.sh 把 11 个角点全部后台启动（&，无 wait）：
- 角点矩阵：CMAX / CMIN / RCMAX / RCMIN / TYP（RC 变化）× 125c / -40c / 25c（温度）
- 每个角点入口 cmax_125c.run：mkdir CMAX; StarXtract -clean ./cmax_125c.cmd; mv image_icb.spef.CMAX.gz image_icb.cmax_125c.spef.gz
- cmax_125c.cmd 关键内容：NDM_DATABASE（读 eco 的 NDM 直接提取）、BLOCK image_icb、MAPPING_FILE（cell map）、CORNERS_FILE（.smc 指定 nxtgrd 工艺文件）→ SELECTED_CORNERS CMAX、EXTRACTION RC、NETLIST_FORMAT SPEF
正确性检查：run_starrc.sh 返回 ≠ 提取完成。看 image_icb.star_sum 与 short/open 汇总（starrc 目录里那行提醒正是此意），确认 11 份 image_icb.*_*.spef.gz 都生成且无短路/开路后，才能进 STA。
Step 2：PrimeTime 多角点 STA（04_pt/sta/）
cd 04_pt/sta && ./run_pt.sh          # 顺序跑 18 个角点，无 fail-fast/汇总
# 单角点：
cd 04_pt/sta/func.ss0p99v.wc.cmax_125c.setup && pt_shell -f run_pt.tcl
每个角点 = 一个目录，命名即内容：func.<PVT>.<RC>.<温度>.<用途>
- .setup：SS 0.99V 125°C + CMAX（最慢角点，查 setup，签核主审）
- .hold：FF 1.21V -40°C + CMIN（最快角点，查 hold）
- 无后缀/其他 combos：常规覆盖
run_pt.tcl 流程（每个角点相同骨架）：
1. 设置 top_name / netlist(v.gz) / sdc / spef（spef 指向 Step 1 对应文件）
2. link_path 按角点加载对应 .db（ss/ff/tt + SRAM db，注意 lib 文件是 SS/FF 按角点配对）
3. read_verilog → current_design → link_design
4. read_parasitic ${spef}（读入本角点 SPEF）
5. source -e ${sdc} + 额外 set_max_capacitance 1.5 / set_max_fanout 32
6. set_propagated_clock、set_false_path（输入/输出端口）→ update_timing
7. 报告：rpts/timing.sum（全局）、rpts/timing.rpt（只列 slack<0 违例，max_paths 9999）、tran.rpt / cap.rpt / fanout.rpt
8. save_session（留会话供复查/定位）
出问题后的闭环（README/CLAUDE 流程）
- 有 setup/hold/DRV 违例 → 去 eco/scripts/fix_stup.tcl / fix_hold.tcl 修复 → ECO 重跑 ChipFinish → 回到 04_pt/starrc → 04_pt/sta 复查受影响角点。改网表只重跑 PT 不够——必须重新提取。
- 排查顺序：先 timing.rpt 看违例路径归属（reg2reg？时钟例外遗漏？）、tran.rpt/cap.rpt 看是否 DRV 违例多源于约束紧、再核对 read_parasitic 是否有 load/unload 警告。:P








这俩是 RedHawk 的两种分析模式，区别在于电流是不是随时间变化：
静态（static）
只看平均功率/平均电流——把设计当成"以稳态速率耗功"的实体：
P_avg = 漏电(leakage) + 平均开关功耗(activity 取固定 toggle rate)
I_avg = P_avg / VDD
- 静态 IR drop：按 I_avg × VDD 网络电阻 算稳态压降，看电源网格"会不会持续供不足"；
- 静态 EM：按 平均电流（RMS/平均） 查导线迁移——EM 的寿命与平均电流密度相关；
- 输入：.timing + APL 的平均电流 profile（.spiprof / .pwcdev），活动率用固定值（GSR 里 TOGGLE_RATE 0.1 1.2）；
- 一句话：**"长时间平均表现"**。你的 ele_static_power 就是这个模式（setup analysis_mode static）。
动态（dynamic）
考虑电流随时间变化——不是平均，而是"每个时刻"：
- 输入切换活动带时间信息（VCD/FSDB/SAIF 或窗口活动率），重建成每个 instance 的时域电流波形；
- 动态 IR drop：算的是瞬时压降，ΔV = I(t)·R + L·di/dt——芯片在某几个时钟沿同时大量翻转时，瞬间抽电造成的电压跌落（voltage droop），这正是静态模式看不见的（平均电流可能很小，但瞬态尖峰很大）；
- RedHawk 动态模式输出按时间的电压波形（每个节点 min/max voltage），是芯片"时钟突发翻转瞬间会不会掉电"的依据，也因此要带封装/电源网络 PAD 模型（image_icb_dynamic.ploc）；
- 一句话：**"最坏瞬态表现"**。
和"功耗"的关系
 	静态模式	动态模式
功耗成分	leakage + 平均开关功耗	同左，但活动由 vector 驱动
用途	供电裕度粗查、IR 稳态、EM(TTF)	电源完整性签核（droop 峰值）、时序-电压联动
成本	快、输入简单	慢、需要 VCD/FSDB + 精确 PAD/RLC 模型
另外 ele_signal_em 是第三类：信号 EM（不走电源网络的 signal EM 检查，用 perform analysis -signalEM + emcheck），与上面两档的"电源 EM"不同——电源 EM 在 static/dynamic 分析里一并做（DELTA_T_RMS_EM 就是它的 RMS 时间窗）。