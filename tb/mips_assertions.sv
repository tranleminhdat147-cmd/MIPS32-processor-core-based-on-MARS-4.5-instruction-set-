// =============================================================================
// mips_assertions.sv
// -----------------------------------------------------------------------------
// Rules the pipeline must follow on every clock cycle. The scoreboard only
// sees results; these catch control bugs at the cycle they happen, even when
// the wrong behaviour happens not to change any result.
//
// This module is attached to mip_datapath with `bind` (see tb_top.sv), so the
// port names are the datapath's own internal signal names and no RTL changes
// are needed.
//
// 11 rules (the 2 marked NEW guard the two fixed bugs), plus 3 cover
// statements at the bottom.
//
// Notation:  A |-> B   B must hold in the same cycle as A
//            A |=> B   B must hold in the cycle after A
// =============================================================================

module mips_assertions (
    input logic        clk,
    input logic        Stall,              // hazard unit: hold IF/ID, bubble into EX
    input logic        BRANCH_SEL,         // taken branch in MEM
    input logic        jmp_id,             // jump in ID
    input logic        Flush_ifid, Flush_idex, Flush_exmem,
    input logic [31:0] pc_current,
    input logic [31:0] branch_target_mem,
    input logic [31:0] jump_target_id,
    input logic [31:0] instr_id,
    input logic [31:0] rs_data_id, rt_data_id,
    input logic        regwrite_ex, memwrite_ex, memread_ex,
    input logic        regwrite_mem, memwrite_mem,
    input logic        regwrite_WB
);

    import mips_pkg::*;

    // The design has no reset: pipeline registers hold X for the first few
    // cycles. Assertions are switched off until that has settled.
    int unsigned cycle = 0;
    always @(posedge clk) cycle <= cycle + 1;

    default clocking @(posedge clk); endclocking
    default disable iff (cycle < WARMUP);

    function void report(string name);
        assert_errors++;
        $error("[ASSERT] %s failed (PC now %0d)", name, $sampled(pc_current));
    endfunction

    // ---------------- PC ----------------

    // While stalled the PC must not move -- unless a taken branch overrides
    // it, which is exactly what the DUT-002 fix in mip_datapath.v added.
    a_stall_holds_pc: assert property (
        Stall && !BRANCH_SEL && !jmp_id |=> pc_current == $past(pc_current)
    ) else report("a_stall_holds_pc");

    // A taken branch is the oldest instruction in the pipe, so it always wins:
    // next PC is the branch target, even if ID is stalled or holds a jump
    a_branch_sets_pc: assert property (
        BRANCH_SEL |=> pc_current == $past(branch_target_mem)
    ) else report("a_branch_sets_pc");

    // A jump in ID sets the next PC to the jump target
    a_jump_sets_pc: assert property (
        jmp_id && !BRANCH_SEL |=> pc_current == $past(jump_target_id)
    ) else report("a_jump_sets_pc");

    // NEW. The same rule as a_branch_sets_pc, but written for the one case
    // that matters: a jump in ID at the same time as a taken branch in MEM.
    // The branch was fetched FIRST, so it must win.
    // mip_datapath.v:175 checks jmp_id first, so the jump wins instead.
    //
    a_branch_beats_jump: assert property (
        BRANCH_SEL && jmp_id |=> pc_current == $past(branch_target_mem)
    ) else report("a_branch_beats_jump  [bug 1: jump/branch PC priority]");

    // NEW. Same idea for a stall. PC.v only loads when !Stall, so before the
    // fix a taken branch arriving during a stall was thrown away -- and never
    // retried, because flush_exmem clears the branch out of the pipe next
    // cycle. Fixed in mip_datapath.v: the PC gets Stall & ~BRANCH_SEL.
    //
    a_branch_beats_stall: assert property (
        BRANCH_SEL && Stall |=> pc_current == $past(branch_target_mem)
    ) else report("a_branch_beats_stall  [bug 2: stall swallows the branch]");

    // ---------------- Stall ----------------

    // A stall sends a bubble (no writes, no loads) into EX
    a_stall_inserts_bubble: assert property (
        Stall |=> !regwrite_ex && !memwrite_ex && !memread_ex
    ) else report("a_stall_inserts_bubble");

    // Without forwarding the longest wait is a load-use: 2 cycles
    a_stall_max_2_cycles: assert property (
        Stall ##1 Stall |=> !Stall
    ) else report("a_stall_max_2_cycles");

    // ---------------- Flush ----------------

    // A taken branch kills the 3 younger instructions (in IF, ID and EX)
    a_branch_flushes: assert property (
        BRANCH_SEL |=> instr_id == 0 && !regwrite_ex && !memwrite_ex &&
                       !regwrite_mem && !memwrite_mem
    ) else report("a_branch_flushes");

    // A jump kills the 1 instruction fetched behind it
    a_jump_flushes: assert property (
        jmp_id && !BRANCH_SEL |=> instr_id == 0
    ) else report("a_jump_flushes");

    // ---------------- Other ----------------

    // Register $0 always reads as zero
    a_r0_is_zero: assert property (
        (instr_id[25:21] == 0 |-> rs_data_id == 0) and
        (instr_id[20:16] == 0 |-> rt_data_id == 0)
    ) else report("a_r0_is_zero");

    // Control signals are never X once the pipeline has filled
    a_no_x_on_control: assert property (
        !$isunknown({Stall, BRANCH_SEL, jmp_id, Flush_ifid, Flush_idex, Flush_exmem,
                     regwrite_WB, memwrite_mem, pc_current})
    ) else report("a_no_x_on_control");

    // =========================================================================
    // Cover statements
    // =========================================================================
    // An assertion that never fails proves nothing if the situation it checks
    // never happened. These prove the situation DID happen.
    //
    // If c_branch_during_stall shows 0 hits after a full regression, then
    // a_branch_beats_stall passed for the boring reason: it was never tested.

    c_branch_taken:        cover property (BRANCH_SEL);
    c_jump_and_branch:     cover property (jmp_id && BRANCH_SEL);   // bug 1
    c_branch_during_stall: cover property (BRANCH_SEL && Stall);    // bug 2

endmodule
