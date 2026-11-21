# =============================================================================
# run.do -- compile and run the UVM testbench, merge coverage
# -----------------------------------------------------------------------------
#   vsim -c -do "do run.do"                   1 seed of each test
#   vsim -c -do "do run.do 20"                20 seeds of each test
#   vsim -c -do "do run.do 20 branch_test"    20 seeds of branch_test only
#
# One run in detail, after it has compiled once:
#   vsim -c -L $UVM_LIB work.tb_top +UVM_TESTNAME=branch_test -sv_seed 7 \
#        +UVM_VERBOSITY=UVM_HIGH -do "run -all; quit -f"
#
# Save the output:  vsim -c -l run.log -do "do run.do"
#
# NOTE: needs a LICENSED Questa (UVM, randomize, covergroups).
# =============================================================================

# arguments after "do run.do" arrive as $1, $2 ($argv is Questa's own command line)
if {$argc >= 1} { set num_seeds $1 } else { set num_seeds 1 }
if {$argc >= 2} { set tests [list $2] } else { set tests {random_test hazard_test branch_test} }

# ---- UVM: Questa's own precompiled UVM 1.2 library, and its macros ----
set UVM_LIB "$env(MODEL_TECH)/../uvm-1.2"
set UVM_SRC "$env(MODEL_TECH)/../verilog_src/uvm-1.2/src"

# ---- compile: RTL (minus the old testbench), the reused verif/ files, then ours ----
vlib work
set rtl [lsearch -all -inline -not [glob ../*.v] *mip_tb.v]
vlog -sv -timescale 1ns/1ps +cover -L $UVM_LIB +incdir+$UVM_SRC {*}$rtl \
     ../verif/mips_tb_pkg.sv ../verif/mips_assertions.sv ../verif/mips_coverage.sv \
     wb_if.sv mips_uvm_pkg.sv tb_top.sv

# IMEM.v loads binary.txt from the working directory at time 0 (the test then
# overwrites it), so keep a copy here to avoid a warning
file copy -force ../dv/binary.txt binary.txt

file mkdir cov

# ---- run each test, each seed ----
set failed {}
set total 0
foreach test $tests {
    for {set seed 1} {$seed <= $num_seeds} {incr seed} {
        incr total
        vsim -quiet -coverage -onfinish stop -L $UVM_LIB -voptargs="+acc +cover" \
             -sv_seed $seed work.tb_top +UVM_TESTNAME=$test
        run -all
        if {[catch {examine -radix unsigned /tb_top/test_passed} ok] || $ok != 1} {
            lappend failed "$test/$seed"
        }
        coverage save cov/${test}_${seed}.ucdb
        quit -sim
    }
}

# ---- merge the coverage from every run ----
file delete -force cov/merged.ucdb
vcover merge cov/merged.ucdb cov/*.ucdb
vcover report -details -cvg cov/merged.ucdb -output cov/coverage.txt

# ---- summary ----
echo "============================================================"
echo " [expr {$total - [llength $failed]}] / $total runs passed"
if {[llength $failed] > 0} {
    echo " failed: $failed"
    set first [lindex $failed 0]
    set t [lindex [split $first /] 0]
    set s [lindex [split $first /] 1]
    echo " rerun one with:"
    echo "   vsim -c -L $UVM_LIB work.tb_top +UVM_TESTNAME=$t -sv_seed $s +UVM_VERBOSITY=UVM_HIGH -do \"run -all; quit -f\""
}
echo " coverage report : cov/coverage.txt"
echo "============================================================"

if {[batch_mode]} { quit -f }
