// =============================================================================
// tb_top.sv -- clock, DUT, write interface, bound assertions + coverage, run_test
// -----------------------------------------------------------------------------
//   +TEST=random | hazard | branch    which kind of program (default: random)
//   -sv_seed <n>                      the random seed
//   +UVM_VERBOSITY=UVM_HIGH           print every write that passed
// =============================================================================

module tb_top;

    import uvm_pkg::*;
    `include "uvm_macros.svh"
    import mips_pkg::*;

    logic clk = 0;
    always #5 clk = ~clk;

    // debug ports of mip_datapath (only the write-back ones are used)
    wire [7:0]  Address_IF;
    wire [31:0] instruct_ID, rs_data_ID, rt_data_ID, IMM_ID;
    wire        Stall, Flush_idex, Flush_ifid, Flush_exmem, BRANCH_SEL, JUMP_ID;
    wire [31:0] A_ALU_EX, B_ALU_EX;
    wire        ZERO_EX;
    wire [31:0] alu_result_MEM, dmem_data_MEM, alu_result_WB;
    wire [4:0]  rd_REG_WB;
    wire        regwrite_WB;

    mip_datapath dut (.*);

    // 11 SVA rules and the covergroup, attached without editing the RTL
    bind mip_datapath mips_assertions u_assertions (.*);
    bind mip_datapath mips_coverage   u_coverage   (.*);

    // the write signals the scoreboard watches
    wb_if wb (clk);
    assign wb.regwrite = regwrite_WB;
    assign wb.rd       = rd_REG_WB;
    assign wb.rdata    = alu_result_WB;
    assign wb.memwrite = dut.memwrite_mem;
    assign wb.maddr    = dut.alu_result_mem_internal[7:0];
    assign wb.mdata    = dut.rt_data_mem;

    // test_passed is a module variable so run.do can `examine` it. It is set
    // before $finish, so run_test() must not call $finish itself.
    bit test_passed = 0;

    initial begin
        uvm_report_server svr;

        uvm_config_db #(virtual wb_if)::set(null, "*", "vif", wb);
        uvm_root::get().finish_on_completion = 0;
        run_test("mips_test");

        svr = uvm_report_server::get_server();
        test_passed = (svr.get_severity_count(UVM_ERROR) == 0 &&
                       svr.get_severity_count(UVM_FATAL) == 0);
        $display("------------------------------------------------------------");
        $display(" TEST %s", test_passed ? "PASSED" : "FAILED");
        $display("------------------------------------------------------------");
        $finish;
    end

endmodule
