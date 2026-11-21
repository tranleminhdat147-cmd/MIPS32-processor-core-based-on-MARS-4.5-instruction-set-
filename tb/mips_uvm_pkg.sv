// =============================================================================
// mips_uvm_pkg.sv -- a small UVM layer on top of ../verif/mips_tb_pkg.sv
// -----------------------------------------------------------------------------
// Reused unchanged from ../verif/mips_tb_pkg.sv:
//   mips_instr, mips_prog_gen   -- the constrained-random program generator
//   mips_model                  -- the reference model
//
// New, the UVM part:
//   1. wb_item          (uvm_sequence_item)  one register write or one store
//   2. wb_monitor       (uvm_monitor)        sees each write, sends it out
//   3. mips_scoreboard  (uvm_scoreboard)     checks each write against the model
//   4. mips_base_test   (uvm_test)           builds it all, runs the program
//      + random_test, hazard_test, branch_test -- picked by +UVM_TESTNAME
//
//   test ── generates the program, loads it into the CPU, runs the model
//     │
//   [ CPU ] ── writes ──► wb_monitor ── analysis port ──► mips_scoreboard
//                                                           ▲
//                                              mips_model ──┘ (expected writes)
//
// Deliberately NOT here: agent, driver, sequencer. A CPU has no input bus to
// drive -- its stimulus is the program, loaded into memory before it runs.
// =============================================================================

