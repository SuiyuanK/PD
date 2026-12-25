# DC 和 Formality 共用。清单和头文件目录均以 RTL 工程根目录为基准。
proc rtl_search_dirs {root} {
    set dirs [list $root]
    set path [file join $root rtl_include.list]
    if {[file exists $path]} {
        set fd [open $path r]
        while {[gets $fd dir] >= 0} {
            set dir [string trim $dir]
            if {$dir eq "" || [string match "#*" $dir] || [string match "//*" $dir]} {continue}
            set dir [file join $root $dir]
            if {![file isdirectory $dir]} {close $fd; error "Missing include directory: $dir"}
            lappend dirs $dir
        }
        close $fd
    }
    if {[llength $dirs] == 1} {lappend dirs [file join $root rtl]}
    return $dirs
}
