// ============================================================================
// three_sipp_es_core.sv — "3-SIPP-ES": RV32IM_Zicsr with capability bounds and
// saturating / dot-product / multiply-accumulate instructions.
//
//   F : three_sipp_fetch (synchronous instruction memory, BTB + gshare + return stack)
//   X : decode, register read, ALU, branch resolve, CSR/trap, capability check,
//       data-memory address phase
//   W : load data, multiply sum, custom units
//   B : result register: second half of the multiply-accumulate units, register write
//   Divides run beside the pipeline: independent instructions keep retiring, and the
//   quotient is written back out of order through a free B slot.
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
  parameter int unsigned     BTB_BITS    = 7,
  // COMPACT=1 selects the small version of every unit below; same instructions, fewer LUTs.
  // Each can also be set alone (see three_sipp_fetch and three_sipp_div).
  parameter bit              COMPACT     = 1'b0,
  parameter int unsigned     BTB_TAG     = COMPACT ? 10 : 0,
  parameter int unsigned     BTB_TGT     = COMPACT ? 16 : 0,
  parameter bit              BTB_VRAM    = COMPACT,
  parameter bit              DIV_ALIGN   = !COMPACT,
  parameter bit              DIV_STEP2   = !COMPACT,
  parameter bit              CHK_SHARE   = COMPACT, // BCHKB uses the bounds check of the loads
  parameter bit              DOT_DSP     = COMPACT  // products of BDOT in 4 DSP blocks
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
  logic            fx_valid, x_comp, x_ptaken, x_csr_ok;
  logic [XLEN-1:0] f_pc, x_pc, x_instr, x_ptarget;
  logic            ras_go, upd_en, upd_cond, upd_taken, upd_call, upd_ret;
  logic [XLEN-1:0] upd_target, x_seq;

  three_sipp_fetch #(.RESET_PC(RESET_PC), .RVC(1'b0), .BPRED(BPRED),
                     .BHT_BITS(BHT_BITS), .BTB_BITS(BTB_BITS),
                     .BTB_TAG(BTB_TAG), .BTB_TGT(BTB_TGT), .BTB_VRAM(BTB_VRAM)) u_fetch (
    .clk, .rst, .imem_addr, .imem_rdata,
    .hold(x_stall), .freeze(dbg_freeze), .rdr(rdr_q), .rdr_tgt(rdr_tgt_q), .f_pc,
    .x_valid(fx_valid), .x_pc, .x_instr, .x_comp, .x_csr_ok, .x_ptaken, .x_ptarget,
    .ras_go, .upd_en, .upd_cond, .upd_taken, .upd_call, .upd_ret, .upd_target, .upd_seq(x_seq));

  // A capability fault is acted on in the cycle after X (q_capv): it cancels its own
  // instruction in W and the one now in X, and redirects. That keeps the slowest check in
  // the core out of every other decision of X.
  logic q_capv;
  wire x_v = fx_valid && !rdr_q && !q_capv;   // X holds a right-path instruction
  wire x_go;                           // it leaves X this cycle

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
  always_comb begin
    legal = 1'b1; wr_rd = 1'b0; uses1 = 1'b0; uses2 = 1'b0;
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
        wr_rd = 1'b1; uses1 = 1'b1;
        if (funct3 == 3'b001) legal = (funct7 == 7'd0);
        if (funct3 == 3'b101) legal = ({funct7[6], funct7[4:0]} == 6'd0);
      end
      OP_OP: begin
        wr_rd = 1'b1; uses1 = 1'b1; uses2 = 1'b1;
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
          if ({rd, rs1} != 10'd0) legal = 1'b0;           // both fields must be zero
          else unique case (x_instr[31:20])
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
  // Results reach the register file through the result register B behind W:
  //   computed in X                 : bypassed from W (w_alu) and B (b_val), no delay
  //   loads, multiplies, units in W : bypassed from B, one cycle of use delay
  //   units that finish in B        : read from the register file, two cycles
  // Custom units read their operands in W, where the previous instruction's result is in B
  // (w_late*), so they do not wait for a load or multiply.
  // ==========================================================================
  logic            w_valid_r, w_we, w_slow;     // w_we implies rd != 0
  wire             w_valid = w_valid_r && !q_capv;
  logic [4:0]      w_rd;
  logic [XLEN-1:0] w_alu, w_val;
  logic            b_valid, b_we;               // result register behind W
  logic [4:0]      b_rd;
  logic [XLEN-1:0] b_val;                        // result of W
  logic            w_slow2, b_slow;              // the result is only ready at the end of B
  logic [XLEN-1:0] b_res;                        // what B writes to the register file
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
  wire b_wr = b_valid && b_we;
  // Does W (m) or B (n) hold the newest value of rs1 / rs2? Decided one cycle ahead, from
  // the instruction being fetched (no compressed code in this core, so it is imem_rdata),
  // or from the one in X while that waits. An instruction that traps in X still sets m*:
  // the one behind it is flushed, so nobody uses it.
  logic      m1, m2, n1, n2;
  wire       x_wr   = x_go && wr_rd && !is_div && (rd != 5'd0);
  wire [4:0] f_rs1  = imem_rdata[19:15], f_rs2 = imem_rdata[24:20];
  always_ff @(posedge clk) begin
    m1 <= x_wr && (rd == f_rs1);
    m2 <= x_wr && (rd == f_rs2);
    n1 <= w_wr && (x_stall ? (w_rd == rs1) : (w_rd == f_rs1));
    n2 <= w_wr && (x_stall ? (w_rd == rs2) : (w_rd == f_rs2));
  end
  wire [XLEN-1:0] op1 = m1 ? w_alu : n1 ? b_val : rf_rd1;
  wire [XLEN-1:0] op2 = m2 ? w_alu : n2 ? b_val : rf_rd2;
  logic       div_start;
  logic [4:0] div_rd;
  // What the stall logic needs to know about the instruction in X, decoded while it is
  // fetched. pd_* equal uses1, uses2, is_custom, wr_rd, is_div and "takes three cycles".
  // pd_dv*: rs1 / rs2 / rd is the destination of the divide that runs beside the pipeline.
  logic      pd_u1, pd_u2, pd_cus, pd_wr, pd_div, pd_multi, pd_dv1, pd_dv2, pd_dvd;
  wire [6:0] f_op  = imem_rdata[6:0];
  wire [2:0] f_f3  = imem_rdata[14:12];
  wire       f_cus = (f_op == OP_CUSTOM0), f_sys = (f_op == OP_SYSTEM) && (f_f3 != 3'b000);
  wire       f_c13 = f_cus && !f_f3[2] && f_f3[0];
  wire [4:0] f_rd  = imem_rdata[11:7];
  always_ff @(posedge clk) begin
    if (!x_stall) begin
      pd_cus   <= f_cus;
      pd_u1    <= (f_op == OP_JALR) || (f_op == OP_BRANCH) || (f_op == OP_LOAD) || (f_op == OP_STORE) ||
                  (f_op == OP_OPIMM) || (f_op == OP_OP) || f_c13 || (f_sys && !f_f3[2]);
      pd_u2    <= (f_op == OP_BRANCH) || (f_op == OP_STORE) || (f_op == OP_OP) || f_c13;
      pd_wr    <= (f_op == OP_LUI) || (f_op == OP_AUIPC) || (f_op == OP_JAL) || (f_op == OP_JALR) ||
                  (f_op == OP_LOAD) || (f_op == OP_OPIMM) || (f_op == OP_OP) || f_cus || f_sys;
      pd_div   <= (f_op == OP_OP) && (imem_rdata[31:25] == 7'd1) && f_f3[2];
      pd_multi <= f_sys || (f_cus && f_f3 == 3'd1 && !imem_rdata[25]);
    end
    pd_dv1 <= div_start ? (rd == f_rs1) : (div_rd == (x_stall ? rs1 : f_rs1));
    pd_dv2 <= div_start ? (rd == f_rs2) : (div_rd == (x_stall ? rs2 : f_rs2));
    pd_dvd <= div_start ? (rd == f_rd)  : (div_rd == (x_stall ? rd  : f_rd));
  end
  wire hz_slow = (pd_u1 && (m1 ? w_slow : (n1 && b_slow))) || (pd_u2 && (m2 ? w_slow : (n2 && b_slow))) ||
                 (pd_cus && w_slow2 && (m1 || m2));

  // ==========================================================================
  // X : execute
  // ==========================================================================
  // opcode[5] tells OP from OP-IMM; for every other instruction alu_y is not used
  wire [XLEN-1:0] alu_b   = opcode[5] ? op2 : imm_i;
  wire            alu_alt = funct7[5] && (opcode[5] || funct3 == 3'b101);
  logic [XLEN-1:0] alu_y;
  three_sipp_alu u_alu (.op(funct3), .alt(alu_alt), .a(op1), .b(alu_b), .y(alu_y));

  // load/store/JALR address: its own adder, outside the ALU result mux
  // with CHK_SHARE, BCHKB is checked like a load of one byte at rs1 + 0
  wire            chk_sh  = CHK_SHARE && is_custom;
  wire [XLEN-1:0] ls_imm  = chk_sh ? '0 : is_store ? imm_s : imm_i;
  wire [XLEN:0]   ls_sum  = {1'b0, op1} + {1'b0, ls_imm};
  wire [XLEN-1:0] ls_addr = ls_sum[XLEN-1:0];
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
  wire [XLEN-1:0] x_pcrel  = x_pc + (is_auipc ? imm_u : is_jal ? imm_j : imm_b);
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
  logic            div_busy, div_done;
  logic [XLEN-1:0] div_result;
  three_sipp_div #(.ALIGN(DIV_ALIGN), .STEP2(DIV_STEP2)) u_div (.clk, .rst, .start(div_start), .is_signed(!funct3[0]), .is_rem(funct3[1]),
    .a(op1), .b(op2), .busy(div_busy), .done(div_done), .result(div_result));
  wire x_div = x_v && pd_div;
  // The divide leaves X at once. Its destination stays reserved until the quotient has
  // been written; the write waits for a cycle in which B is empty, and X is held for one
  // cycle to make sure there is one.
  logic            div_act, div_pend;  // destination reserved; quotient waiting
  logic [XLEN-1:0] div_pc, div_instr, div_val;
  logic            div_gap;            // an empty slot for the write is on its way to B
  wire  div_wb  = div_pend && !b_valid;
  // custom units read their operands in W, but from the register file as of X
  wire  hz_div  = div_act && (pd_div || ((div_rd != 5'd0) &&
                  (((pd_u1 || pd_cus) && pd_dv1) || ((pd_u2 || pd_cus) && pd_dv2) || (pd_wr && pd_dvd))));
  assign div_start = x_div && !x_stall;
  // CSR instructions and BSETBND stay in X for three cycles: older instructions reach the
  // counters (one cycle after they leave X), the CSR is read into a register, the write
  // happens. Its enable (sys_we) is a register too. The last cycle never stalls: the
  // hazards are gone by then, and a divide that finishes delays the step before it.
  wire        exc_ill;
  logic [1:0] csr_st;
  logic       sys_we;
  wire  csr_wait = x_v && pd_multi && (csr_st != 2'd2);
  wire  x_hold   = (x_v && (hz_slow || hz_div)) || (div_pend && !div_gap);
  assign x_stall = x_hold || csr_wait;
  always_ff @(posedge clk) begin
    if (rst || !csr_wait)          csr_st <= 2'd0;
    else if (!x_hold && !div_done) csr_st <= csr_st + 2'd1;
    sys_we <= !rst && csr_wait && csr_st[0] && !x_hold && !div_done && !exc_ill;
  end
  always_ff @(posedge clk) begin
    if (rst) begin
      div_act <= 1'b0; div_pend <= 1'b0; div_gap <= 1'b0;
    end else begin
      div_gap <= div_pend && !div_wb;
      if (div_start) begin
        div_act <= 1'b1; div_rd <= rd; div_pc <= x_pc; div_instr <= x_instr;
      end
      if (div_done) begin div_pend <= 1'b1; div_val <= div_result; end
      if (div_wb)   begin div_pend <= 1'b0; div_act <= 1'b0; end
    end
  end

  assign x_go = x_v && !x_stall;       // the instruction in X leaves it this cycle

  // ==========================================================================
  // X : capability. In bounds: base <= addr and addr+size <= base+len (33-bit).
  // ==========================================================================
  logic [XLEN-1:0] cap_base, cap_len, cap_fault_addr;
  logic [XLEN:0]   cap_end;            // base + len, kept registered
  assign cap_fault_addr_o = cap_fault_addr;
  wire [2:0]  acc_sz    = chk_sh ? 3'd1 : 3'd1 << funct3[1:0];
  wire        x_mem     = legal && (is_load || is_store);
  // The bounds are compared without waiting for the address adder: rs1, the immediate and
  // the bound are reduced to two words (carry-save) and added once, in parallel with it.
  // The address wraps at 2^32, so a carry c out of rs1+imm counts as -2^32:
  //   lo = rs1 + imm - base            in bounds if lo - c*2^32 >= 0
  //   hi = rs1 + imm + size - 1 - end  in bounds if hi - c*2^32 <  0
  wire [34:0] cs_a  = {3'd0, op1}, cs_b = {3'd0, ls_imm};
  wire [34:0] cs_nb = ~{3'd0, cap_base}, cs_ne = ~{2'd0, cap_end};
  wire [34:0] lo_s  = cs_a ^ cs_b ^ cs_nb;
  wire [34:0] lo_c  = {(cs_a[33:0] & cs_b[33:0]) | (cs_a[33:0] & cs_nb[33:0]) | (cs_b[33:0] & cs_nb[33:0]), 1'b1};
  wire [34:0] hi_s  = cs_a ^ cs_b ^ cs_ne;
  wire [34:0] hi_c  = {(cs_a[33:0] & cs_b[33:0]) | (cs_a[33:0] & cs_ne[33:0]) | (cs_b[33:0] & cs_ne[33:0]), acc_sz[0]};
  // size - 1 - end = size + ~end; for size 1, 2, 4 its low bits enter through a second row
  wire [34:0] hi_t  = {32'd0, acc_sz[2:1], 1'b0};
  wire [34:0] hi_s2 = hi_s ^ hi_c ^ hi_t;
  wire [34:0] hi_c2 = {(hi_s[33:0] & hi_c[33:0]) | (hi_s[33:0] & hi_t[33:0]) | (hi_c[33:0] & hi_t[33:0]), 1'b0};
  wire [34:0] lo    = lo_s + lo_c;
  wire [34:0] hi    = hi_s2 + hi_c2;
  wire        ls_cy  = ls_sum[32];
  wire        lo_ok  = !lo[34] && (!ls_cy || lo[33:32] != 2'd0);
  wire        hi_ok  = hi[34] || (ls_cy && hi[33:32] == 2'd0);
  wire        in_bounds = lo_ok && hi_ok;
  wire        x_capv    = x_mem && !in_bounds;
  wire        chk_ok    = CHK_SHARE ? in_bounds : (op1 >= cap_base) && ({1'b0, op1} < cap_end);
  wire        x_misal   = x_mem &&       // a capability fault, if any, overrides it
                          ((funct3[1:0] == 2'd2 && ls_off != 2'b00) || (funct3[1:0] == 2'd1 && ls_off[0]));

  // ==========================================================================
  // X : machine-mode CSRs and traps (no U/S mode, no PMP, no interrupts).
  // MPP is hardwired to M and mtvec to direct mode.
  // ==========================================================================
  localparam logic [11:0] CSR_MIMPID = 12'hF13, CSR_CYCLE = 12'hC00, CSR_INSTRET = 12'hC02,
                          CSR_CYCLEH = 12'hC80, CSR_INSTRETH = 12'hC82;
  localparam logic [XLEN-1:0] MISA = 32'h4080_1100;       // RV32 I, M, X
  logic            mst_mie, mst_mpie;
  logic [XLEN-1:0] mtvec_r, mscratch_r, mepc_r, mcause_r, mtval_r;
  logic [63:0]     mcycle_r, minstret_r;
  wire  [11:0]     csr_num = x_instr[31:20];
  logic [XLEN-1:0] csr_rdata, csr_rnow;
  always_ff @(posedge clk) csr_rdata <= csr_rnow;
  always_comb begin
    unique case (csr_num)
      CSR_MSTATUS  : csr_rnow = {19'd0, 2'b11, 3'd0, mst_mpie, 3'd0, mst_mie, 3'd0};
      CSR_MISA     : csr_rnow = MISA;
      CSR_MIE      : csr_rnow = 32'd0;                       // no interrupt inputs: read-only zero
      CSR_MTVEC    : csr_rnow = mtvec_r;
      CSR_MSCRATCH : csr_rnow = mscratch_r;
      CSR_MEPC     : csr_rnow = mepc_r;
      CSR_MCAUSE   : csr_rnow = mcause_r;
      CSR_MTVAL    : csr_rnow = mtval_r;
      CSR_MIP      : csr_rnow = 32'd0;
      CSR_MCYCLE,   CSR_CYCLE    : csr_rnow = mcycle_r[31:0];
      CSR_MCYCLEH,  CSR_CYCLEH   : csr_rnow = mcycle_r[63:32];
      CSR_MINSTRET, CSR_INSTRET  : csr_rnow = minstret_r[31:0];
      CSR_MINSTRETH,CSR_INSTRETH : csr_rnow = minstret_r[63:32];
      CSR_MVENDORID, CSR_MARCHID, CSR_MIMPID, CSR_MHARTID: csr_rnow = 32'd0;
      default: csr_rnow = 32'd0;
    endcase
  end
  wire             csr_wen = is_csr && ((funct3[1:0] == 2'b01) || (rs1 != 5'd0));
  wire [XLEN-1:0]  csr_src = funct3[2] ? {27'd0, rs1} : op1;
  wire [XLEN-1:0]  csr_wdata = (funct3[1:0] == 2'b01) ? csr_src :
                               (funct3[1:0] == 2'b10) ? (csr_rdata | csr_src) : (csr_rdata & ~csr_src);
  wire csr_bad = is_csr && (!x_csr_ok || (csr_wen && csr_num[11:10] == 2'b11));

  assign exc_ill = !legal || csr_bad;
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
  wire x_commit = x_go && !x_exc;      // unless q_capv cancels it one cycle later
  wire csr_we   = sys_we && csr_wen;
  // Trap state and counters are updated one cycle after the instruction left X. Nothing
  // can observe it: a trap flushes two slots, and CSR instructions wait (csr_st).
  logic            q_trap_r, q_mret, q_retire_r;
  wire             q_trap   = q_trap_r   && !q_capv;
  wire             q_retire = q_retire_r && !q_capv;
  logic [3:0]      q_cause;
  logic [XLEN-1:0] q_pc, q_tval, q_addr;
  always_ff @(posedge clk) begin
    q_trap_r <= x_go && x_exc && !rst;
    q_capv   <= x_go && x_capv && !rst;
    q_mret   <= x_commit && is_mret && !rst;
    // writing minstret suppresses the increment of the writing instruction itself
    q_retire_r <= x_commit && !(csr_wen && (csr_num == CSR_MINSTRET || csr_num == CSR_MINSTRETH)) && !rst;
    q_cause  <= exc_cause; q_pc <= x_pc; q_tval <= exc_tval; q_addr <= ls_addr;
  end
  assign cap_fault_o = q_capv;

  always_ff @(posedge clk) begin
    if (rst) begin
      cap_base <= 32'd0; cap_len <= 32'hFFFF_FFFF; cap_end <= 33'h0_FFFF_FFFF;   // all of memory
      cap_fault_addr <= 32'd0;
      mst_mie <= 1'b0; mst_mpie <= 1'b0; mtvec_r <= '0; mscratch_r <= '0;
      mepc_r <= '0; mcause_r <= '0; mtval_r <= '0; mcycle_r <= '0; minstret_r <= '0;
    end else begin
      if (sys_we && is_bsetbnd) begin
        cap_base <= op1; cap_len <= op2; cap_end <= {1'b0, op1} + {1'b0, op2};
      end
      if (q_capv) cap_fault_addr <= q_addr;
      mcycle_r <= mcycle_r + 64'd1;
      // A divide counts when it leaves X, so a read of minstret includes one still running.
      if (q_retire) minstret_r <= minstret_r + 64'd1;
      if (q_trap) begin
        mepc_r <= q_pc; mcause_r <= {28'd0, q_cause}; mtval_r <= q_tval;
        mst_mpie <= mst_mie; mst_mie <= 1'b0;
      end else if (q_mret) begin
        mst_mie <= mst_mpie; mst_mpie <= 1'b1;
      end else if (csr_we) begin
        unique case (csr_num)
          CSR_MSTATUS  : begin mst_mie <= csr_wdata[3]; mst_mpie <= csr_wdata[7]; end
          CSR_MTVEC    : mtvec_r           <= {csr_wdata[XLEN-1:2], 2'b00};
          CSR_MSCRATCH : mscratch_r        <= csr_wdata;
          CSR_MEPC     : mepc_r            <= {csr_wdata[XLEN-1:2], 2'b00};
          CSR_MCAUSE   : mcause_r          <= csr_wdata;
          CSR_MTVAL    : mtval_r           <= csr_wdata;
          // full width: the other half must not pick up this cycle's carry
          CSR_MCYCLE   : mcycle_r          <= {mcycle_r[63:32], csr_wdata};
          CSR_MCYCLEH  : mcycle_r          <= {csr_wdata, mcycle_r[31:0]};
          CSR_MINSTRET : minstret_r[31:0]  <= csr_wdata;
          CSR_MINSTRETH: minstret_r[63:32] <= csr_wdata;
          default: ;
        endcase
      end
    end
  end
  wire [XLEN-1:0] trap_target = mtvec_r;
  wire [XLEN-1:0] mret_target = mepc_r;
  wire            x_kill      = x_exc;

  // ==========================================================================
  // X : redirect, applied from a register one cycle later
  // ==========================================================================
  wire rdr_d = x_go && (x_kill || is_mret || is_fencei || x_mispred);
  logic            dbg_resume;
  logic [XLEN-1:0] dpc;
  always_ff @(posedge clk) begin
    if (rst) rdr_q <= 1'b0;
    else     rdr_q <= rdr_d || q_capv || dbg_resume;
    rdr_tgt_q <= dbg_resume ? dpc :
                 q_capv     ? TRAP_VECTOR :
                 x_kill     ? trap_target :
                 is_mret    ? mret_target :
                 x_taken    ? x_target : x_seq;
  end

  wire x_link  = (rd == 5'd1) || (rd == 5'd5);
  wire x_rlink = (rs1 == 5'd1) || (rs1 == 5'd5);
  assign ras_go     = x_go && is_cti;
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
  // the ALU result passes one level of selection only
  logic [XLEN-1:0] x_early;
  always_comb begin
    if      (is_lui)            x_early = imm_u;
    else if (is_auipc)          x_early = x_pcrel;
    else if (is_csr)            x_early = csr_rdata;
    else if (is_custom)         x_early = cap_base;                                 // BSETBND
    else                        x_early = x_seq;                                    // JAL, JALR
  end
  wire x_is_alu = (opcode[6:0] == OP_OPIMM) || (opcode[6:0] == OP_OP && !is_div);
  wire x_is_ls  = is_load || is_store;                                 // W needs the address
  assign x_res = ({XLEN{x_is_alu}} & alu_y) | ({XLEN{x_is_ls}} & ls_addr) |
                 ({XLEN{!x_is_alu && !x_is_ls}} & x_early);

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
  logic            w_f7b0, w_chk;
  logic            w_late3;
  logic [XLEN-1:0] w_opc;
  wire x_slow = is_load || is_mul ||
                (is_custom && !is_bsetbnd);

  always_ff @(posedge clk) begin
    if (rst) begin
      w_valid_r <= 1'b0; w_we <= 1'b0; w_slow <= 1'b0;
    end else if (!w_busy) begin
      w_valid_r  <= x_commit && !is_div;
      w_we       <= wr_rd && legal && (rd != 5'd0) && !x_kill;
      w_slow     <= x_slow;
      w_rd       <= rd;
      w_pc       <= x_pc;
      w_instr    <= x_instr;
      w_alu      <= x_res;
      w_opa      <= m1 ? w_alu : n1 ? b_res : rf_rd1;
      w_opb      <= m2 ? w_alu : n2 ? b_res : rf_rd2;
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
      w_chk      <= chk_ok;
      w_late3    <= w_wr && (w_rd == rd);
      w_opc      <= (b_wr && (b_rd == rd)) ? b_res : rf_rd3;
      w_slow2    <= is_custom && ((funct3 == 3'd0 && !funct7[0]) || funct3 == 3'd3);   // BDOT, BMAC
    end
  end

  // Operands of units in W. The previous instruction's result, if it is one, is in B.
  wire [XLEN-1:0] wa = w_late1 ? b_val : w_opa;
  wire [XLEN-1:0] wb = w_late2 ? b_val : w_opb;

  // ==========================================================================
  // Data memory: X drives the address phase
  // ==========================================================================
  assign w_busy     = 1'b0;            // every access takes one beat
  assign dmem_addr  = {ls_addr[XLEN-1:2], 2'b00};
  // capability, alignment and width are the only traps a memory access can take
  wire   x_mem_go   = x_go && legal && !x_capv && !x_misal;
  assign dmem_re    = x_mem_go && is_load;
  assign dmem_we    = x_mem_go && is_store;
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
  wire [XLEN-1:0] bred = (wb[0] ? s8(wa[7:0])   : 32'sd0) + (wb[1] ? s8(wa[15:8])  : 32'sd0) +
                         (wb[2] ? s8(wa[23:16]) : 32'sd0) + (wb[3] ? s8(wa[31:24]) : 32'sd0);
  wire [XLEN-1:0] ssum = wa + wb;
  wire            sovf = (wa[31] == wb[31]) && (ssum[31] != wa[31]);
  wire [XLEN-1:0] bsat = sovf ? {wa[31], {31{!wa[31]}}} : ssum;
  always_comb unique case (w_f3[1:0])
    2'd0:    cu_val = bsat;
    2'd1:    cu_val = w_f7b0 ? {31'd0, w_chk} : w_alu;          // BCHKB : BSETBND, compared in X
    2'd2:    cu_val = bred;
    default: cu_val = mul_p[31:0];                              // BMAC: product
  endcase
  // second half, in B: BDOT adds its products, BMAC its accumulator. An accumulator written
  // by the instruction just before comes from b_last, so BMACs chain every cycle.
  logic signed [15:0] b_pp [0:3];
  logic               b_mac, b_late3;
  logic [XLEN-1:0]    b_opc, b_last;
  always_ff @(posedge clk) begin
    b_slow <= w_slow2 && !rst;
    b_mac  <= w_f3[0]; b_late3 <= w_late3; b_opc <= w_opc; b_last <= b_res;
    for (int i = 0; i < 4; i++) b_pp[i] <= pp[i];
  end
  wire signed [15:0] b_ppd [0:3];                  // DOT_DSP: the same registers in DSP blocks
  generate if (DOT_DSP) begin : g_dot
    for (genvar gi = 0; gi < 4; gi++) begin : r
      (* use_dsp = "yes" *) logic signed [15:0] m;
      // only the multiplier goes into the DSP block, not the adders and muxes behind it
      (* keep = "true" *) wire signed [15:0] mk = m;
      always_ff @(posedge clk) m <= $signed(wa[8*gi +: 8]) * $signed(wb[8*gi +: 8]);
      assign b_ppd[gi] = mk;
    end
  end endgenerate
  wire [XLEN-1:0] b_dot = DOT_DSP ? 32'(b_ppd[0]) + 32'(b_ppd[1]) + 32'(b_ppd[2]) + 32'(b_ppd[3])
                                   : 32'(b_pp[0]) + 32'(b_pp[1]) + 32'(b_pp[2]) + 32'(b_pp[3]);
  wire [XLEN-1:0] b_acc = b_val + (b_late3 ? b_last : b_opc);
  assign b_res = !b_slow ? b_val : b_mac ? b_acc : b_dot;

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

  logic [XLEN-1:0] b_pc, b_instr;
  always_ff @(posedge clk) begin
    if (rst) begin
      b_valid <= 1'b0; b_we <= 1'b0;
    end else begin
      b_valid <= w_done;
      b_we    <= w_we;
    end
    b_rd <= w_rd; b_val <= w_val; b_pc <= w_pc; b_instr <= w_instr;
  end

  assign rf_ra1 = rs1;
  assign rf_we  = div_wb ? (div_rd != 5'd0) : b_wr;
  assign rf_wa  = div_wb ? div_rd  : b_rd;
  assign rf_wd  = div_wb ? div_val : b_res;
  assign retire_valid  = b_valid || div_wb;
  assign retire_pc     = div_wb ? div_pc    : b_pc;
  assign retire_instr  = div_wb ? div_instr : b_instr;
  assign retire_rd_we  = rf_we;
  assign retire_rd     = rf_wa;
  assign retire_rd_val = rf_wd;
  // no debug support in this core
  assign dbg_mode = 1'b0; assign dbg_freeze = 1'b0; assign dbg_resume = 1'b0; assign dpc = '0;
endmodule
