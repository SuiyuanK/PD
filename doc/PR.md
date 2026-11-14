<!-- # block 级的

1352*1340.64      3200*3200
# core估计长度+2*（电源环预留宽度(20)+PAD宽度(30)）or 边PAD数*PAD宽度 + 2* Corner 宽度 


  ▎ boundary cell（endcap）在标准单元阵列四周边界摆放，用来满足阱/有源区的 DRC 终止和阱连续性、防边缘闩锁；
  ▎tap cell 在阵列内部按间距周期性提供衬底/阱到电源地的连接，稳定体电位、防闩锁。
  两者都是常开的物理完整性单元，前者"封边"，后者"内部打点"。

  ● 闩锁（latch-up）是 CMOS
  里一种正反馈导致的低电压大电流"卡死"状态。讲清楚它得先看结构。

  触发物：寄生二极管对

  标准的 NMOS/PMOS 管旁边天然存在一个寄生 SR latch结构——一个由 N-well
  形成的侧向二极管对：

          VDD(+)
           |
        N-well (N型)
      [P+ 阱内PMOS区]——P 区
           └──────────┐
                      │  N-well(cathode?) → P型衬底(anode?)

  简化来说,在每个阱 / 衬底交界处,存在:

  - PMOS 管的体(N-well)+ NMOS 管的衬底(P-sub)
    之间,构成了一个交叉耦合的双稳态：PNP/NPN
    两个寄生晶体管,一个的阴极接另一个阳极。

  怎么闩上（正反馈循环）

  触发条件通常是阱/衬底接电位没做好（浮空），导致一条路导通：

  1. N-well 里一个 PMOS 的体电位被抬高（比平时偏正），通过寄生 NPN 放大；
  2. 放大后的电流反过来让相邻的 NPN/PNP 更强导通 → 电流雪崩式增大；
  3. 这个循环互锁，一旦触发就稳定停在低电压大电流状态，不会再自动回到常态。

  结果就是：单元发热、甚至烧毁，且无法用正常逻辑复位。像"卡住的闩"一样，所以叫
  闩锁效应。


  func_ss0p99v125c_cmax setup 最差
  func_ff1p21vm40c_cmin hold 最差 06/08（cts_opt/route_opt）


  std cell 用细 rail → 宏单独环形供电 → 中部用 M7 粗带 → 顶部用 TM1/TM2 满网格 → core 外圈环，层与层之间用 via 打穿。


  place
  除了乱七八糟的设置 后运行  
  ### run placeopt
  place_opt -from initial_place -to final_opto  ;# standard 
  # create_placement -effort high -timing_driven -buffering_aware_timing_driven -congestion -congestion_effort high
  # place_opt -from initial_place -to final_opto
  # create_placement -effort high -congestion -congestion_effort high -incremental
  # place_opt -from initial_drc -to final_opto


  cts使用专门的cells
  专门布线规则
  create_routing_rule ndr_2w2s -default_reference_rule -multiplier_width 2 -multiplier_spacing 2
  set_clock_routing_rules -min_routing_layer M5 -max_routing_layer M7 -clocks $all_master_clocks -rules ndr_2w2s


  08_route_opt	上面两个（setup + hold 双场景）
  ### Scenario = mode + corner
  # mode = SDC 
  # corner = lib_corner(PVT) + rc_coner(rc_variation + temp)
  # mode_libcorner_rcconer


   插 DECAP（先）→ eco 布线 → 插 FILLER（后）
   DECAP = 去耦电容单元（decoupling capacitor cell），芯片内部的"本地小电池"。作用一句话：给 VDD/VSS 之间提供一个高频电流缓冲，抑制电源噪声和 IR drop。

  Endcap	行端/域端封边单元（无逻辑，占 DRC 边缘）
  Tap cell	衬底/阱接触单元（防闩锁）
  Balance point	时钟树平衡点（强制某 pin 延迟）
