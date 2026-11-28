# tb: testbench for the MIPS32 pipeline

Checks that `mip_datapath` writes the right register values and stores, in the right order, for random programs. It also checks the final registers and memory, and that none of the 11 SVA rules fail.

| File | Contents |
|---|---|
| `mips_pkg.sv` | 6 classes: `mips_instr` and its 3 children, `mips_scoreboard`, `mips_test` |
| `mips_assertions.sv` | 11 SVA rules and 3 covers, attached with `bind` |
| `mips_coverage.sv` | 1 covergroup, `cg_cpu`, attached with `bind` |
| `wb_if.sv` | the write signals, plus a backdoor to load memory and read the final state |
| `tb_top.sv` | clock, DUT, binds, `run_test("mips_test")` |
| `run.do` | compile, run seeds, merge coverage |

| Class | Base | Job |
|---|---|---|
| `mips_instr` | `uvm_object` | one random instruction. Legal-instruction constraints, plus 3 knob constraints: `c_mix`, `c_hazard`, `c_taken` |
| `random_instr` | `mips_instr` | the parent's defaults: a balanced mix, 5 registers, 30–150 instructions |
| `hazard_instr` | `mips_instr` | overrides `c_mix` and `c_hazard`: 3 registers, 85 % reuse of the last result |
| `branch_instr` | `mips_instr` | overrides all 3 knobs: 1/3 branches, 70 % taken, 100–200 instructions |
| `mips_scoreboard` | `uvm_scoreboard` | reference model (`predict`, `step`), checks every write on the falling edge, checks the final state |
| `mips_test` | `uvm_test` | `+TEST` sets a factory override, builds and loads the program, runs it |

The UVM part: the factory decides which child `mips_instr::type_id::create()` returns. Then UVM's phases, one objection, and `` `uvm_error `` for every failure.

```
vsim -c -do "do run.do 100"          # 100 seeds x 3 tests, merged coverage in cov/coverage.txt
vsim -c -L $UVM_LIB work.tb_top +TEST=branch -sv_seed 7 +UVM_VERBOSITY=UVM_HIGH -do "run -all; quit -f"
```

Needs a licensed Questa: `randomize()` and covergroups don't run on the free FSE edition.
