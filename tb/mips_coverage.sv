// =============================================================================
// mips_coverage.sv  --  functional coverage
// -----------------------------------------------------------------------------
// This answers the question "how do you know you tested enough?".
//
// The scoreboard tells you whether the CPU was RIGHT.
// Coverage tells you whether the test was WORTH RUNNING.
//
// Example: a regression can pass 100 seeds and still never once have a taken
// branch land on the same cycle as a stall. The scoreboard cannot tell you
// that; a coverage report can.
//
// Attached to the CPU with `bind` (see tb_top.sv), so no RTL is modified.
// Needs a licensed simulator -- the free Questa Starter edition has no
// coverage engine.
// =============================================================================

module mips_coverage (
    input logic        clk,
    input logic [31:0] instr_id,       // instruction in DECODE
    input logic        Stall,          // hazard unit is holding the pipeline
    input logic        BRANCH_SEL,     // a branch in MEM resolved TAKEN
    input logic        jmp_id,         // a jump sits in DECODE
    input logic        branch_mem,     // a BEQ is in MEM
    input logic        bne_mem,        // a BNE is in MEM
    input logic        memread_mem,
    input logic        memwrite_mem
);

    import mips_pkg::*;

    // The design has no reset, so the pipeline holds X for the first few
    // cycles. Don't sample garbage into the coverage database.
    int unsigned cycle = 0;
    always @(posedge clk) cycle <= cycle + 1;
    wire sampling = (cycle >= WARMUP);

    wire [5:0] opcode = instr_id[31:26];
    wire [5:0] funct  = instr_id[5:0];
    wire       is_branch_in_mem = branch_mem || bne_mem;

    // =========================================================================
    // One covergroup. Sampled on every clock edge once the pipeline has filled.
    // =========================================================================
    covergroup cg_cpu @(posedge clk iff sampling);

        // ---- which instructions did we actually execute? ----
        cp_opcode: coverpoint opcode {
            bins rtype = {OP_RTYPE};
            bins addi  = {OP_ADDI};
            bins andi  = {OP_ANDI};
            bins ori   = {OP_ORI};
            bins xori  = {OP_XORI};
            bins slti  = {OP_SLTI};
            bins lw    = {OP_LW};
            bins sw    = {OP_SW};
            bins beq   = {OP_BEQ};
            bins bne   = {OP_BNE};
            bins j     = {OP_J};
            bins other = default;         // nop and illegal opcodes
        }

        // ---- which ALU operations? ----
        cp_funct: coverpoint funct iff (opcode == OP_RTYPE) {
            bins f_add = {FN_ADD};
            bins f_sub = {FN_SUB};
            bins f_and = {FN_AND};
            bins f_or  = {FN_OR};
            bins f_nor = {FN_NOR};
            bins f_xor = {FN_XOR};
            bins f_slt = {FN_SLT};
            bins f_mul = {FN_MUL};
            bins f_sll = {FN_SLL};
            bins f_srl = {FN_SRL};
            bins f_other = default;
        }

        // ---- did we stall? ----
        cp_stall: coverpoint Stall {
            bins stalled = {1};
            bins running = {0};
        }

        // ---- did branches resolve BOTH ways? ----
        // A test where every branch falls through has not tested branching.
        cp_branch: coverpoint {is_branch_in_mem, BRANCH_SEL} {
            bins no_branch  = {2'b00};
            bins not_taken  = {2'b10};
            bins taken      = {2'b11};
            ignore_bins impossible = {2'b01};   // BRANCH_SEL without a branch
        }

        // ---- did we jump? ----
        cp_jump: coverpoint jmp_id {
            bins jumped     = {1};
            bins not_jumped = {0};
        }

        // ---- loads and stores ----
        cp_mem: coverpoint {memwrite_mem, memread_mem} {
            bins none  = {2'b00};
            bins load  = {2'b01};
            bins store = {2'b10};
            illegal_bins both = {2'b11};        // cannot read and write at once
        }

        // =====================================================================
        // Crosses -- this is where the real value is.
        // A single coverpoint fills up in one seed. The crosses are the
        // combinations that only happen when two things line up, and they are
        // exactly where pipeline bugs live.
        // =====================================================================

        // Was every instruction type executed while the pipeline was stalling?
        x_opcode_stall: cross cp_opcode, cp_stall;

        // Did a TAKEN BRANCH ever happen while the pipeline was STALLED?
        // Bug 2: before the fix, PC.v dropped the branch target in
        // exactly this case. If this bin is empty, that bug is untested.
        x_branch_stall: cross cp_branch, cp_stall;

        // Did a JUMP ever sit in DECODE while a TAKEN BRANCH resolved in MEM?
        // Bug 1: before the fix, the jump wrongly won the PC.
        x_jump_branch: cross cp_jump, cp_branch;

    endgroup

    cg_cpu cov = new();

    // Printed at the end of every run, so a single run shows its own numbers
    // without opening the coverage database.
    final begin
        $display("------------------------------------------------------------");
        $display(" functional coverage, THIS RUN ONLY : %0.2f %%", cov.get_coverage());
        $display(" (one seed is not meant to reach 100%% -- the number that");
        $display("  matters is the merged one from the whole regression)");
    end

endmodule
