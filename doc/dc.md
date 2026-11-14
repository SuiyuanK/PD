# dc

## DC（Design Compiler）的作用

DC 是 Synopsys 的**逻辑综合**工具，核心任务是：**把 RTL 代码转换门级网表**，并在约束驱动下完成时序、面积、功耗的权衡优化。

### 具体做的事

1. **翻译（Translation）**： 把 HDL 转成工艺无关的 GTECH 通用网表，同时进行语法检查、可综合性检查。
2. **映射（Mapping）**：把 GTECH 逻辑映射到 `target_library` 中的具体标准单元（与或非门、触发器等）。
3. **优化（Optimization）**：以 SDC 约束（时钟频率、IO 延迟、负载等）为目标做多级优化：
   - 结构级：资源共享、算术单元选型（如加法器架构）
   - 逻辑级：逻辑重组、边界优化（boundary optimization）
   - 门级：单元尺寸调整（sizing）、VT 类型替换（HVT/LVT/RVT 换漏电/速度）、buffer 插入、时钟门控（clock gating）降功耗、hold 违例修复
4. **输出交付物**（给下游工具）：
   - 门级网表 `.v` → ICC2 布局布线、FM 验证
   - `.sdc` 约束 → PT/ICC2 时序分析
   - `.sdf` 延迟文件 → 门级仿真
   - `.ddc` dc数据库
   - `.svf`（Formality 等价性验证用）
   - 时序/面积/功耗/约束违例报告

5. specify varibles
    <!-- 强制把触发器的 set/reset 按同步处理 -->
    set_app_var hdlin_ff_always_sync_set_reset true
    <!-- 把网络名和端口名设为相同 -->
    set_app_var write_name_nets_same_as_ports true

    <!-- 允许在设计中使用高扇出网络（fanout > 60） -->  
    set_app_var high_fanout_net_threshold           60
    set_app_var high_fanout_net_pin_capacitance     0.01

    <!-- 增加时钟门控的插入机会并减少设计中时钟门控单元的总数 搭配 -gate_clock -->
    set_app_var compile_clock_gating_through_hierarchy true

    set_max_area     0 
    set_app_var compile_enable_total_power_optimization true
    set_max_total_power 0 uw
    <!-- 动态功耗和漏电优化 -->
    set_dynamic_optimization true
    set_leakage_optimization true
    <!-- 不使用 tri（三态）线网类型，一律用普通 wire 声明 -->
    set_app_var verilogout_no_tri true

    <!-- - 若为 true，DC 会把某些逻辑以 assign out = a & b | c; 这种布尔方程（RTL 风格）写出，画 schematic 时好看些
  - 设为 false 则强制全部以工艺库单元例化的形式输出（AND2X1 u1 (.A(a), .B(b), .Y(n5));），即真正的门级结构网表。 -->
    set_app_var verilogout_equation false

    <!-- 一个信号穿过/驱动多个模块端口时，  DC 会在该信号和端口之间插入一个 buffer，避免出现多端口驱动的情况。 -->
    set_fix_multiple_port_nets -buffer_constants -all


    <!-- #  fix_hold_time -->
    if {$fix_hold_switch == "true"} {
        set_fix_hold [get_clocks *]
        compile -incremental -only_hold_time
    }

    <!-- 确保 ICC2 / Formality / LVS / PT 都能稳定解析，网表可读性也更好。 -->