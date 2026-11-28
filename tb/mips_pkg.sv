// =============================================================================
// mips_pkg.sv -- everything the testbench needs, in one package
// -----------------------------------------------------------------------------
//   mips_instr          one random instruction: fields + the rules every
//                       instruction must follow
//     random_instr      balanced mix                (child: the parent's defaults)
//     hazard_instr      heavy register reuse        (child: overrides constraints)
//     branch_instr      many taken branches/jumps   (child: overrides constraints)
//   mips_scoreboard     the reference model + the checks
//   mips_test           picks the child, builds the program, runs it
//
// The touch of UVM: the UVM factory decides which child is generated
// (+TEST=random|hazard|branch), plus phases, one objection and `uvm_error.
//
// The ISA this model follows (this design's, not textbook MIPS):
//   PC counts in words (PC+1); branch target = PC+1 + sign-extended imm;
//   jump target = {upper 6 bits of PC+1, instr[25:0]}; memory is word-indexed
//   (address[7:0]); mul keeps the low 32 bits; unknown R-type functs write 0.
// =============================================================================

package mips_pkg;

    import uvm_pkg::*;
    `include "uvm_macros.svh"

    // -------------------------------------------------------------------------
    // ISA constants (from control_unit.v and alu.v)
    // -------------------------------------------------------------------------
    localparam bit [5:0] OP_RTYPE = 6'h00, OP_MUL = 6'h1C,
                         OP_ADDI  = 6'h08, OP_ANDI = 6'h0C, OP_ORI = 6'h0D,
                         OP_XORI  = 6'h0E, OP_SLTI = 6'h0A,
                         OP_LW    = 6'h23, OP_SW   = 6'h2B,
                         OP_BEQ   = 6'h04, OP_BNE  = 6'h05, OP_J   = 6'h02;

    localparam bit [5:0] FN_SLL = 6'h00, FN_SRL = 6'h02, FN_MUL = 6'h03,
                         FN_ADD = 6'h20, FN_SUB = 6'h22, FN_AND = 6'h24,
                         FN_OR  = 6'h25, FN_XOR = 6'h26, FN_NOR = 6'h27,
                         FN_SLT = 6'h2A;

    localparam int MEM_WORDS = 256;   // IMEM and data memory size
    localparam int WARMUP    = 4;     // no reset: pipeline is X for a few cycles

    // the bound assertion module counts its failures here
    int unsigned assert_errors = 0;

    // instruction word -> text, for error messages
    function automatic string disasm(bit [31:0] w);
        bit [4:0] rs = w[25:21], rt = w[20:16], rd = w[15:11], sh = w[10:6];
        int       imm = $signed(w[15:0]);
        if (w == 32'h0) return "nop";
        case (w[31:26])
            OP_RTYPE: case (w[5:0])
                FN_ADD: return $sformatf("add  $%0d, $%0d, $%0d", rd, rs, rt);
                FN_SUB: return $sformatf("sub  $%0d, $%0d, $%0d", rd, rs, rt);
                FN_AND: return $sformatf("and  $%0d, $%0d, $%0d", rd, rs, rt);
                FN_OR : return $sformatf("or   $%0d, $%0d, $%0d", rd, rs, rt);
                FN_NOR: return $sformatf("nor  $%0d, $%0d, $%0d", rd, rs, rt);
                FN_XOR: return $sformatf("xor  $%0d, $%0d, $%0d", rd, rs, rt);
                FN_SLT: return $sformatf("slt  $%0d, $%0d, $%0d", rd, rs, rt);
                FN_MUL: return $sformatf("mul  $%0d, $%0d, $%0d", rd, rs, rt);
                FN_SLL: return $sformatf("sll  $%0d, $%0d, %0d",  rd, rt, sh);
                FN_SRL: return $sformatf("srl  $%0d, $%0d, %0d",  rd, rt, sh);
                default: return $sformatf("r-type funct=0x%02h", w[5:0]);
            endcase
            OP_MUL : return $sformatf("mul  $%0d, $%0d, $%0d", rd, rs, rt);
            OP_ADDI: return $sformatf("addi $%0d, $%0d, %0d", rt, rs, imm);
            OP_SLTI: return $sformatf("slti $%0d, $%0d, %0d", rt, rs, imm);
            OP_ANDI: return $sformatf("andi $%0d, $%0d, 0x%04h", rt, rs, w[15:0]);
            OP_ORI : return $sformatf("ori  $%0d, $%0d, 0x%04h", rt, rs, w[15:0]);
            OP_XORI: return $sformatf("xori $%0d, $%0d, 0x%04h", rt, rs, w[15:0]);
            OP_LW  : return $sformatf("lw   $%0d, %0d($%0d)", rt, imm, rs);
            OP_SW  : return $sformatf("sw   $%0d, %0d($%0d)", rt, imm, rs);
            OP_BEQ : return $sformatf("beq  $%0d, $%0d, %0d", rs, rt, imm);
            OP_BNE : return $sformatf("bne  $%0d, $%0d, %0d", rs, rt, imm);
            OP_J   : return $sformatf("j    %0d", w[25:0]);
            default: return $sformatf("unknown opcode 0x%02h (nop)", w[31:26]);
        endcase
    endfunction

    typedef enum { K_RTYPE, K_SHIFT, K_ITYPE, K_LW, K_SW, K_BEQ, K_BNE, K_JUMP } kind_e;

    // one expected write: "the instruction at <pc> writes <data> to ..."
    typedef struct { int unsigned pc; bit [31:0] instr; bit [4:0] rd;   bit [31:0] data; } reg_write_t;
    typedef struct { int unsigned pc; bit [31:0] instr; bit [7:0] addr; bit [31:0] data; } mem_write_t;

    // =========================================================================
    // 1. The base class: one random instruction
    // =========================================================================
    // c_mix, c_hazard and c_taken are the knobs: a child replaces one by
    // declaring a constraint with the SAME NAME. Every other constraint is a
    // legality rule, lives only here, and so applies to all three children.
    class mips_instr extends uvm_object;

        rand kind_e     kind;
        rand bit [4:0]  rs, rt, rd, shamt;
        rand bit [15:0] imm;
        rand bit [5:0]  funct, iop;
        rand bit        use_prev_rs, use_prev_rt;   // read the last result: a hazard
        rand bit        make_equal;                 // rs == rt: BEQ taken, BNE not

        // set by the test before each randomize()
        bit [4:0]    pool[];      // registers this program may use
        bit [4:0]    prev_dst;    // register the previous instruction wrote
        int unsigned idx;         // this instruction's address
        int unsigned max_fwd;     // furthest legal forward branch/jump

        // program shape, set by each child in new()
        int unsigned pool_size = 5;
        int unsigned min_len   = 30, max_len = 150;

        `uvm_object_utils(mips_instr)
        function new(string name = "mips_instr");
            super.new(name);
        endfunction

        // ---- knobs: a child overrides these by name ----
        constraint c_mix {
            kind dist { K_RTYPE := 27, K_SHIFT := 13, K_ITYPE := 13,
                        K_LW    := 10, K_SW    := 10,
                        K_BEQ   := 8,  K_BNE   := 8,  K_JUMP := 6 };
        }
        constraint c_hazard {
            use_prev_rs dist { 1 := 40, 0 := 60 };
            use_prev_rt dist { 1 := 40, 0 := 60 };
        }
        constraint c_taken { make_equal dist { 1 := 40, 0 := 60 }; }

        // ---- legality: the same for every child ----
        constraint c_rs {
            if (use_prev_rs && prev_dst != 0) rs == prev_dst;
            else                              rs inside {pool};
        }
        constraint c_rt {
            if (kind inside {K_BEQ, K_BNE} && make_equal) rt == rs;
            else if (use_prev_rt && prev_dst != 0)        rt == prev_dst;
            else                                          rt inside {pool};
        }
        constraint c_rd { rd inside {pool}; }       // never $0: that write is dropped
        constraint c_funct {
            if      (kind == K_RTYPE) funct inside {FN_ADD, FN_SUB, FN_AND, FN_OR,
                                                    FN_NOR, FN_XOR, FN_SLT, FN_MUL};
            else if (kind == K_SHIFT) funct inside {FN_SLL, FN_SRL};
            else                      funct == FN_ADD;
        }
        constraint c_iop {
            if (kind == K_ITYPE) iop inside {OP_ADDI, OP_ANDI, OP_ORI, OP_XORI, OP_SLTI};
            else                 iop == OP_ADDI;
        }
        constraint c_imm {            // corner immediates weighted up
            if (kind == K_ITYPE)
                imm dist { 16'hFFFF := 15, 16'h8000 := 15, 16'h7FFF := 15,
                           16'h0000 := 15, [1:15] := 100, [16:65535] := 60 };
            else if (kind inside {K_LW, K_SW})  imm inside {[0:63]};
            else if (kind inside {K_BEQ, K_BNE}) imm inside {[0:max_fwd]};   // forward only
            else                                 imm == 0;
        }
        constraint c_shamt { if (kind == K_SHIFT) shamt inside {[0:31]}; else shamt == 0; }

        function bit [31:0] encode();
            case (kind)
                K_RTYPE: return {OP_RTYPE, rs,   rt, rd, 5'd0,  funct};
                K_SHIFT: return {OP_RTYPE, 5'd0, rt, rd, shamt, funct};
                K_ITYPE: return {iop,      rs,   rt, imm};
                K_LW   : return {OP_LW,    rs,   rt, imm};
                K_SW   : return {OP_SW,    rs,   rt, imm};
                K_BEQ  : return {OP_BEQ,   rs,   rt, imm};
                K_BNE  : return {OP_BNE,   rs,   rt, imm};
                K_JUMP : return {OP_J,     26'(idx + 1 + (max_fwd > 3 ? 3 : max_fwd))};
                default: return 32'h0;
            endcase
        endfunction

        // the register this instruction writes (0 = none)
        function bit [4:0] dest();
            case (kind)
                K_RTYPE, K_SHIFT: return rd;
                K_ITYPE, K_LW:    return rt;
                default:          return 5'd0;
            endcase
        endfunction

    endclass

    // =========================================================================
    // 2. The three children: one kind of program each
    // =========================================================================
    class random_instr extends mips_instr;       // the parent's defaults
        `uvm_object_utils(random_instr)
        function new(string name = "random_instr"); super.new(name); endfunction
    endclass

    // small register pool + high reuse: the hazard unit stalls almost constantly
    class hazard_instr extends mips_instr;
        `uvm_object_utils(hazard_instr)
        function new(string name = "hazard_instr");
            super.new(name);
            pool_size = 3;
        endfunction
        constraint c_mix {
            kind dist { K_RTYPE := 35, K_SHIFT := 17, K_ITYPE := 17,
                        K_LW    := 10, K_SW    := 10,
                        K_BEQ   := 4,  K_BNE   := 4,  K_JUMP := 2 };
        }
        constraint c_hazard {
            use_prev_rs dist { 1 := 85, 0 := 15 };
            use_prev_rt dist { 1 := 85, 0 := 15 };
        }
    endclass

    // many branches, mostly taken, overlapping stalls: bug 1 and bug 2 territory
    class branch_instr extends mips_instr;
        `uvm_object_utils(branch_instr)
        function new(string name = "branch_instr");
            super.new(name);
            pool_size = 3;
            min_len   = 100;
            max_len   = 200;
        endfunction
        constraint c_mix {
            kind dist { K_RTYPE := 20, K_SHIFT := 10, K_ITYPE := 10,
                        K_LW    := 5,  K_SW    := 5,
                        K_BEQ   := 17, K_BNE   := 17, K_JUMP := 15 };
        }
        constraint c_hazard {
            use_prev_rs dist { 1 := 80, 0 := 20 };
            use_prev_rt dist { 1 := 80, 0 := 20 };
        }
        constraint c_taken { make_equal dist { 1 := 70, 0 := 30 }; }
    endclass

    // =========================================================================
    // 3. Scoreboard: the reference model and every check
    // =========================================================================
    class mips_scoreboard extends uvm_scoreboard;

        `uvm_component_utils(mips_scoreboard)

        virtual wb_if vif;

        // the reference CPU (no pipeline): the test fills these, then predict()
        bit [31:0]   imem [MEM_WORDS];
        bit [31:0]   regs [32];
        bit [31:0]   dmem [MEM_WORDS];
        bit [31:0]   pc = 0;
        int unsigned steps = 0;

        // every write the CPU must make, in program order
        reg_write_t  exp_reg[$];
        mem_write_t  exp_mem[$];

        int unsigned reg_ok = 0, mem_ok = 0;

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        function void build_phase(uvm_phase phase);
            if (!uvm_config_db #(virtual wb_if)::get(this, "", "vif", vif))
                `uvm_fatal("NOVIF", "no virtual interface for the scoreboard")
        endfunction

        // ---- the model ----

        // run the whole program before the CPU starts; fills exp_reg / exp_mem
        function void predict(int unsigned max_steps);
            while (!at_end() && steps < max_steps) step();
        endfunction

        // a program ends with "j ." (a jump to itself)
        function bit at_end();
            bit [31:0] w = imem[pc[7:0]];
            return (w[31:26] == OP_J) && (w[25:0] == pc[25:0]);
        endfunction

        function void step();
            bit [31:0] w    = imem[pc[7:0]];
            bit [4:0]  rs   = w[25:21], rt = w[20:16], rd = w[15:11], sh = w[10:6];
            bit [31:0] a    = regs[rs];
            bit [31:0] b    = regs[rt];
            bit [31:0] simm = {{16{w[15]}}, w[15:0]};
            bit [31:0] zimm = {16'h0, w[15:0]};
            bit [31:0] addr = a + simm;
            bit [31:0] next_pc = pc + 1;
            bit        writes_reg = 0;
            bit [4:0]  dst;
            bit [31:0] result;

            case (w[31:26])
                OP_RTYPE: begin
                    writes_reg = 1;  dst = rd;
                    case (w[5:0])
                        FN_ADD : result = a + b;
                        FN_SUB : result = a - b;
                        FN_AND : result = a & b;
                        FN_OR  : result = a | b;
                        FN_NOR : result = ~(a | b);
                        FN_XOR : result = a ^ b;
                        FN_SLT : result = ($signed(a) < $signed(b)) ? 1 : 0;
                        FN_SLL : result = b << sh;
                        FN_SRL : result = b >> sh;
                        FN_MUL : result = a * b;      // low 32 bits, same signed or not
                        default: result = 0;
                    endcase
                end
                OP_MUL : begin writes_reg = 1; dst = rd; result = a * b;    end
                OP_ADDI: begin writes_reg = 1; dst = rt; result = a + simm; end
                OP_ANDI: begin writes_reg = 1; dst = rt; result = a & zimm; end
                OP_ORI : begin writes_reg = 1; dst = rt; result = a | zimm; end
                OP_XORI: begin writes_reg = 1; dst = rt; result = a ^ zimm; end
                OP_SLTI: begin writes_reg = 1; dst = rt;
                               result = ($signed(a) < $signed(simm)) ? 1 : 0; end
                OP_LW  : begin writes_reg = 1; dst = rt; result = dmem[addr[7:0]]; end
                OP_SW  : begin
                    dmem[addr[7:0]] = b;
                    exp_mem.push_back('{pc: pc, instr: w, addr: addr[7:0], data: b});
                end
                OP_BEQ : if (a == b) next_pc = pc + 1 + simm;
                OP_BNE : if (a != b) next_pc = pc + 1 + simm;
                OP_J   : next_pc = {next_pc[31:26], w[25:0]};
                default: ;                            // unknown opcode: nothing
            endcase

            if (writes_reg && dst != 0) begin         // $0 writes are dropped by the DUT
                regs[dst] = result;
                exp_reg.push_back('{pc: pc, instr: w, rd: dst, data: result});
            end
            pc = next_pc;
            steps++;
        endfunction

        // ---- the checks ----

        // Watch the CPU's writes on the falling edge (stable, and about to be
        // written). Each one must be the next one the model expects.
        task run_phase(uvm_phase phase);
            forever begin
                @(negedge vif.clk);
                // === so the X's of the first cycles (no reset) are skipped
                if (vif.regwrite === 1 && vif.rd != 0) check_reg(vif.rd, vif.rdata);
                if (vif.memwrite === 1)                check_store(vif.maddr, vif.mdata);
            end
        endtask

        function void check_reg(logic [4:0] rd, logic [31:0] data);
            reg_write_t exp;
            if (exp_reg.size() == 0) begin
                `uvm_error("SB", $sformatf("DUT wrote $%0d = 0x%08h, but no more register writes were expected", rd, data))
                return;
            end
            exp = exp_reg.pop_front();
            if (rd !== exp.rd || data !== exp.data)
                `uvm_error("SB", $sformatf("wrong register write\n    expected $%0d = 0x%08h   from [%0d] %s\n    DUT      $%0d = 0x%08h",
                                           exp.rd, exp.data, exp.pc, disasm(exp.instr), rd, data))
            else begin
                reg_ok++;
                `uvm_info("SB", $sformatf("ok  $%0d = 0x%08h   [%0d] %s", rd, data, exp.pc, disasm(exp.instr)), UVM_HIGH)
            end
        endfunction

        function void check_store(logic [7:0] addr, logic [31:0] data);
            mem_write_t exp;
            if (exp_mem.size() == 0) begin
                `uvm_error("SB", $sformatf("DUT stored MEM[%0d] = 0x%08h, but no more stores were expected", addr, data))
                return;
            end
            exp = exp_mem.pop_front();
            if (addr !== exp.addr || data !== exp.data)
                `uvm_error("SB", $sformatf("wrong store\n    expected MEM[%0d] = 0x%08h   from [%0d] %s\n    DUT      MEM[%0d] = 0x%08h",
                                           exp.addr, exp.data, exp.pc, disasm(exp.instr), addr, data))
            else begin
                mem_ok++;
                `uvm_info("SB", $sformatf("ok  MEM[%0d] = 0x%08h   [%0d] %s", addr, data, exp.pc, disasm(exp.instr)), UVM_HIGH)
            end
        endfunction

        // after the run: nothing owed, final state equal, no assertion failures
        function void check_phase(uvm_phase phase);
            if (exp_reg.size() != 0 || exp_mem.size() != 0)
                `uvm_error("SB", $sformatf("DUT still owes %0d register writes and %0d stores",
                                           exp_reg.size(), exp_mem.size()))
            for (int r = 1; r < 32; r++)
                if (vif.reg_value(r) !== regs[r])
                    `uvm_error("SB", $sformatf("end of test: $%0d = 0x%08h, expected 0x%08h",
                                               r, vif.reg_value(r), regs[r]))
            for (int a = 0; a < MEM_WORDS; a++)
                if (vif.mem_value(a) !== dmem[a])
                    `uvm_error("SB", $sformatf("end of test: MEM[%0d] = 0x%08h, expected 0x%08h",
                                               a, vif.mem_value(a), dmem[a]))
            if (assert_errors != 0)
                `uvm_error("ASSERT", $sformatf("%0d assertion failures", assert_errors))
        endfunction

        function void report_phase(uvm_phase phase);
            `uvm_info("SB", $sformatf("checked %0d register writes and %0d stores", reg_ok, mem_ok), UVM_LOW)
        endfunction

    endclass

    // =========================================================================
    // 4. The test: picks the child, builds the program, runs it
    // =========================================================================
    class mips_test extends uvm_test;

        `uvm_component_utils(mips_test)

        mips_scoreboard sb;
        virtual wb_if   vif;
        string          kind = "random";
        int unsigned    length;

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        function void build_phase(uvm_phase phase);
            // +TEST picks which child the factory hands out as a mips_instr
            void'($value$plusargs("TEST=%s", kind));
            case (kind)
                "random": mips_instr::type_id::set_type_override(random_instr::get_type());
                "hazard": mips_instr::type_id::set_type_override(hazard_instr::get_type());
                "branch": mips_instr::type_id::set_type_override(branch_instr::get_type());
                default : `uvm_fatal("TEST", $sformatf("unknown +TEST=%s (random, hazard or branch)", kind))
            endcase

            sb = mips_scoreboard::type_id::create("sb", this);
            if (!uvm_config_db #(virtual wb_if)::get(this, "", "vif", vif))
                `uvm_fatal("NOVIF", "no virtual interface for the test")
            uvm_report_server::get_server().set_max_quit_count(5);   // stop after 5 errors
        endfunction

        // one random program into sb.imem, ending with "j ."
        function void build_program();
            mips_instr  ins = mips_instr::type_id::create("ins");   // the child, via the factory
            bit [4:0]   q[$];
            bit [4:0]   prev_dst = 0;
            int unsigned room;

            // pick pool_size distinct registers from $1..$31
            while (q.size() < ins.pool_size) begin
                bit [4:0] r = 5'(1 + $urandom_range(30));
                if (!(r inside {q})) q.push_back(r);
            end
            ins.pool = new[q.size()];
            foreach (q[i]) ins.pool[i] = q[i];

            length = ins.min_len + $urandom_range(ins.max_len - ins.min_len);
            foreach (sb.imem[i]) sb.imem[i] = 32'h0;

            for (int i = 0; i < int'(length); i++) begin
                room         = length - i - 1;
                ins.prev_dst = prev_dst;
                ins.idx      = i;
                ins.max_fwd  = (room > 5) ? 5 : room;    // never jump past the end
                if (!ins.randomize())
                    `uvm_fatal("GEN", $sformatf("randomize() failed at instruction %0d", i))
                sb.imem[i] = ins.encode();
                prev_dst   = ins.dest();
            end
            sb.imem[length] = {OP_J, 26'(length)};      // end marker: "j ."

            `uvm_info("TEST", $sformatf("+TEST=%s -> %s, %0d instructions",
                                        kind, ins.get_type_name(), length), UVM_LOW)
        endfunction

        task run_phase(uvm_phase phase);
            int unsigned cycles = 0, timeout;

            phase.raise_objection(this);

            // 1. program, and random starting state (zeros would hide a CPU
            //    that ignores an operand)
            build_program();
            foreach (sb.regs[i]) sb.regs[i] = (i == 0) ? 0 : $urandom;
            foreach (sb.dmem[i]) sb.dmem[i] = $urandom;

            // 2. copy it into the CPU; #1 so it lands after IMEM.v's $readmemb
            #1;
            vif.load(sb.imem, sb.regs, sb.dmem);

            // 3. the model runs the program and lists every write
            sb.predict(200 + length);
            `uvm_info("TEST", $sformatf("expecting %0d register writes and %0d stores",
                                        sb.exp_reg.size(), sb.exp_mem.size()), UVM_LOW)

            // 4. run the CPU until the scoreboard has seen every write
            //    (worst case ~4 cycles per instruction, so 10x is generous)
            timeout = 10 * sb.steps + 50;
            while ((sb.exp_reg.size() > 0 || sb.exp_mem.size() > 0) && cycles < timeout) begin
                @(negedge vif.clk);
                cycles++;
            end
            if (cycles >= timeout)
                `uvm_error("TEST", $sformatf("timeout after %0d cycles", cycles))

            repeat (10) @(negedge vif.clk);   // any write now is an extra one

            phase.drop_objection(this);
        endtask

    endclass

endpackage
