// =============================================================================
// wb_if.sv -- the CPU's write signals, plus a backdoor into its memories
// -----------------------------------------------------------------------------
// The scoreboard watches the write signals. The test uses load() to put the
// program into the CPU; the scoreboard reads the final state with
// reg_value() / mem_value(). Classes cannot reach into the design, so these
// functions do it for them. They name tb_top.dut, so this only works in tb_top.
//
// Compiled BEFORE mips_pkg (the package holds `virtual wb_if` handles), so it
// cannot import the package: MEM_WORDS is repeated here.
// =============================================================================

interface wb_if (input logic clk);

    localparam int MEM_WORDS = 256;

    // a register write (write-back stage)
    logic        regwrite;
    logic [4:0]  rd;
    logic [31:0] rdata;

    // a store (memory stage)
    logic        memwrite;
    logic [7:0]  maddr;
    logic [31:0] mdata;

    function automatic void load(bit [31:0] imem [MEM_WORDS],
                                 bit [31:0] regs [32],
                                 bit [31:0] dmem [MEM_WORDS]);
        foreach (imem[i]) tb_top.dut.U_INSTRUCTION_MEM.rom[i] = imem[i];
        foreach (regs[i]) tb_top.dut.U_REG_FILE.registers[i]  = regs[i];
        foreach (dmem[i]) tb_top.dut.U_DATA_MEM.memory[i]     = dmem[i];
    endfunction

    function automatic logic [31:0] reg_value(int r);
        return tb_top.dut.U_REG_FILE.registers[r];
    endfunction

    function automatic logic [31:0] mem_value(int a);
        return tb_top.dut.U_DATA_MEM.memory[a];
    endfunction

endinterface
