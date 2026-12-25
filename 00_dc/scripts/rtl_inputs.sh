# 由 DC 和 FM 入口加载，调用方提供 rtlDir 和 fail。
# 只检测有效行，清单保留在 RTL 工程中。
rtlDir=$(realpath -e "$rtlDir") || fail "Invalid RTL root"
export DC_LANGS=""
for lang in verilog sverilog; do
    file="$rtlDir/rtl_$lang.list"
    [[ -e $file ]] || continue
    [[ -f $file && -r $file ]] || fail "Cannot read $file"
    if awk '{sub(/\r$/, "")} NF && $1 !~ /^#/ && index($1,"//") != 1 {found=1} END {exit !found}' "$file"; then
        DC_LANGS+=" $lang"
    fi
done
[[ -n $DC_LANGS ]] || fail "No RTL entries under $rtlDir"
