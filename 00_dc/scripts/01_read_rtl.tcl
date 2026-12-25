set_svf ${outputsDir}/${TOP_MODULE}_unmapped.svf

# 保持 Verilog 在前，纯 V、纯 SV 和混合工程共用入口。
foreach lang [getenv DC_LANGS] {
    set sources [file join $rtlDir rtl_${lang}.list]
    if {[file size $sources] == 0} {continue}
    if {![analyze -format $lang -lib WORK -vcs "-f $sources"]} {
        puts stderr "ERROR: analyze failed for $sources"
        exit 1
    }
}
elaborate $TOP_MODULE

current_design $TOP_MODULE

if { [link] == 0 } {
    echo "Linking Error when deal with $TOP_MODULE"
    exit 1
}
set_verification_top
# 为每个单元实例创建一个唯一的设计, 消除当前设计中多重实例化的层级
uniquify
if { [check_design] == 0 } {
    echo "Check Design Error when deal with $TOP_MODULE"
    exit 1
}

write -format ddc -hierarchy -output ${outputsDir}/${TOP_MODULE}_unmapped.ddc
set_svf -off
puts "DC_STAGE_DONE read"