package mips_uvm_pkg;

    import uvm_pkg::*;
    `include "uvm_macros.svh"

    import mips_tb_pkg::*;

    // -------------------------------------------------------------------------
    // 1. One write the CPU made
    // -------------------------------------------------------------------------
    // What travels from the monitor to the scoreboard. Not an instruction:
    // the scoreboard checks what the CPU WROTE, one write at a time.
    // `logic`, not `bit`, so an X from the CPU is not silently turned into 0.
    class wb_item extends uvm_sequence_item;

        bit          is_store;     // 0 = register write, 1 = store
        logic [7:0]  addr;         // register number, or memory address
        logic [31:0] data;

        `uvm_object_utils(wb_item)

        function new(string name = "wb_item");
            super.new(name);
        endfunction

        function string convert2string();
            return is_store ? $sformatf("MEM[%0d] = 0x%08h", addr, data)
                            : $sformatf("$%0d = 0x%08h", addr, data);
        endfunction

    endclass

    // -------------------------------------------------------------------------
    // 2. Monitor: watches the write signals, one item per write
    // -------------------------------------------------------------------------
    class wb_monitor extends uvm_monitor;

        `uvm_component_utils(wb_monitor)

        virtual wb_if                vif;
        uvm_analysis_port #(wb_item) ap;

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        function void build_phase(uvm_phase phase);
            ap = new("ap", this);
            if (!uvm_config_db #(virtual wb_if)::get(this, "", "vif", vif))
                `uvm_fatal("NOVIF", "no virtual interface for the monitor")
        endfunction

        // Sampled on the falling edge: the write-back and memory stage
        // outputs are stable then, and are exactly what gets written on the
        // next rising edge.
        task run_phase(uvm_phase phase);
            wb_item t;
            forever begin
                @(negedge vif.clk);
                // === 1 so the X's of the first cycles (no reset) are ignored;
                // writes to $0 are dropped by the register file, so skip them
                if (vif.regwrite === 1 && vif.rd != 0) begin
                    t          = wb_item::type_id::create("t");
                    t.is_store = 0;
                    t.addr     = vif.rd;
                    t.data     = vif.rdata;
                    ap.write(t);
                end
                if (vif.memwrite === 1) begin
                    t          = wb_item::type_id::create("t");
                    t.is_store = 1;
                    t.addr     = vif.maddr;
                    t.data     = vif.mdata;
                    ap.write(t);
                end
            end
        endtask

    endclass

    // -------------------------------------------------------------------------
    // 3. Scoreboard: each write must be the next one the model expects
    // -------------------------------------------------------------------------
    class mips_scoreboard extends uvm_scoreboard;

        `uvm_component_utils(mips_scoreboard)

        uvm_analysis_imp #(wb_item, mips_scoreboard) imp;

        mips_model    model;        // set by the test
        virtual wb_if vif;          // for the final-state check
        int unsigned  reg_ok = 0, mem_ok = 0;

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        function void build_phase(uvm_phase phase);
            imp = new("imp", this);
            if (!uvm_config_db #(virtual wb_if)::get(this, "", "vif", vif))
                `uvm_fatal("NOVIF", "no virtual interface for the scoreboard")
        endfunction

        // called by the monitor's analysis port, once per write
        function void write(wb_item t);
            if (t.is_store) check_store(t);
            else            check_reg(t);
        endfunction

        function void check_reg(wb_item t);
            reg_write_t exp;
            if (model.exp_reg_writes.size() == 0) begin
                `uvm_error("SB", $sformatf("DUT wrote %s, but no more register writes were expected",
                                           t.convert2string()))
                return;
            end
            exp = model.exp_reg_writes.pop_front();
            if (t.addr[4:0] !== exp.rd || t.data !== exp.data)
                `uvm_error("SB", $sformatf({"wrong register write\n",
                                            "    expected $%0d = 0x%08h   from [%0d] %s\n",
                                            "    DUT      %s"},
                                           exp.rd, exp.data, exp.pc, disasm(exp.instr),
                                           t.convert2string()))
            else begin
                reg_ok++;
                `uvm_info("SB", $sformatf("ok  %s   [%0d] %s", t.convert2string(),
                                          exp.pc, disasm(exp.instr)), UVM_HIGH)
            end
        endfunction

        function void check_store(wb_item t);
            mem_write_t exp;
            if (model.exp_mem_writes.size() == 0) begin
                `uvm_error("SB", $sformatf("DUT stored %s, but no more stores were expected",
                                           t.convert2string()))
                return;
            end
            exp = model.exp_mem_writes.pop_front();
            if (t.addr !== exp.addr || t.data !== exp.data)
                `uvm_error("SB", $sformatf({"wrong store\n",
                                            "    expected MEM[%0d] = 0x%08h   from [%0d] %s\n",
                                            "    DUT      %s"},
                                           exp.addr, exp.data, exp.pc, disasm(exp.instr),
                                           t.convert2string()))
            else begin
                mem_ok++;
                `uvm_info("SB", $sformatf("ok  %s   [%0d] %s", t.convert2string(),
                                          exp.pc, disasm(exp.instr)), UVM_HIGH)
            end
        endfunction

        // after the run: nothing still owed, all 32 registers and the whole
        // data memory equal to the model's, and no assertion failures
        function void check_phase(uvm_phase phase);
            if (model.exp_reg_writes.size() != 0 || model.exp_mem_writes.size() != 0)
                `uvm_error("SB", $sformatf("DUT still owes %0d register writes and %0d stores",
                                           model.exp_reg_writes.size(), model.exp_mem_writes.size()))

            for (int r = 1; r < 32; r++)
                if (vif.reg_value(r) !== model.regs[r])
                    `uvm_error("SB", $sformatf("end of test: $%0d = 0x%08h, expected 0x%08h",
                                               r, vif.reg_value(r), model.regs[r]))

            for (int a = 0; a < MEM_WORDS; a++)
                if (vif.mem_value(a) !== model.dmem[a])
                    `uvm_error("SB", $sformatf("end of test: MEM[%0d] = 0x%08h, expected 0x%08h",
                                               a, vif.mem_value(a), model.dmem[a]))

            // the bound assertion module counts its own failures
            if (assert_errors != 0)
                `uvm_error("ASSERT", $sformatf("%0d assertion failures", assert_errors))
        endfunction

        function void report_phase(uvm_phase phase);
            `uvm_info("SB", $sformatf("checked %0d register writes and %0d stores",
                                      reg_ok, mem_ok), UVM_LOW)
        endfunction

    endclass

    // -------------------------------------------------------------------------
    // 4. Tests
    // -------------------------------------------------------------------------
    // The base test builds the monitor and the scoreboard, and runs the
    // program. Each test only changes the generator's knobs. The checking is
    // identical in all of them, so a failure is always a DUT failure.
    class mips_base_test extends uvm_test;

        `uvm_component_utils(mips_base_test)

        wb_monitor      mon;
        mips_scoreboard sb;
        mips_model      model;
        mips_prog_gen   gen;
        virtual wb_if   vif;

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        // the only thing a test changes
        virtual function void set_knobs();
        endfunction

        function void build_phase(uvm_phase phase);
            mon   = wb_monitor::type_id::create("mon", this);
            sb    = mips_scoreboard::type_id::create("sb", this);
            model = new();
            gen   = new();
            sb.model = model;
            if (!uvm_config_db #(virtual wb_if)::get(this, "", "vif", vif))
                `uvm_fatal("NOVIF", "no virtual interface for the test")
            // stop after 5 errors instead of flooding the log
            uvm_report_server::get_server().set_max_quit_count(5);
        endfunction

        function void connect_phase(uvm_phase phase);
            mon.ap.connect(sb.imp);
        endfunction

        task run_phase(uvm_phase phase);
            int unsigned cycles = 0, timeout;

            phase.raise_objection(this);

            // ---- 1. program and starting state ----
            set_knobs();
            gen.build();
            model.imem = gen.prog;
            // random starting values, not zeros: a CPU that ignores an operand
            // still gives the right answer when every register holds 0
            foreach (model.regs[i]) model.regs[i] = (i == 0) ? 0 : $urandom;
            foreach (model.dmem[i]) model.dmem[i] = $urandom;

            // ---- 2. copy it into the CPU ----
            // #1 so this runs after the DUT's own initial blocks ($readmemb)
            #1;
            vif.load(model.imem, model.regs, model.dmem);

            // ---- 3. run the model: it lists every write the CPU must make ----
            while (!model.at_end() && model.steps < 200 + gen.length)
                model.step();
            `uvm_info("TEST", $sformatf("%0d instructions, expecting %0d register writes and %0d stores",
                                        model.steps, model.exp_reg_writes.size(),
                                        model.exp_mem_writes.size()), UVM_LOW)

            // ---- 4. run the CPU until the scoreboard has seen every write ----
            // worst case ~4 cycles per instruction (taken branch), so 10x is generous
            timeout = 10 * model.steps + 50;
            while ((model.exp_reg_writes.size() > 0 || model.exp_mem_writes.size() > 0) &&
                   cycles < timeout) begin
                @(negedge vif.clk);
                cycles++;
            end
            if (cycles >= timeout)
                `uvm_error("TEST", $sformatf("timeout after %0d cycles", cycles))

            // a few more cycles: any write now is an unexpected extra one
            repeat (10) @(negedge vif.clk);

            phase.drop_objection(this);
        endtask

    endclass

    // Balanced mix -- the generator's defaults.
    class random_test extends mips_base_test;
        `uvm_component_utils(random_test)
        function new(string name, uvm_component parent); super.new(name, parent); endfunction
    endclass

    // Lots of dependencies: small register pool, high reuse rate.
    // Keeps the hazard unit stalling almost continuously.
    class hazard_test extends mips_base_test;
        `uvm_component_utils(hazard_test)
        function new(string name, uvm_component parent); super.new(name, parent); endfunction
        function void set_knobs();
            gen.pool_size  = 3;
            gen.hazard_pct = 85;
            gen.w_alu = 70; gen.w_mem = 20; gen.w_branch = 8; gen.w_jump = 2;
        endfunction
    endclass

    // Lots of branches and jumps, branches forced taken often, and stalls
    // overlapping with them.
    class branch_test extends mips_base_test;
        `uvm_component_utils(branch_test)
        function new(string name, uvm_component parent); super.new(name, parent); endfunction
        function void set_knobs();
            gen.pool_size  = 3;
            gen.hazard_pct = 80;
            gen.taken_pct  = 70;
            gen.w_alu = 40; gen.w_mem = 10; gen.w_branch = 35; gen.w_jump = 15;
            gen.min_len = 100; gen.max_len = 200;
        endfunction
    endclass

endpackage
