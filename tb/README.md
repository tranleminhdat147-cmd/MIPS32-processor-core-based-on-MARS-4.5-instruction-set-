# verif_uvm — UVM testbench for the MIPS32 pipeline

## What it tests

That the 5-stage pipeline (`mip_datapath`) runs a random program exactly as the
instruction set says, despite stalls, flushes, branches and jumps.

| Check | By |
|---|---|
| every register write: right register, right value, right order | scoreboard |
| every store: right address, right value, right order | scoreboard |
| at the end: all 31 registers and all 256 memory words equal the model's | scoreboard |
| pipeline rules every cycle: stall holds the PC and inserts a bubble, a taken branch beats a stall or a jump, flushes, `$0` stays 0, no X on control | 11 SVA assertions |

| Test | Program | Targets |
|---|---|---|
| `random_test` | balanced mix, 30–150 instructions | general instruction coverage |
| `hazard_test` | small register pool, heavy reuse | the stall logic, almost constantly |
| `branch_test` | 1/3 branches, mostly taken, 100–200 instructions | branches and jumps during stalls |

## Structure

A CPU has no input bus: its stimulus is the **program**, loaded into memory
before it runs. So there is no agent, driver or sequencer — only a monitor, a
scoreboard and tests.

```
  test ── generates the program, loads it into the CPU, runs the model
    │
  [ CPU ] ── writes ──► wb_monitor ── analysis port ──► mips_scoreboard
                                                          ▲
                                             mips_model ──┘ (expected writes)
```

| Class | Base | Job |
|---|---|---|
| `wb_item` | `uvm_sequence_item` | one register write or one store |
| `wb_monitor` | `uvm_monitor` | sees each write on the falling edge, sends it out |
| `mips_scoreboard` | `uvm_scoreboard` | each write must be the next one the model expects; checks the final state |
| `mips_base_test` | `uvm_test` | builds the monitor and scoreboard, loads and runs the program |
| `random_test`, `hazard_test`, `branch_test` | `mips_base_test` | only change the generator's knobs |

Reused from `../verif/`: the program generator and reference model
(`mips_tb_pkg.sv`), the assertions (`mips_assertions.sv`) and the coverage
(`mips_coverage.sv`).

| File | |
|---|---|
| `wb_if.sv` | the write signals, plus backdoor access to load memory and read the final state |
| `mips_uvm_pkg.sv` | the UVM classes |
| `tb_top.sv` | clock, DUT, interface, bound assertions and coverage, `run_test()` |
| `run.do` | compile, run seeds, merge coverage |
