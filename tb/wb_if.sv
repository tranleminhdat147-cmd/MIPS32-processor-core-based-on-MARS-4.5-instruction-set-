// =============================================================================
// wb_if.sv -- what the CPU writes, plus a backdoor into its memories
// -----------------------------------------------------------------------------
// The monitor watches the write signals. The test uses the backdoor
// functions to load the program and read the final state.
// =============================================================================

interface wb_if (input logic clk);

    import mips_tb_pkg::MEM_WORDS;

    // ---- a register write (write-back stage) ----
    logic        regwrite;
    logic [4:0]  rd;
    logic [31:0] rdata;

    // ---- a store (memory stage) ----
    logic        memwrite;
    logic [7:0]  maddr;
    logic [31:0] mdata;

    // ---- backdoor ----
    // A CPU has no input bus: its stimulus is the PROGRAM, written straight
    // into instruction memory before it runs. That is why this testbench has
    // no driver and no agent. Classes cannot reach into the design hierarchy,
    // so these functions do it for them.
    // (They name tb_top.dut directly, so this interface only works in tb_top.)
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
