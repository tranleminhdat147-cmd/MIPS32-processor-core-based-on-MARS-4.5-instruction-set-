// =============================================================================
// tb_top.sv -- UVM testbench for mip_datapath
// -----------------------------------------------------------------------------
// The static part: clock, DUT, the write interface, the bound assertions and
// coverage (reused from ../verif/), then run_test() hands over to UVM.
//
//   +UVM_TESTNAME=random_test | hazard_test | branch_test   (default: random_test)
//   -sv_seed <n>                                            the random seed
//   +UVM_VERBOSITY=UVM_HIGH                                 print every checked write
// =============================================================================

module tb_top;

    import uvm_pkg::*;
    `include "uvm_macros.svh"
    import mips_uvm_pkg::*;

    // -------------------------------------------------------------------------
    // DUT
    // -------------------------------------------------------------------------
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

    // same assertions and coverage as ../verif/, attached without editing the RTL
    bind mip_datapath mips_assertions u_assertions (.*);
    bind mip_datapath mips_coverage   u_coverage   (.*);

    // -------------------------------------------------------------------------
    // The write interface the monitor watches
    // -------------------------------------------------------------------------
    wb_if wb (clk);

    assign wb.regwrite = regwrite_WB;
    assign wb.rd       = rd_REG_WB;
    assign wb.rdata    = alu_result_WB;
    assign wb.memwrite = dut.memwrite_mem;
    assign wb.maddr    = dut.alu_result_mem_internal[7:0];
    assign wb.mdata    = dut.rt_data_mem;

    // -------------------------------------------------------------------------
    // Hand over to UVM, then record the verdict
    // -------------------------------------------------------------------------
    // test_passed is a module variable so run.do can `examine` it (run.do
    // cannot look inside a class).
    //
    // It must be set BEFORE $finish. run.do runs with -onfinish stop and reads
    // test_passed straight after; a `final` block would only run later, at
    // `quit -sim`, so every run would read 0 and count as failed.
    // So run_test() is told not to call $finish itself.
    bit test_passed = 0;

    initial begin
        uvm_report_server svr;

        uvm_config_db #(virtual wb_if)::set(null, "*", "vif", wb);
        uvm_root::get().finish_on_completion = 0;
        run_test("random_test");

        svr = uvm_report_server::get_server();
        test_passed = (svr.get_severity_count(UVM_ERROR) == 0 &&
                       svr.get_severity_count(UVM_FATAL) == 0);
        $display("------------------------------------------------------------");
        $display(" TEST %s", test_passed ? "PASSED" : "FAILED");
        $display("------------------------------------------------------------");
        $finish;
    end

endmodule
