# 由 run_dc.sh 从 00_dc 启动。每个阶段使用独立 DC 会话。
date
set_app_var sh_continue_on_error false
source ./scripts/00_setup.tcl

if {[getenv read_rtl_switch] eq "true"} {
    source ./scripts/01_read_rtl.tcl
} else {
    source ./scripts/02_compile.tcl
    # 仅运行当前顶层的专用后处理，先于报告和重命名。
    set post_script [file join $dataDir ${TOP_MODULE}_post.tcl]
    if {[file isfile $post_script]} {source $post_script}
    source ./scripts/03_reports.tcl
    source ./scripts/04_export.tcl
}
if {[getenv exit_switch] eq "true"} {exit}
