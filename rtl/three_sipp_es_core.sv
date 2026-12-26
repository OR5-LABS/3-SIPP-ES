// ============================================================================
// three_sipp_es_core.sv — "3-SIPP-ES": RV32IM_Zicsr with capability bounds and
// saturating / dot-product / multiply-accumulate instructions.
//
//   F : three_sipp_fetch (synchronous instruction memory, BTB + gshare + return stack)
//   X : decode, register read, ALU, branch resolve, CSR/trap, capability check,
//       data-memory address phase
//   W : load data, multiply sum, custom units, register writeback
//   Divides run beside the pipeline: independent instructions keep retiring, and the
//   quotient is written back out of order through a free W slot.
//
// Custom-0 (opcode 0x0B):
//   funct3=0 funct7=0  BDOT    rd = sum of four signed int8 products
//   funct3=0 funct7=1  BSAT    rd = signed saturating rs1 + rs2
//   funct3=1 funct7=0  BSETBND cap_base = rs1, cap_len = rs2, rd = old base
//   funct3=1 funct7=1  BCHKB   rd = 1 if the byte at rs1 is inside [base, base+len)
//   funct3=2           BRED    rd = sum of the int8 lanes of rs1 enabled by rs2[3:0]
//   funct3=3           BMAC    rd = rd + rs1*rs2 (low 32 bits)
//   Other custom-0 encodings are illegal instructions.
//
// The capability {base, len} bounds every load and store. A violation suppresses the
// access and jumps to TRAP_VECTOR; it has priority over a misaligned-address trap and
// does not touch the machine-mode trap CSRs. Machine mode only; no interrupts.
// ============================================================================
`include "three_sipp_esr_pkg.sv"

module three_sipp_es_core
  import three_sipp_esr_pkg::*;
#(
  parameter logic [XLEN-1:0] TRAP_VECTOR = 32'h0000_0004, // capability-fault handler
  parameter logic [XLEN-1:0] RESET_PC    = 32'h0000_0000,
  parameter bit              BPRED       = 1'b1,
  parameter int unsigned     BHT_BITS    = 8,
  parameter int unsigned     BTB_BITS    = 7
)(
  input  logic              clk,
  input  logic              rst,
  // Memories are read synchronously: address in one cycle, data in the next.
  output logic [XLEN-1:0]   imem_addr,
  input  logic [XLEN-1:0]   imem_rdata,
  output logic [XLEN-1:0]   dmem_addr,
  output logic              dmem_re,
  output logic              dmem_we,
  output logic [3:0]        dmem_be,
  output logic [XLEN-1:0]   dmem_wdata,
  input  logic [XLEN-1:0]   dmem_rdata,
  // retire trace, one event per retired instruction
  output logic              retire_valid,
  output logic [XLEN-1:0]   retire_pc,
  output logic [XLEN-1:0]   retire_instr,
  output logic              retire_rd_we,
  output logic [4:0]        retire_rd,
  output logic [XLEN-1:0]   retire_rd_val
  ,
  output logic              cap_fault_o,        // pulse: capability violation
  output logic [XLEN-1:0]   cap_fault_addr_o    // address of the last violation
);
  localparam logic [6:0] OP_CUSTOM0 = 7'b0001011;

  // ==========================================================================
  // Pipeline control
  // ==========================================================================
  logic            x_stall;            // X keeps its instruction
  logic            w_busy;             // W needs another cycle
  logic            rdr_q;              // registered redirect: flushes F and X
  logic [XLEN-1:0] rdr_tgt_q;
  logic            dbg_freeze, dbg_mode;

  // ==========================================================================
  // F
  // ==========================================================================
  logic            fx_valid, x_comp, x_ptaken;
  logic [XLEN-1:0] f_pc, x_pc, x_instr, x_ptarget;
  logic            upd_en, upd_cond, upd_taken, upd_call, upd_ret;
  logic [XLEN-1:0] upd_target, x_seq;

  three_sipp_fetch #(.RESET_PC(RESET_PC), .RVC(1'b0), .BPRED(BPRED),
                     .BHT_BITS(BHT_BITS), .BTB_BITS(BTB_BITS)) u_fetch (
    .clk, .rst, .imem_addr, .imem_rdata,
    .hold(x_stall), .freeze(dbg_freeze), .rdr(rdr_q), .rdr_tgt(rdr_tgt_q), .f_pc,
    .x_valid(fx_valid), .x_pc, .x_instr, .x_comp, .x_ptaken, .x_ptarget,
    .upd_en, .upd_cond, .upd_taken, .upd_call, .upd_ret, .upd_target, .upd_seq(x_seq));

  wire x_v = fx_valid && !rdr_q;       // X holds a right-path instruction

  // ==========================================================================
  // X : decode
  // ==========================================================================
  wire [6:0] opcode = x_instr[6:0];
  wire [4:0] rd     = x_instr[11:7];
  wire [2:0] funct3 = x_instr[14:12];
  wire [4:0] rs1    = x_instr[19:15];
  wire [4:0] rs2    = x_instr[24:20];
  wire [6:0] funct7 = x_instr[31:25];

  logic [XLEN-1:0] imm_i, imm_s, imm_b, imm_u, imm_j;
  three_sipp_esr_immgen u_imm (.instr(x_instr), .imm_i, .imm_s, .imm_b, .imm_u, .imm_j);

  logic legal, is_lui, is_auipc, is_jal, is_jalr, is_branch, is_load, is_store;
  logic is_mul, is_div, is_custom, is_fencei, wr_rd;
  logic is_csr, is_ecall, is_mret;
  logic is_ebreak;
  logic uses1, uses2;                  // operands needed in X
  logic [2:0] alu_f3;                  // ALU function (funct3 encoding), alt = SUB / SRA
  logic       alu_alt;

  always_comb begin
    legal = 1'b1; wr_rd = 1'b0; uses1 = 1'b0; uses2 = 1'b0; alu_f3 = 3'b000; alu_alt = 1'b0;
    is_lui = 1'b0; is_auipc = 1'b0; is_jal = 1'b0; is_jalr = 1'b0; is_branch = 1'b0;
    is_load = 1'b0; is_store = 1'b0; is_mul = 1'b0; is_div = 1'b0; is_custom = 1'b0;
    is_fencei = 1'b0; is_ebreak = 1'b0;
    is_csr = 1'b0; is_ecall = 1'b0; is_mret = 1'b0;
    unique case (opcode)
      OP_LUI:   begin is_lui = 1'b1; wr_rd = 1'b1; end
      OP_AUIPC: begin is_auipc = 1'b1; wr_rd = 1'b1; end
      OP_JAL:   begin is_jal = 1'b1; wr_rd = 1'b1; end
      OP_JALR:  begin is_jalr = 1'b1; wr_rd = 1'b1; uses1 = 1'b1; legal = (funct3 == 3'b000); end
      OP_BRANCH: begin
        is_branch = 1'b1; uses1 = 1'b1; uses2 = 1'b1; legal = (funct3[2:1] != 2'b01);
      end
      OP_LOAD: begin
        is_load = 1'b1; wr_rd = 1'b1; uses1 = 1'b1;
        legal = (funct3[1:0] != 2'b11) && (funct3 != 3'b110);
      end
      OP_STORE: begin
        is_store = 1'b1; uses1 = 1'b1; uses2 = 1'b1; legal = !funct3[2] && (funct3 != 3'b011);
      end
      OP_OPIMM: begin
        wr_rd = 1'b1; uses1 = 1'b1; alu_f3 = funct3; alu_alt = funct7[5] && (funct3 == 3'b101);
        if (funct3 == 3'b001) legal = (funct7 == 7'd0);
        if (funct3 == 3'b101) legal = ({funct7[6], funct7[4:0]} == 6'd0);
      end
      OP_OP: begin
        wr_rd = 1'b1; uses1 = 1'b1; uses2 = 1'b1; alu_f3 = funct3; alu_alt = funct7[5];
        if (funct7 == 7'b0000001) begin is_div = funct3[2]; is_mul = !funct3[2]; end
        else legal = (funct7 == 7'd0) ||
                     (funct7 == 7'b0100000 && (funct3 == 3'b000 || funct3 == 3'b101));
      end
      OP_CUSTOM0: begin
        is_custom = 1'b1;
        wr_rd = 1'b1;
        // BMAC feeds the multiplier and BSETBND/BCHKB use the capability here in X
        uses1 = (funct3 == 3'd1) || (funct3 == 3'd3);
        uses2 = uses1;
        legal = (funct3 == 3'd2) || (funct3 == 3'd3) || (funct3[2:1] == 2'b00 && funct7[6:1] == 6'd0);
      end
      OP_FENCE: begin is_fencei = (funct3 == 3'b001); legal = (funct3[2:1] == 2'b00); end
      OP_SYSTEM: begin
        if (funct3 == 3'b000) begin
          unique case (x_instr[31:20])
            12'h000: is_ecall  = 1'b1;
            12'h001: is_ebreak = 1'b1;
            12'h302: is_mret   = 1'b1;
            12'h105: ;                          // WFI completes at once
            default: legal = 1'b0;
          endcase
        end else begin
          is_csr = 1'b1; wr_rd = 1'b1; uses1 = !funct3[2]; legal = (funct3 != 3'b100);
        end
      end
      default: legal = 1'b0;
    endcase
  end
  wire is_bmac    = is_custom && (funct3 == 3'd3);
  wire is_bsetbnd = is_custom && (funct3 == 3'd1) && !funct7[0];
  wire is_bchkb   = is_custom && (funct3 == 3'd1) &&  funct7[0];

  // ==========================================================================
  // X : registers and forwarding
  // The result of the instruction in W is bypassed when it was computed in X (w_alu).
  // Results produced in W (loads, multiplies, custom units) are not: an instruction that
  // needs one in X waits one cycle and reads the register file. Custom units take their
  // operands in W instead and never wait (w_late*, pw_val).
  // ==========================================================================
  logic            w_valid, w_we, w_slow;       // w_we implies rd != 0
  logic [4:0]      w_rd;
  logic [XLEN-1:0] w_alu, w_val, pw_val;
  logic            rf_we;
  logic [4:0]      rf_wa, rf_ra1;
  logic [XLEN-1:0] rf_wd, rf_rd1, rf_rd2;
  three_sipp_esr_regfile #(.WRITE_FIRST(0)) u_rf (.clk, .ra1(rf_ra1), .ra2(rs2),
    .rd1(rf_rd1), .rd2(rf_rd2), .we(rf_we), .wa(rf_wa), .wd(rf_wd));
  // third read port (old rd of the accumulating instructions): a second copy
  logic [XLEN-1:0] rf_rd3, rf_nc;
  three_sipp_esr_regfile #(.WRITE_FIRST(0)) u_rf3 (.clk, .ra1(rd), .ra2(5'd0),
    .rd1(rf_rd3), .rd2(rf_nc), .we(rf_we), .wa(rf_wa), .wd(rf_wd));

  wire w_wr = w_valid && w_we;
  wire m1   = w_wr && (w_rd == rs1);
  wire m2   = w_wr && (w_rd == rs2);
  wire [XLEN-1:0] op1 = m1 ? w_alu : rf_rd1;
  wire [XLEN-1:0] op2 = m2 ? w_alu : rf_rd2;
  wire hz_slow = w_slow && ((m1 && uses1) || (m2 && uses2));

  // ==========================================================================
  // X : execute
  // ==========================================================================
  wire [XLEN-1:0] alu_a = is_lui ? 32'd0 : is_auipc ? x_pc : op1;
  wire [XLEN-1:0] alu_b = (is_lui || is_auipc) ? imm_u : (opcode == OP_OPIMM) ? imm_i : op2;
  logic [XLEN-1:0] alu_y;
  three_sipp_alu u_alu (.op(alu_f3), .alt(alu_alt), .a(alu_a), .b(alu_b), .y(alu_y));

  // load/store/JALR address: its own adder, outside the ALU result mux
  wire [XLEN-1:0] ls_addr = op1 + (is_store ? imm_s : imm_i);
  wire [1:0]      ls_off  = ls_addr[1:0];

  logic br_taken;
  wire  cmp_eq  = (op1 == op2);
  wire  cmp_ltu = (op1 < op2);
  wire  cmp_lt  = (op1[31] != op2[31]) ? op1[31] : cmp_ltu;
  always_comb unique case (funct3[2:1])
    2'b00:   br_taken = cmp_eq  ^ funct3[0];
    2'b10:   br_taken = cmp_lt  ^ funct3[0];
    default: br_taken = cmp_ltu ^ funct3[0];
  endcase

  assign x_seq = x_pc + (x_comp ? 32'd2 : 32'd4);
  wire [XLEN-1:0] x_pcrel  = x_pc + (is_jal ? imm_j : imm_b);
  wire [XLEN-1:0] x_jalr   = {ls_addr[XLEN-1:1], 1'b0};
  wire            is_cti   = legal && (is_branch || is_jal || is_jalr);
  wire            x_taken  = legal && (is_jal || is_jalr || (is_branch && br_taken));
  wire [XLEN-1:0] x_target = is_jalr ? x_jalr : x_pcrel;
  // Every prediction is checked, also on instructions that are not control transfers
  // (a stale entry after code was modified). The two targets are compared separately so
  // that the PC-relative one does not wait for the register operands.
  wire            tgt_ok   = is_jalr ? (x_ptarget == x_jalr) : (x_ptarget == x_pcrel);
  wire            x_mispred = x_taken ? !(x_ptaken && tgt_ok) : x_ptaken;

  // ---- divider --------------------------------------------------------------
  logic            div_start, div_busy, div_done;
  logic [XLEN-1:0] div_result;
  three_sipp_div u_div (.clk, .rst, .start(div_start), .is_signed(!funct3[0]), .is_rem(funct3[1]),
    .a(op1), .b(op2), .busy(div_busy), .done(div_done), .result(div_result));
  wire x_div = x_v && is_div;
  // The divide leaves X at once. Its destination stays reserved until the quotient has
  // been written; the write waits for a cycle in which W is empty, and X is held for one
  // cycle to make sure there is one.
  logic            div_act, div_pend;  // destination reserved; quotient waiting
  logic [4:0]      div_rd;
  logic [XLEN-1:0] div_pc, div_instr, div_val;
  wire  div_wb  = div_pend && !w_valid;
  // custom units read their operands in W, but from the register file as of X
  wire  need1   = uses1 || is_custom, need2 = uses2 || is_custom;
  wire  hz_div  = div_act && (is_div || ((div_rd != 5'd0) &&
                  ((need1 && rs1 == div_rd) || (need2 && rs2 == div_rd) || (wr_rd && rd == div_rd))));
  assign div_start = x_div && !x_stall;
  assign x_stall   = (x_v && (hz_slow || hz_div)) || div_pend;
  always_ff @(posedge clk) begin
    if (rst) begin
      div_act <= 1'b0; div_pend <= 1'b0;
    end else begin
      if (div_start) begin
        div_act <= 1'b1; div_rd <= rd; div_pc <= x_pc; div_instr <= x_instr;
      end
      if (div_done) begin div_pend <= 1'b1; div_val <= div_result; end
      if (div_wb)   begin div_pend <= 1'b0; div_act <= 1'b0; end
    end
  end

  wire x_go = x_v && !x_stall;         // the instruction in X leaves it this cycle

  // ==========================================================================
  // X : capability. In bounds: base <= addr and addr+size <= base+len (33-bit).
  // ==========================================================================
  logic [XLEN-1:0] cap_base, cap_len, cap_fault_addr;
  logic [XLEN:0]   cap_end;            // base + len, kept registered
  assign cap_fault_addr_o = cap_fault_addr;
  wire [2:0]  acc_sz    = 3'd1 << funct3[1:0];
  wire        x_mem     = legal && (is_load || is_store);
  wire        in_bounds = (ls_addr >= cap_base) &&
                          (({1'b0, ls_addr} + {30'd0, acc_sz}) <= cap_end);
  wire        x_capv    = x_mem && !in_bounds;
  wire        chk_ok    = (op1 >= cap_base) && ({1'b0, op1} < cap_end);
  wire        x_misal   = x_mem && !x_capv &&
                          ((funct3[1:0] == 2'd2 && ls_off != 2'b00) || (funct3[1:0] == 2'd1 && ls_off[0]));

  // ==========================================================================
  // X : machine-mode CSRs and traps (no U/S mode, no PMP, no interrupts).
  // MPP is hardwired to M and mtvec to direct mode.
  // ==========================================================================
  localparam logic [11:0] CSR_MIMPID = 12'hF13, CSR_CYCLE = 12'hC00, CSR_INSTRET = 12'hC02,
                          CSR_CYCLEH = 12'hC80, CSR_INSTRETH = 12'hC82;
  localparam logic [XLEN-1:0] MISA = 32'h4080_1100;       // RV32 I, M, X
  logic            mst_mie, mst_mpie;
  logic [XLEN-1:0] mie_r, mtvec_r, mscratch_r, mepc_r, mcause_r, mtval_r;
  logic [63:0]     mcycle_r, minstret_r;
  wire  [11:0]     csr_num = x_instr[31:20];
  logic [XLEN-1:0] csr_rdata;
  logic            csr_known;
  always_comb begin
    csr_known = 1'b1;
    unique case (csr_num)
      CSR_MSTATUS  : csr_rdata = {19'd0, 2'b11, 3'd0, mst_mpie, 3'd0, mst_mie, 3'd0};
      CSR_MISA     : csr_rdata = MISA;
      CSR_MIE      : csr_rdata = mie_r;
      CSR_MTVEC    : csr_rdata = mtvec_r;
      CSR_MSCRATCH : csr_rdata = mscratch_r;
      CSR_MEPC     : csr_rdata = mepc_r;
      CSR_MCAUSE   : csr_rdata = mcause_r;
      CSR_MTVAL    : csr_rdata = mtval_r;
      CSR_MIP      : csr_rdata = 32'd0;
      CSR_MCYCLE,   CSR_CYCLE    : csr_rdata = mcycle_r[31:0];
      CSR_MCYCLEH,  CSR_CYCLEH   : csr_rdata = mcycle_r[63:32];
      CSR_MINSTRET, CSR_INSTRET  : csr_rdata = minstret_r[31:0];
      CSR_MINSTRETH,CSR_INSTRETH : csr_rdata = minstret_r[63:32];
      CSR_MVENDORID, CSR_MARCHID, CSR_MIMPID, CSR_MHARTID: csr_rdata = 32'd0;
      default: begin csr_rdata = 32'd0; csr_known = 1'b0; end
    endcase
  end
  wire             csr_wen = is_csr && ((funct3[1:0] == 2'b01) || (rs1 != 5'd0));
  wire [XLEN-1:0]  csr_src = funct3[2] ? {27'd0, rs1} : op1;
  wire [XLEN-1:0]  csr_wdata = (funct3[1:0] == 2'b01) ? csr_src :
                               (funct3[1:0] == 2'b10) ? (csr_rdata | csr_src) : (csr_rdata & ~csr_src);
  wire csr_bad = is_csr && (!csr_known || (csr_wen && csr_num[11:10] == 2'b11));

  wire exc_ill = !legal || csr_bad;
  wire exc_fma = x_taken && (x_target[1:0] != 2'b00);
  wire x_exc   = exc_ill || is_ebreak || is_ecall || exc_fma || x_misal;
  logic [3:0]      exc_cause;
  logic [XLEN-1:0] exc_tval;
  always_comb begin
    if      (exc_ill)   begin exc_cause = CAUSE_ILLEGAL;    exc_tval = x_instr;  end
    else if (is_ebreak) begin exc_cause = CAUSE_BREAKPOINT; exc_tval = x_pc;     end
    else if (is_ecall)  begin exc_cause = CAUSE_ECALL_M;    exc_tval = 32'd0;    end
    else if (exc_fma)   begin exc_cause = 4'd0;             exc_tval = x_target; end
    else                begin exc_cause = is_load ? 4'd4 : 4'd6; exc_tval = ls_addr; end
  end
  wire x_commit = x_go && !x_exc && !x_capv;
  wire csr_we   = x_commit && csr_wen;
  assign cap_fault_o = x_go && x_capv;

  always_ff @(posedge clk) begin
    if (rst) begin
      cap_base <= 32'd0; cap_len <= 32'hFFFF_FFFF; cap_end <= 33'h0_FFFF_FFFF;   // all of memory
      cap_fault_addr <= 32'd0;
      mst_mie <= 1'b0; mst_mpie <= 1'b0; mie_r <= '0; mtvec_r <= '0; mscratch_r <= '0;
      mepc_r <= '0; mcause_r <= '0; mtval_r <= '0; mcycle_r <= '0; minstret_r <= '0;
    end else begin
      if (x_commit && is_bsetbnd) begin
        cap_base <= op1; cap_len <= op2; cap_end <= {1'b0, op1} + {1'b0, op2};
      end
      if (cap_fault_o) cap_fault_addr <= ls_addr;
      mcycle_r <= mcycle_r + 64'd1;
      // Counted when an instruction leaves X (it can no longer be cancelled), so a read of
      // minstret sees every older instruction, including a divide still running. Writing
      // the counter suppresses the write's own increment.
      if (x_commit && !(csr_we && (csr_num == CSR_MINSTRET || csr_num == CSR_MINSTRETH)))
        minstret_r <= minstret_r + 64'd1;
      if (x_go && x_exc && !x_capv) begin
        mepc_r <= x_pc; mcause_r <= {28'd0, exc_cause}; mtval_r <= exc_tval;
        mst_mpie <= mst_mie; mst_mie <= 1'b0;
      end else if (x_commit && is_mret) begin
        mst_mie <= mst_mpie; mst_mpie <= 1'b1;
      end else if (csr_we) begin
        unique case (csr_num)
          CSR_MSTATUS  : begin mst_mie <= csr_wdata[3]; mst_mpie <= csr_wdata[7]; end
          CSR_MIE      : mie_r             <= csr_wdata;
          CSR_MTVEC    : mtvec_r           <= {csr_wdata[XLEN-1:2], 2'b00};
          CSR_MSCRATCH : mscratch_r        <= csr_wdata;
          CSR_MEPC     : mepc_r            <= {csr_wdata[XLEN-1:2], 2'b00};
          CSR_MCAUSE   : mcause_r          <= csr_wdata;
          CSR_MTVAL    : mtval_r           <= csr_wdata;
          CSR_MCYCLE   : mcycle_r[31:0]    <= csr_wdata;
          CSR_MCYCLEH  : mcycle_r[63:32]   <= csr_wdata;
          CSR_MINSTRET : minstret_r[31:0]  <= csr_wdata;
          CSR_MINSTRETH: minstret_r[63:32] <= csr_wdata;
          default: ;
        endcase
      end
    end
  end
  wire [XLEN-1:0] trap_target = x_capv ? TRAP_VECTOR : mtvec_r;
  wire [XLEN-1:0] mret_target = mepc_r;
  wire            x_kill      = x_exc || x_capv;

  // ==========================================================================
  // X : redirect, applied from a register one cycle later
  // ==========================================================================
  wire rdr_d = x_go && (x_kill || is_mret || is_fencei || x_mispred);
  logic            dbg_resume;
  logic [XLEN-1:0] dpc;
  always_ff @(posedge clk) begin
    if (rst) rdr_q <= 1'b0;
    else     rdr_q <= rdr_d || dbg_resume;
    rdr_tgt_q <= dbg_resume ? dpc :
                 x_kill     ? trap_target :
                 is_mret    ? mret_target :
                 x_taken    ? x_target : x_seq;
  end

  wire x_link  = (rd == 5'd1) || (rd == 5'd5);
  wire x_rlink = (rs1 == 5'd1) || (rs1 == 5'd5);
  assign upd_en     = x_commit && is_cti;
  assign upd_cond   = is_branch;
  assign upd_taken  = x_taken;
  assign upd_call   = !is_branch && x_link;
  assign upd_ret    = is_jalr && x_rlink && !x_link;
  assign upd_target = x_target;

  // ==========================================================================
  // X : result, multiplier partial products
  // ==========================================================================
  logic [XLEN-1:0] x_res;
  always_comb begin
    if      (is_jal || is_jalr) x_res = x_seq;
    else if (is_csr)            x_res = csr_rdata;
    else if (is_load || is_store) x_res = ls_addr;             // W needs the byte offset
    else if (is_bsetbnd)        x_res = cap_base;
    else if (is_bchkb)          x_res = {31'd0, chk_ok};
    else                        x_res = alu_y;
  end

  wire mul_lowop = is_bmac;
  wire               mul_sa = !mul_lowop && (funct3[1:0] == 2'b01 || funct3[1:0] == 2'b10);
  wire               mul_sb = !mul_lowop && (funct3[1:0] == 2'b01);
  wire signed [16:0] mul_ah = {mul_sa & op1[31], op1[31:16]};
  wire signed [16:0] mul_bh = {mul_sb & op2[31], op2[31:16]};
  wire signed [16:0] mul_al = {1'b0, op1[15:0]};
  wire signed [16:0] mul_bl = {1'b0, op2[15:0]};
  (* use_dsp = "yes" *) logic signed [33:0] mul_ll, mul_lh, mul_hl, mul_hh;
  always_ff @(posedge clk) if (!w_busy) begin
    mul_ll <= mul_al * mul_bl; mul_lh <= mul_al * mul_bh;
    mul_hl <= mul_ah * mul_bl; mul_hh <= mul_ah * mul_bh;
  end
  wire signed [34:0] mul_mid = mul_lh + mul_hl;
  wire        [63:0] mul_p   = {mul_hh[31:0], mul_ll[31:0]} + {{13{mul_mid[34]}}, mul_mid, 16'b0};

  // ==========================================================================
  // X/W register
  // ==========================================================================
  logic [XLEN-1:0] w_pc, w_instr, w_opa, w_opb;
  logic            w_late1, w_late2;
  logic            w_load, w_mul, w_custom, w_mul_hi, w_unsigned;
  logic [1:0]      w_width;
  logic [2:0]      w_f3;
  logic            w_f7b0;
  logic            w_late3;
  logic [XLEN-1:0] w_opc;
  wire x_slow = is_load || is_mul ||
                (is_custom && funct3 != 3'd1);

  always_ff @(posedge clk) begin
    if (rst) begin
      w_valid <= 1'b0; w_we <= 1'b0; w_slow <= 1'b0;
    end else if (!w_busy) begin
      w_valid    <= x_commit && !is_div;
      w_we       <= wr_rd && legal && (rd != 5'd0) && !x_kill;
      w_slow     <= x_slow;
      w_rd       <= rd;
      w_pc       <= x_pc;
      w_instr    <= x_instr;
      w_alu      <= x_res;
      w_opa      <= op1;
      w_opb      <= op2;
      w_late1    <= m1;
      w_late2    <= m2;
      w_f3       <= funct3;
      w_width    <= funct3[1:0];
      w_unsigned <= funct3[2];
      w_load     <= is_load;
      w_mul      <= is_mul;
      w_mul_hi   <= (funct3[1:0] != 2'b00);
      w_custom   <= is_custom && legal;
      w_f7b0     <= funct7[0];
      w_late3    <= w_wr && (w_rd == rd);
      w_opc      <= rf_rd3;
    end
  end

  // Operands of units in W. If the previous instruction produced one, take it from the
  // register that holds the last W result.
  wire [XLEN-1:0] wa = w_late1 ? pw_val : w_opa;
  wire [XLEN-1:0] wb = w_late2 ? pw_val : w_opb;
  wire [XLEN-1:0] wc = w_late3 ? pw_val : w_opc;
  always_ff @(posedge clk) if (!w_busy) pw_val <= w_val;

  // ==========================================================================
  // Data memory: X drives the address phase
  // ==========================================================================
  assign w_busy     = 1'b0;            // every access takes one beat
  assign dmem_addr  = {ls_addr[XLEN-1:2], 2'b00};
  assign dmem_re    = x_commit && is_load;
  assign dmem_we    = x_commit && is_store;
  assign dmem_be    = ((funct3[1:0] == 2'd0) ? 4'b0001 : (funct3[1:0] == 2'd1) ? 4'b0011 : 4'b1111) << ls_off;
  assign dmem_wdata = op2 << {ls_off, 3'b000};

  wire [31:0] ld_sh = dmem_rdata >> {w_alu[1:0], 3'b000};
  wire [XLEN-1:0] ld_val = (w_width == 2'd0) ? {{24{!w_unsigned & ld_sh[7]}},  ld_sh[7:0]} :
                           (w_width == 2'd1) ? {{16{!w_unsigned & ld_sh[15]}}, ld_sh[15:0]} : ld_sh;

  // ==========================================================================
  // W : custom units
  // ==========================================================================
  logic [XLEN-1:0] cu_val;
  function automatic logic signed [31:0] s8(input logic [7:0] v); s8 = 32'(signed'(v)); endfunction
  logic signed [15:0] pp [0:3];
  always_comb for (int i = 0; i < 4; i++) pp[i] = $signed(wa[8*i +: 8]) * $signed(wb[8*i +: 8]);
  wire [XLEN-1:0] bdot = 32'(pp[0]) + 32'(pp[1]) + 32'(pp[2]) + 32'(pp[3]);
  wire [XLEN-1:0] bred = (wb[0] ? s8(wa[7:0])   : 32'sd0) + (wb[1] ? s8(wa[15:8])  : 32'sd0) +
                         (wb[2] ? s8(wa[23:16]) : 32'sd0) + (wb[3] ? s8(wa[31:24]) : 32'sd0);
  wire [XLEN-1:0] ssum = wa + wb;
  wire            sovf = (wa[31] == wb[31]) && (ssum[31] != wa[31]);
  wire [XLEN-1:0] bsat = sovf ? {wa[31], {31{!wa[31]}}} : ssum;
  always_comb unique case (w_f3[1:0])
    2'd0:    cu_val = w_f7b0 ? bsat : bdot;
    2'd1:    cu_val = w_alu;                                    // BSETBND / BCHKB, done in X
    2'd2:    cu_val = bred;
    default: cu_val = wc + mul_p[31:0];                         // BMAC
  endcase

  // ==========================================================================
  // W : writeback and retirement
  // ==========================================================================
  always_comb begin
    if      (w_load)   w_val = ld_val;
    else if (w_mul)    w_val = w_mul_hi ? mul_p[63:32] : mul_p[31:0];
    else if (w_custom) w_val = cu_val;
    else               w_val = w_alu;
  end
  wire w_done = w_valid && !w_busy;

  assign rf_ra1 = rs1;
  assign rf_we  = div_wb ? (div_rd != 5'd0) : w_wr;
  assign rf_wa  = div_wb ? div_rd  : w_rd;
  assign rf_wd  = div_wb ? div_val : w_val;
  assign retire_valid  = w_valid || div_wb;
  assign retire_pc     = div_wb ? div_pc    : w_pc;
  assign retire_instr  = div_wb ? div_instr : w_instr;
  assign retire_rd_we  = rf_we;
  assign retire_rd     = rf_wa;
  assign retire_rd_val = rf_wd;
  // no debug support in this core
  assign dbg_mode = 1'b0; assign dbg_freeze = 1'b0; assign dbg_resume = 1'b0; assign dpc = '0;
endmodule
