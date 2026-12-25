// ============================================================================
// three_sipp_es_core.sv — "3-SIPP-ES": the OR5 FLAGSHIP.
//
// 3-SIPP-ES is the "does-everything" flagship of the OR5 RISC-V family. It
// is a DISTINCT, from-scratch RV32IM core (it does NOT instantiate any other
// core) whose original pipeline CONVERGES five proven family capabilities into
// ONE datapath. It reuses only the shared STATELESS math leaf cells
// (three_sipp_esr_pkg types, three_sipp_esr_alu, three_sipp_esr_muldiv, three_sipp_esr_immgen,
// three_sipp_esr_regfile); every control path, hazard mechanism, capability datapath,
// MAC/reduce datapath and scoreboard below is original to 3-SIPP-ES.
//
//   MICROARCHITECTURE — a compact 3-stage in-order RV32IM machine with an
//   out-of-order writeback tail:
//     Stage 1  IF : PC + single-cycle instruction fetch.
//     Stage 2  DE : decode + register read + EXECUTE (ALU / flagship datapaths /
//                   branch resolve / AGU + capability check) in one comb stage.
//     Stage 3  WB : result mux + register writeback.
//   A long-latency flagship op (BMAC) and the M-extension launch into a
//   SCOREBOARD and complete OUT OF ORDER via a dedicated writeback port while
//   independent single-cycle ops keep retiring in the main pipe.
//
//   CONVERGED FLAGSHIP CAPABILITIES  (all custom-0, opcode 0x0B):
//   (a) HAZARD SCOREBOARD : a per-register busy scoreboard lets
//       independent single-cycle ops complete while a multi-cycle op (BMAC or
//       mul/div) is in flight; the long op writes back out of order. A younger
//       op that reads/writes a busy register interlocks until it drains.
//   (b) CAPABILITY BOUNDS-CHECK  (mist_s-class): an in-core capability
//       {cap_base, cap_len, cap_valid} bounds EVERY data access; an out-of-bounds
//       load/store is suppressed and a precise capability fault is raised
//       (redirect to a trap vector, sticky fault-addr latch).
//   (c) FUSED / SATURATING MAC  (three_sipp_em-class): BDOT = signed int8x4
//       fused dot-product; BSAT = signed saturating fixed-point add (clamps to
//       [INT32_MIN, INT32_MAX] instead of wrapping).
//   (d) SIMT-STYLE LANE REDUCE  (mist_ep2-class): BRED reduces the four signed
//       int8 lanes of rs1 to a scalar sum, with a per-lane predicate mask taken
//       from the low nibble of rs2 (active-lane reduction, like a warp reduce).
//   (e) PQC MMIO  (mist_q-class): a TRNG + capability-ID + sponge block lives in
//       three_sipp_es_soc.sv at 0x1000_0000 (this core issues ordinary loads/stores
//       to it; the capability window is opened to cover it in the smoke).
//
//   PRIVILEGED STATE — machine mode only (no U/S mode, no PMP, no virtual
//   memory). Zicsr provides the M-mode CSRs (mstatus/misa/mie/mtvec/mscratch/
//   mepc/mcause/mtval/mip, mcycle(h)/minstret(h) and their read-only cycle/
//   instret aliases, mvendorid/marchid/mimpid/mhartid); ECALL, EBREAK, illegal
//   instructions and misaligned data/fetch addresses trap to mtvec, and MRET
//   returns through mepc. The capability fault of (b) keeps its own dedicated
//   TRAP_VECTOR and takes priority over a misaligned-address exception.
//
//   Custom-0 (0x0B) encoding used by this core:
//     funct3=0 funct7=0 : BDOT    rd,rs1,rs2   int8x4 signed fused dot-product
//     funct3=0 funct7=1 : BSAT    rd,rs1,rs2   saturating signed 32-bit add
//     funct3=1 funct7=0 : BSETBND rd,rs1,rs2   cap_base<=rs1, cap_len<=rs2,
//                                              rd<=old base; sets cap_valid
//     funct3=1 funct7=1 : BCHKB   rd,rs1       rd<=1 if rs1 in [base,base+len)
//     funct3=2 (any f7) : BRED    rd,rs1,rs2   masked int8x4 lane-reduce (sum)
//     funct3=3 (any f7) : BMAC    rd,rs1,rs2   multi-cycle 32x32 MAC into rd
//                                              (rd += rs1*rs2), scoreboard-tracked
// ============================================================================
`include "three_sipp_esr_pkg.sv"

module three_sipp_es_core
  import three_sipp_esr_pkg::*;
#(
  parameter logic [XLEN-1:0] TRAP_VECTOR = 32'h0000_0004, // cap-fault handler PC
  parameter logic [XLEN-1:0] RESET_PC    = 32'h0000_0000  // PC out of reset
)(
  input  logic              clk,
  input  logic              rst,
  // instruction memory (single-cycle, word addressed)
  output logic [XLEN-1:0]   imem_addr,
  input  logic [XLEN-1:0]   imem_rdata,
  // data memory
  output logic [XLEN-1:0]   dmem_addr,
  output logic              dmem_re,
  output logic              dmem_we,
  output logic [3:0]        dmem_be,
  output logic [XLEN-1:0]   dmem_wdata,
  input  logic [XLEN-1:0]   dmem_rdata,
  // retire trace
  output logic              retire_valid,
  output logic [XLEN-1:0]   retire_pc,
  output logic [XLEN-1:0]   retire_instr,
  output logic              retire_rd_we,
  output logic [4:0]        retire_rd,
  output logic [XLEN-1:0]   retire_rd_val,
  // capability fault observability
  output logic              cap_fault_o,
  output logic [XLEN-1:0]   cap_fault_addr_o
);
  localparam logic [6:0] OP_CUSTOM0 = 7'b0001011;   // 0x0B (custom-0)
  // custom-0 funct3 selects
  localparam logic [2:0] F3_MAC0   = 3'd0;  // BDOT (f7=0) / BSAT (f7=1)
  localparam logic [2:0] F3_CAP    = 3'd1;  // BSETBND (f7=0) / BCHKB (f7=1)
  localparam logic [2:0] F3_RED    = 3'd2;  // BRED
  localparam logic [2:0] F3_BMAC   = 3'd3;  // BMAC (multi-cycle, scoreboarded)

  // ==========================================================================
  // Stage 1 : IF
  // ==========================================================================
  logic [XLEN-1:0] pc;
  logic            de_valid;
  logic [XLEN-1:0] de_pc, de_instr;

  assign imem_addr = pc;

  // ---- fetch prediction (FETCH_PREDICT=0 to disable) -------------------------
  // JAL: target is known from the instruction, so follow it from fetch.
  // Returns (jalr x0, 0(x1|x5)): predicted from a 4-entry stack, checked in DE.
  // The stack updates only for instructions that enter DE, and DE redirects drop
  // the fetched one, so wrong-path instructions never touch it.
  localparam bit FETCH_PREDICT = 1'b1;
  logic [XLEN-1:0] ras [0:3];
  logic [1:0]      ras_sp;                       // next free slot (wraps)
  logic            de_pred;                      // DE instr already redirected fetch
  logic [XLEN-1:0] de_pred_target;
  wire             f_jal  = imem_rdata[6:0] == 7'b1101111;
  wire             f_call = (f_jal || imem_rdata[6:0] == 7'b1100111) &&
                            (imem_rdata[11:7] == 5'd1 || imem_rdata[11:7] == 5'd5);
  wire             f_ret  = imem_rdata[6:0] == 7'b1100111 && imem_rdata[14:12] == 3'b000 &&
                            imem_rdata[11:7] == 5'd0 && imem_rdata[31:20] == 12'd0 &&
                            (imem_rdata[19:15] == 5'd1 || imem_rdata[19:15] == 5'd5);
  wire [XLEN-1:0]  f_jal_target = pc + {{12{imem_rdata[31]}}, imem_rdata[19:12],
                                        imem_rdata[20], imem_rdata[30:21], 1'b0};
  wire             f_pred = FETCH_PREDICT && (f_jal || f_ret);
  wire [XLEN-1:0]  f_pred_target = f_jal ? f_jal_target : ras[ras_sp - 2'd1];

  // ==========================================================================
  // WB-stage carries (produced by DE, consumed one cycle later).
  // ==========================================================================
  logic            wb_valid;
  logic [XLEN-1:0] wb_pc, wb_instr;
  logic [4:0]      wb_rd;
  logic            wb_rd_we;
  logic [XLEN-1:0] wb_val;

  // ==========================================================================
  // Stage 2 : DE — decode fields
  // ==========================================================================
  wire [6:0] opcode = de_instr[6:0];
  wire [4:0] rd     = de_instr[11:7];
  wire [2:0] funct3 = de_instr[14:12];
  wire [4:0] rs1    = de_instr[19:15];
  wire [4:0] rs2    = de_instr[24:20];
  wire [6:0] funct7 = de_instr[31:25];

  wire [XLEN-1:0] imm_i, imm_s, imm_b, imm_u, imm_j;
  three_sipp_esr_immgen u_imm (
    .instr(de_instr), .imm_i(imm_i), .imm_s(imm_s),
    .imm_b(imm_b), .imm_u(imm_u), .imm_j(imm_j)
  );

  // ==========================================================================
  // (a) SCOREBOARD — the architectural GPRs live in `shadow_regs` (this core's
  // single register-state array), plus a per-register busy bitmap. shadow_regs
  // absorbs BOTH writeback streams — the in-order main pipe AND the
  // out-of-order long-op tail — into different indices in the same cycle, so it
  // needs no write-port arbitration (unlike a 1-write-port RF). The busy bitmap
  // is set when a long op is launched to rd and cleared when it completes. All
  // operand reads (rs1/rs2/rd_old) source from shadow_regs with WB forwarding.
  // A shared 1-write-port three_sipp_esr_regfile cannot carry two simultaneous
  // writebacks to distinct regs, so 3-SIPP-ES owns its register state directly.
  // ==========================================================================
  logic [XLEN-1:0] shadow_regs [0:31];
  logic [31:0]     sb_busy;              // scoreboard: reg busy (long op targets it)
  integer si;
  initial begin
    for (si = 0; si < 32; si = si + 1) shadow_regs[si] = 32'd0;
    sb_busy = 32'd0;
  end

  // ---- operand forwarding: newest value wins. Priority: in-flight WB (this
  // cycle's main-pipe result) > shadow (last committed) . The long-op tail
  // writes the shadow when it completes, so shadow already carries it.
  wire [XLEN-1:0] wb_result = wb_val;
  wire fwd_rs1 = wb_valid && wb_rd_we && (wb_rd != 5'd0) && (wb_rd == rs1);
  wire fwd_rs2 = wb_valid && wb_rd_we && (wb_rd != 5'd0) && (wb_rd == rs2);
  wire [XLEN-1:0] op_rs1 = (rs1 == 5'd0) ? 32'd0 : (fwd_rs1 ? wb_result : shadow_regs[rs1]);
  wire [XLEN-1:0] op_rs2 = (rs2 == 5'd0) ? 32'd0 : (fwd_rs2 ? wb_result : shadow_regs[rs2]);
  wire fwd_rd  = wb_valid && wb_rd_we && (wb_rd != 5'd0) && (wb_rd == rd);
  wire [XLEN-1:0] rd_old = (rd == 5'd0) ? 32'd0 : (fwd_rd ? wb_result : shadow_regs[rd]);

  // ==========================================================================
  // DE : decode -> control
  // ==========================================================================
  alu_op_e   alu_op;
  logic      alu_use_imm;
  logic [XLEN-1:0] alu_b_imm;
  logic      is_branch, is_jal, is_jalr, is_lui, is_auipc;
  logic      is_load, is_store, is_op, is_opimm, is_system, is_mext;
  logic      is_custom0;
  logic      is_csr, is_ecall, is_ebreak, is_mret;
  br_op_e    br_op;
  logic      wr_rd;
  logic      illegal;

  always_comb begin
    alu_op      = ALU_ADD;
    alu_use_imm = 1'b0;
    alu_b_imm   = imm_i;
    is_branch   = 1'b0; is_jal = 1'b0; is_jalr = 1'b0;
    is_lui      = 1'b0; is_auipc = 1'b0;
    is_load     = 1'b0; is_store = 1'b0; is_op = 1'b0; is_opimm = 1'b0;
    is_system   = 1'b0; is_mext = 1'b0; is_custom0 = 1'b0;
    is_csr      = 1'b0; is_ecall = 1'b0; is_ebreak = 1'b0; is_mret = 1'b0;
    br_op       = BR_NONE;
    wr_rd       = 1'b0;
    illegal     = 1'b0;

    unique case (opcode)
      OP_LUI: begin
        is_lui = 1'b1; wr_rd = 1'b1;
        alu_op = ALU_PASS_B; alu_use_imm = 1'b1; alu_b_imm = imm_u;
      end
      OP_AUIPC: begin
        is_auipc = 1'b1; wr_rd = 1'b1;
        alu_op = ALU_ADD; alu_use_imm = 1'b1; alu_b_imm = imm_u;
      end
      OP_JAL:  begin is_jal  = 1'b1; wr_rd = 1'b1; end
      OP_JALR: begin is_jalr = 1'b1; wr_rd = 1'b1; end
      OP_BRANCH: begin
        is_branch = 1'b1;
        unique case (funct3)
          3'b000: br_op = BR_EQ;  3'b001: br_op = BR_NE;
          3'b100: br_op = BR_LT;  3'b101: br_op = BR_GE;
          3'b110: br_op = BR_LTU; 3'b111: br_op = BR_GEU;
          default: illegal = 1'b1;
        endcase
      end
      OP_LOAD: begin
        is_load = 1'b1; wr_rd = 1'b1;
        alu_op = ALU_ADD; alu_use_imm = 1'b1; alu_b_imm = imm_i;
      end
      OP_STORE: begin
        is_store = 1'b1;
        alu_op = ALU_ADD; alu_use_imm = 1'b1; alu_b_imm = imm_s;
      end
      OP_OPIMM: begin
        is_opimm = 1'b1; wr_rd = 1'b1; alu_use_imm = 1'b1; alu_b_imm = imm_i;
        unique case (funct3)
          3'b000: alu_op = ALU_ADD;
          3'b010: alu_op = ALU_SLT;
          3'b011: alu_op = ALU_SLTU;
          3'b100: alu_op = ALU_XOR;
          3'b110: alu_op = ALU_OR;
          3'b111: alu_op = ALU_AND;
          // RV32 shift-immediate: shamt is instr[24:20]; instr[31:25] must be
          // 0 (SLLI/SRLI) or 0100000 (SRAI). A set shamt[5] is illegal.
          3'b001: begin
            alu_op = ALU_SLL;
            if (funct7 != 7'b0000000) illegal = 1'b1;
          end
          3'b101: begin
            if (funct7 == 7'b0100000)      alu_op = ALU_SRA;
            else if (funct7 == 7'b0000000) alu_op = ALU_SRL;
            else begin alu_op = ALU_SRL;   illegal = 1'b1; end
          end
          default: illegal = 1'b1;
        endcase
      end
      OP_OP: begin
        wr_rd = 1'b1;
        if (funct7 == 7'b0000001) begin
          is_mext = 1'b1;
        end else begin
          is_op = 1'b1;
          // only funct7 0000000, plus 0100000 for SUB/SRA, are defined
          if (funct7 != 7'b0000000 &&
              !(funct7 == 7'b0100000 && (funct3 == 3'b000 || funct3 == 3'b101)))
            illegal = 1'b1;
          unique case (funct3)
            3'b000: begin if (funct7[5]) alu_op = ALU_SUB; else alu_op = ALU_ADD; end
            3'b001: alu_op = ALU_SLL;
            3'b010: alu_op = ALU_SLT;
            3'b011: alu_op = ALU_SLTU;
            3'b100: alu_op = ALU_XOR;
            3'b101: begin if (funct7[5]) alu_op = ALU_SRA; else alu_op = ALU_SRL; end
            3'b110: alu_op = ALU_OR;
            3'b111: alu_op = ALU_AND;
            default: illegal = 1'b1;
          endcase
        end
      end
      OP_CUSTOM0: begin
        is_custom0 = 1'b1;
        // BCHKB (f3=1,f7=1) writes rd; BSETBND writes rd (old base); BDOT/BSAT/
        // BRED write rd; BMAC writes rd (multi-cycle). All write rd.
        wr_rd = 1'b1;
      end
      OP_SYSTEM: begin
        is_system = 1'b1;
        if (funct3 == 3'b000) begin
          unique case (de_instr[31:20])
            12'h000: is_ecall  = 1'b1;
            12'h001: is_ebreak = 1'b1;
            12'h302: is_mret   = 1'b1;
            12'h105: ;                      // WFI retires as a NOP
            default: illegal = 1'b1;
          endcase
        end else if (funct3 == 3'b100) begin
          illegal = 1'b1;                   // no SYSTEM encoding with funct3=4
        end else begin
          is_csr = 1'b1; wr_rd = 1'b1;      // CSRRW/S/C and the immediate forms
        end
      end
      OP_FENCE: ;                    // NOP
      default: illegal = 1'b1;
    endcase
  end

  // ==========================================================================
  // DE : EXECUTE — base ALU
  // ==========================================================================
  wire [XLEN-1:0] alu_a =
        is_auipc ? de_pc :
        is_lui   ? 32'd0 : op_rs1;
  wire [XLEN-1:0] alu_b = alu_use_imm ? alu_b_imm : op_rs2;
  wire [XLEN-1:0] alu_y;
  three_sipp_esr_alu u_alu (.op(alu_op), .a(alu_a), .b(alu_b), .y(alu_y));

  // ==========================================================================
  // (c) FUSED int8x4 dot-product (BDOT) + SATURATING add (BSAT)
  // ==========================================================================
  wire signed [7:0] d0 = op_rs1[7:0],   d1 = op_rs1[15:8];
  wire signed [7:0] d2 = op_rs1[23:16], d3 = op_rs1[31:24];
  wire signed [7:0] e0 = op_rs2[7:0],   e1 = op_rs2[15:8];
  wire signed [7:0] e2 = op_rs2[23:16], e3 = op_rs2[31:24];
  wire signed [15:0] pp0 = d0*e0, pp1 = d1*e1, pp2 = d2*e2, pp3 = d3*e3;
  wire signed [31:0] bdot =
        $signed({{16{pp0[15]}},pp0}) + $signed({{16{pp1[15]}},pp1}) +
        $signed({{16{pp2[15]}},pp2}) + $signed({{16{pp3[15]}},pp3});

  // Saturating signed 32-bit add: rs1 + rs2 clamped to [INT32_MIN,INT32_MAX].
  wire signed [32:0] sat_sum = $signed({op_rs1[31],op_rs1}) + $signed({op_rs2[31],op_rs2});
  wire [XLEN-1:0] bsat =
        (sat_sum >  $signed(33'sh0_7FFF_FFFF)) ? 32'h7FFF_FFFF :
        (sat_sum <  $signed(33'sh1_8000_0000)) ? 32'h8000_0000 :
        sat_sum[31:0];

  // ==========================================================================
  // (d) SIMT-style masked lane REDUCE (BRED): sum the four signed int8 lanes of
  // rs1 whose predicate bit in rs2[3:0] is set (active-lane warp reduce).
  // ==========================================================================
  wire signed [31:0] l0 = op_rs2[0] ? $signed({{24{d0[7]}},d0}) : 32'sd0;
  wire signed [31:0] l1 = op_rs2[1] ? $signed({{24{d1[7]}},d1}) : 32'sd0;
  wire signed [31:0] l2 = op_rs2[2] ? $signed({{24{d2[7]}},d2}) : 32'sd0;
  wire signed [31:0] l3 = op_rs2[3] ? $signed({{24{d3[7]}},d3}) : 32'sd0;
  wire [XLEN-1:0] bred = l0 + l1 + l2 + l3;

  // ==========================================================================
  // (b) CAPABILITY register + bounds check
  // ==========================================================================
  logic [XLEN-1:0] cap_base, cap_len;
  logic            cap_valid;
  logic [XLEN-1:0] cap_fault_addr;
  logic            cap_fault_sticky;
  assign cap_fault_addr_o = cap_fault_addr;

  // custom-0 sub-decode
  wire is_bdot    = is_custom0 && (funct3 == F3_MAC0) && (funct7 == 7'd0);
  wire is_bsat    = is_custom0 && (funct3 == F3_MAC0) && (funct7 == 7'd1);
  wire is_bsetbnd = is_custom0 && (funct3 == F3_CAP)  && (funct7 == 7'd0);
  wire is_bchkb   = is_custom0 && (funct3 == F3_CAP)  && (funct7 == 7'd1);
  wire is_bred    = is_custom0 && (funct3 == F3_RED);
  wire is_bmac    = is_custom0 && (funct3 == F3_BMAC);

  // in-bounds test: base <= addr AND addr+size <= base+len, in 33-bit math.
  function automatic [2:0] mem_size(input [2:0] f3);
    unique case (f3[1:0])
      2'b00:   mem_size = 3'd1;   // byte
      2'b01:   mem_size = 3'd2;   // half
      default: mem_size = 3'd4;   // word
    endcase
  endfunction
  wire [XLEN-1:0] mem_eaddr = alu_y;              // rs1 + imm effective address
  wire [2:0]      acc_sz    = mem_size(funct3);
  wire [32:0] lo_ok = {1'b0, mem_eaddr} - {1'b0, cap_base};             // >=0 => in
  wire [32:0] end_acc = {1'b0, mem_eaddr} + {30'b0, acc_sz};            // addr+size
  wire [32:0] cap_end = {1'b0, cap_base} + {1'b0, cap_len};             // base+len
  wire in_bounds = cap_valid &&
                   (mem_eaddr >= cap_base) &&
                   (end_acc <= cap_end);
  // BCHKB queries an arbitrary address in rs1 (word-sized probe).
  wire [32:0] chk_end = {1'b0, op_rs1} + 33'd1;
  wire chk_ok = cap_valid && (op_rs1 >= cap_base) && (chk_end <= cap_end);

  // A data access that violates the capability -> fault, suppress the access.
  wire mem_access   = de_valid && (is_load || is_store);
  wire cap_violation = mem_access && !in_bounds;

  // Address-misaligned data access (this core has no misaligned-access
  // hardware): a standard load/store-address-misaligned exception. The
  // capability check is this core's own mechanism and keeps priority.
  wire mem_misaligned = mem_access && !cap_violation &&
        ((acc_sz == 3'd4 && mem_eaddr[1:0] != 2'b00) ||
         (acc_sz == 3'd2 && mem_eaddr[0]));

  // ==========================================================================
  // Zicsr : machine-mode CSR file + trap state.
  // 3-SIPP-ES executes entirely in machine mode (no U/S mode, no PMP, no
  // virtual memory), so mstatus.MPP is hardwired to 2'b11 and only MIE/MPIE
  // are stateful. mtvec is direct mode only (MODE hardwired to 0).
  // ==========================================================================
  // CSR numbers the shared three_sipp_esr_pkg does not carry.
  localparam logic [11:0] CSR_MIMPID    = 12'hF13;
  localparam logic [11:0] CSR_CYCLE     = 12'hC00;
  localparam logic [11:0] CSR_INSTRET   = 12'hC02;
  localparam logic [11:0] CSR_CYCLEH    = 12'hC80;
  localparam logic [11:0] CSR_INSTRETH  = 12'hC82;
  localparam logic [XLEN-1:0] MISA_RV32IM = 32'h4000_1100;  // MXL=1, I, M

  logic            mst_mie, mst_mpie;
  logic [XLEN-1:0] mie_r, mtvec_r, mscratch_r, mepc_r, mcause_r, mtval_r;
  logic [63:0]     mcycle_r, minstret_r;

  wire [11:0]      csr_addr    = de_instr[31:20];
  wire [XLEN-1:0]  mstatus_val = {19'd0, 2'b11, 3'd0, mst_mpie, 3'd0, mst_mie, 3'd0};

  logic [XLEN-1:0] csr_rdata;
  logic            csr_unknown;
  always_comb begin
    csr_unknown = 1'b0;
    unique case (csr_addr)
      CSR_MSTATUS  : csr_rdata = mstatus_val;
      CSR_MISA     : csr_rdata = MISA_RV32IM;
      CSR_MIE      : csr_rdata = mie_r;
      CSR_MTVEC    : csr_rdata = mtvec_r;
      CSR_MSCRATCH : csr_rdata = mscratch_r;
      CSR_MEPC     : csr_rdata = mepc_r;
      CSR_MCAUSE   : csr_rdata = mcause_r;
      CSR_MTVAL    : csr_rdata = mtval_r;
      CSR_MIP      : csr_rdata = 32'd0;          // no interrupt sources
      CSR_MCYCLE,   CSR_CYCLE    : csr_rdata = mcycle_r[31:0];
      CSR_MCYCLEH,  CSR_CYCLEH   : csr_rdata = mcycle_r[63:32];
      CSR_MINSTRET, CSR_INSTRET  : csr_rdata = minstret_r[31:0];
      CSR_MINSTRETH,CSR_INSTRETH : csr_rdata = minstret_r[63:32];
      CSR_MVENDORID, CSR_MARCHID, CSR_MIMPID, CSR_MHARTID: csr_rdata = 32'd0;
      default: begin csr_rdata = 32'd0; csr_unknown = 1'b1; end
    endcase
  end

  wire [XLEN-1:0] csr_src    = funct3[2] ? {27'd0, rs1} : op_rs1;  // uimm or rs1
  wire            csr_wen    = is_csr && ((funct3[1:0] == 2'b01) || (rs1 != 5'd0));
  logic [XLEN-1:0] csr_wdata;
  always_comb begin
    unique case (funct3[1:0])
      2'b01:   csr_wdata = csr_src;                 // CSRRW / CSRRWI
      2'b10:   csr_wdata = csr_rdata |  csr_src;    // CSRRS / CSRRSI
      default: csr_wdata = csr_rdata & ~csr_src;    // CSRRC / CSRRCI
    endcase
  end
  // Writing a read-only CSR (top two address bits 11) is illegal, as is any
  // CSR this core does not implement.
  wire csr_illegal = is_csr && (csr_unknown || (csr_wen && (csr_addr[11:10] == 2'b11)));

  // A write to either half of minstret suppresses that instruction's retire
  // increment (see the sequential block).
  wire csr_wr_instret = de_commits && is_csr && csr_wen &&
        ((csr_addr == CSR_MINSTRET) || (csr_addr == CSR_MINSTRETH));

  // ==========================================================================
  // DE : branch / jump resolution
  // ==========================================================================
  logic branch_taken;
  always_comb begin
    unique case (br_op)
      BR_EQ : branch_taken = (op_rs1 == op_rs2);
      BR_NE : branch_taken = (op_rs1 != op_rs2);
      BR_LT : branch_taken = ($signed(op_rs1) <  $signed(op_rs2));
      BR_GE : branch_taken = ($signed(op_rs1) >= $signed(op_rs2));
      BR_LTU: branch_taken = (op_rs1 <  op_rs2);
      BR_GEU: branch_taken = (op_rs1 >= op_rs2);
      default: branch_taken = 1'b0;
    endcase
  end
  wire [XLEN-1:0] jalr_target = (op_rs1 + imm_i) & ~32'd1;
  wire [XLEN-1:0] br_target   = de_pc + imm_b;
  wire [XLEN-1:0] jal_target  = de_pc + imm_j;

  // ==========================================================================
  // DE : data-memory AGU (single-cycle, ALIGNED sub-word). Access suppressed on
  // a capability violation.
  // ==========================================================================
  wire [1:0] mem_off = mem_eaddr[1:0];
  logic [31:0] st_raw;
  always_comb begin
    unique case (funct3)
      3'b000:  st_raw = {24'b0, op_rs2[7:0]};    // SB
      3'b001:  st_raw = {16'b0, op_rs2[15:0]};   // SH
      default: st_raw = op_rs2;                  // SW
    endcase
  end
  wire [3:0] be_all = (funct3 == 3'b000) ? 4'h1 :
                      (funct3 == 3'b001) ? 4'h3 : 4'hF;

  // memory driven only when not stalled, not a capability violation and not a
  // misaligned access (both of those trap instead)
  wire do_access = mem_access && !de_stall && !cap_violation && !mem_misaligned;
  assign dmem_addr  = {mem_eaddr[XLEN-1:2], 2'b00};
  assign dmem_re    = do_access && is_load;
  assign dmem_we    = do_access && is_store;
  assign dmem_be    = is_store ? (be_all << mem_off) : 4'b0000;
  assign dmem_wdata = st_raw << {mem_off, 3'b000};

  // load result assembly (aligned)
  wire [63:0] ld_sh  = {32'b0, dmem_rdata} >> {mem_off, 3'b000};
  wire [7:0]  lb_b   = ld_sh[7:0];
  wire [15:0] lh_h   = ld_sh[15:0];
  logic [XLEN-1:0] load_ext;
  always_comb begin
    unique case (funct3)
      3'b000:  load_ext = {{24{lb_b[7]}},  lb_b};
      3'b001:  load_ext = {{16{lh_h[15]}}, lh_h};
      3'b100:  load_ext = {24'd0, lb_b};
      3'b101:  load_ext = {16'd0, lh_h};
      default: load_ext = ld_sh[31:0];
    endcase
  end

  // ==========================================================================
  // (a) SCOREBOARD long-op unit: M-extension (mul/div) and BMAC share one
  // multi-cycle slot. Launch into the scoreboard, stall only on a true data
  // hazard against the busy register, complete OUT OF ORDER via a dedicated
  // writeback that races ahead-retired younger single-cycle ops.
  // ==========================================================================
  logic            lo_inflight;   // a long op is in flight
  logic [4:0]      lo_rd;         // its destination
  logic [XLEN-1:0] lo_pc, lo_instr;
  logic            lo_is_bmac;    // BMAC (vs mul/div)
  logic [XLEN-1:0] lo_acc;        // BMAC accumulate base (rd_old)

  // muldiv leaf (also used to form BMAC's rs1*rs2 product via MD_MUL)
  md_op_e md_op;
  always_comb begin
    if (is_bmac) md_op = MD_MUL;
    else unique case (funct3)
      3'b000: md_op = MD_MUL;   3'b001: md_op = MD_MULH;
      3'b010: md_op = MD_MULHSU;3'b011: md_op = MD_MULHU;
      3'b100: md_op = MD_DIV;   3'b101: md_op = MD_DIVU;
      3'b110: md_op = MD_REM;   default: md_op = MD_REMU;
    endcase
  end

  wire is_longop = is_mext || is_bmac;

  // Scoreboard data hazard: the instruction in DE reads or writes a register a
  // long op is still computing. Because rd_old for BMAC also reads a reg, we
  // check rs1, rs2, and rd against the busy bitmap.
  wire sb_hazard = de_valid &&
        ( (rs1 != 5'd0 && sb_busy[rs1]) ||
          (rs2 != 5'd0 && sb_busy[rs2]) ||
          (wr_rd && rd != 5'd0 && sb_busy[rd]) );

  // launch a long op: DE holds a long op, no other long op in flight, no hazard.
  wire lo_launch = de_valid && is_longop && !lo_inflight && !sb_hazard && !exc_any;
  wire lo_start  = lo_launch;

  logic            md_busy, md_done;
  logic [XLEN-1:0] md_result;
  three_sipp_esr_muldiv u_md (
    .clk(clk), .rst(rst), .start(lo_start), .op(md_op),
    .a(op_rs1), .b(op_rs2), .busy(md_busy), .done(md_done), .result(md_result)
  );
  // BMAC final value = accumulate base + product (product is MD_MUL result).
  wire [XLEN-1:0] lo_wb_val = lo_is_bmac ? (lo_acc + md_result) : md_result;

  // ==========================================================================
  // DE : compute the in-order (single-cycle) result carried to WB
  // ==========================================================================
  wire [XLEN-1:0] link_val = de_pc + 32'd4;
  logic [XLEN-1:0] de_result;
  always_comb begin
    if (is_load)                 de_result = load_ext;
    else if (is_csr)             de_result = csr_rdata;
    else if (is_jal || is_jalr)  de_result = link_val;
    else if (is_bdot)            de_result = bdot;
    else if (is_bsat)            de_result = bsat;
    else if (is_bred)            de_result = bred;
    else if (is_bsetbnd)         de_result = cap_base;      // old base
    else if (is_bchkb)           de_result = {31'b0, chk_ok};
    else                         de_result = alu_y;         // ALU/LUI/AUIPC
  end

  // ==========================================================================
  // DE : stalls & redirects
  // ==========================================================================
  // Stall the front end when:
  //   * a long op is in DE but cannot launch yet (scoreboard hazard), OR
  //   * a scoreboard hazard blocks ANY op that depends on an in-flight long op.
  // A single-cycle op with no scoreboard hazard proceeds even while a long op
  // is in flight (out-of-order writeback groundwork).
  wire cannot_launch_longop = de_valid && is_longop && (lo_inflight || sb_hazard);
  wire de_stall = sb_hazard || cannot_launch_longop;

  // ---- synchronous exceptions (machine mode) -------------------------------
  wire br_or_jump = (is_branch && branch_taken) || is_jal || is_jalr;
  wire [XLEN-1:0] bj_target =
        is_jalr ? jalr_target :
        is_jal  ? jal_target  : br_target;

  wire exc_illegal  = de_valid && (illegal || csr_illegal);
  wire exc_ebreak   = de_valid && is_ebreak;
  wire exc_ecall    = de_valid && is_ecall;
  wire exc_fetch_ma = de_valid && br_or_jump && (bj_target[1:0] != 2'b00);
  wire exc_load_ma  = de_valid && mem_misaligned && is_load;
  wire exc_store_ma = de_valid && mem_misaligned && is_store;
  wire exc_any = exc_illegal || exc_ebreak || exc_ecall ||
                 exc_fetch_ma || exc_load_ma || exc_store_ma;

  logic [XLEN-1:0] exc_cause, exc_tval;
  always_comb begin
    if      (exc_illegal)  begin exc_cause = 32'd2;  exc_tval = de_instr;  end
    else if (exc_ebreak)   begin exc_cause = 32'd3;  exc_tval = de_pc;     end
    else if (exc_ecall)    begin exc_cause = 32'd11; exc_tval = 32'd0;     end
    else if (exc_fetch_ma) begin exc_cause = 32'd0;  exc_tval = bj_target; end
    else if (exc_load_ma)  begin exc_cause = 32'd4;  exc_tval = mem_eaddr; end
    else                   begin exc_cause = 32'd6;  exc_tval = mem_eaddr; end
  end

  wire trap_taken = de_valid && !de_stall && exc_any;

  // control redirect: taken branch / jump / MRET, OR a capability fault trap,
  // OR a machine-mode trap entry.
  // no redirect if fetch already went to the right place
  wire pred_ok = de_pred && (is_jal || (is_jalr && jalr_target == de_pred_target));
  wire ctrl_redirect = de_valid && !de_stall && !exc_any &&
        ((br_or_jump && !pred_ok) || is_mret);
  wire [XLEN-1:0] ctrl_target = is_mret ? mepc_r : bj_target;

  wire fault_redirect = de_valid && !de_stall && cap_violation;

  wire de_redirect = ctrl_redirect || fault_redirect || trap_taken;
  wire [XLEN-1:0] de_target = trap_taken     ? mtvec_r     :
                              fault_redirect ? TRAP_VECTOR : ctrl_target;

  assign cap_fault_o = fault_redirect;

  // an in-order op commits this cycle (writes WB latch) if DE valid, not stalled,
  // not a long op (those write back out of order), not a suppressed store, and
  // not a fault (a faulting or trapping mem op does not write rd).
  wire de_commits = de_valid && !de_stall && !is_longop &&
                    !exc_any && !cap_violation;

  // ==========================================================================
  // Stage 3 : WB writeback arbitration. The long-op tail has priority; the
  // main pipe writes when the long op is not completing this cycle. Because a
  // single-cycle op that commits alongside an in-flight long op targets a
  // DIFFERENT register (guaranteed by the scoreboard hazard check), the two
  // writeback streams never target the same GPR in the same cycle.
  // ==========================================================================
  wire lo_complete = lo_inflight && md_done;

  // retire trace: prefer the completing long op on its completion cycle, else
  // the in-order WB latch. Both writeback streams commit to shadow_regs in the
  // sequential block; this trace just surfaces one event per cycle for the TB.
  wire wb_writes = wb_valid && wb_rd_we && (wb_rd != 5'd0);
  assign retire_valid  = lo_complete || wb_valid;
  assign retire_pc     = lo_complete ? lo_pc    : wb_pc;
  assign retire_instr  = lo_complete ? lo_instr : wb_instr;
  assign retire_rd_we  = lo_complete ? (lo_rd != 5'd0) : wb_writes;
  assign retire_rd     = lo_complete ? lo_rd : wb_rd;
  assign retire_rd_val = lo_complete ? lo_wb_val : wb_val;

  // ==========================================================================
  // Sequential state
  // ==========================================================================
  always_ff @(posedge clk) begin
    if (rst) begin
      pc          <= RESET_PC;
      de_valid    <= 1'b0;
      de_pc       <= RESET_PC;
      de_instr    <= 32'h0000_0013;   // NOP
      de_pred     <= 1'b0;
      ras_sp      <= 2'd0;
      wb_valid    <= 1'b0;
      wb_rd_we    <= 1'b0;
      lo_inflight <= 1'b0;
      lo_is_bmac  <= 1'b0;
      sb_busy     <= 32'd0;
      // reset capability spans all memory, valid (unbounded until narrowed)
      cap_base    <= 32'd0;
      cap_len     <= 32'hFFFF_FFFF;
      cap_valid   <= 1'b1;
      cap_fault_addr   <= 32'd0;
      cap_fault_sticky <= 1'b0;
      // ---- Zicsr / trap state ----
      mst_mie     <= 1'b0;
      mst_mpie    <= 1'b0;
      mie_r       <= 32'd0;
      mtvec_r     <= 32'd0;
      mscratch_r  <= 32'd0;
      mepc_r      <= 32'd0;
      mcause_r    <= 32'd0;
      mtval_r     <= 32'd0;
      mcycle_r    <= 64'd0;
      minstret_r  <= 64'd0;
    end else begin
      // ---- long-op completion: out-of-order writeback + clear scoreboard ----
      if (lo_complete) begin
        if (lo_rd != 5'd0) shadow_regs[lo_rd] <= lo_wb_val;
        sb_busy[lo_rd] <= 1'b0;
        lo_inflight    <= 1'b0;
      end

      // ---- long-op launch: set scoreboard busy, capture metadata ----
      if (lo_launch) begin
        lo_inflight <= 1'b1;
        lo_rd       <= rd;
        lo_pc       <= de_pc;
        lo_instr    <= de_instr;
        lo_is_bmac  <= is_bmac;
        lo_acc      <= is_bmac ? rd_old : 32'd0;
        if (rd != 5'd0) sb_busy[rd] <= 1'b1;
      end

      // ---- capability install (BSETBND) — single-cycle, in-order ----
      if (de_commits && is_bsetbnd) begin
        cap_base  <= op_rs1;
        cap_len   <= op_rs2;
        cap_valid <= 1'b1;
      end

      // ---- capability fault bookkeeping ----
      if (fault_redirect) begin
        cap_fault_addr   <= mem_eaddr;
        cap_fault_sticky <= 1'b1;
      end

      // ---- Zicsr : counters, CSR writes, trap entry / MRET ----
      // A CSR write to minstret/minstreth suppresses that instruction's own
      // increment, so the value written is the value the next instruction
      // reads (Privileged spec, Zicntr/minstret).
      mcycle_r <= mcycle_r + 64'd1;
      if ((de_commits || lo_complete) && !csr_wr_instret)
        minstret_r <= minstret_r + 64'd1;

      if (de_commits && is_csr && csr_wen) begin
        unique case (csr_addr)
          CSR_MSTATUS  : begin mst_mie <= csr_wdata[3]; mst_mpie <= csr_wdata[7]; end
          CSR_MIE      : mie_r      <= csr_wdata;
          CSR_MTVEC    : mtvec_r    <= {csr_wdata[XLEN-1:2], 2'b00};  // direct mode
          CSR_MSCRATCH : mscratch_r <= csr_wdata;
          CSR_MEPC     : mepc_r     <= {csr_wdata[XLEN-1:2], 2'b00};  // IALIGN=32
          CSR_MCAUSE   : mcause_r   <= csr_wdata;
          CSR_MTVAL    : mtval_r    <= csr_wdata;
          CSR_MCYCLE   : mcycle_r[31:0]     <= csr_wdata;
          CSR_MCYCLEH  : mcycle_r[63:32]    <= csr_wdata;
          CSR_MINSTRET : minstret_r[31:0]   <= csr_wdata;
          CSR_MINSTRETH: minstret_r[63:32]  <= csr_wdata;
          default: ;   // read-only or WARL-ignored (misa, mip, mhartid, ...)
        endcase
      end

      if (trap_taken) begin
        mepc_r   <= de_pc;
        mcause_r <= exc_cause;
        mtval_r  <= exc_tval;
        mst_mpie <= mst_mie;
        mst_mie  <= 1'b0;
      end else if (de_commits && is_mret) begin
        mst_mie  <= mst_mpie;
        mst_mpie <= 1'b1;
      end

      // ---- default: no in-order WB next cycle ----
      wb_valid <= 1'b0;
      wb_rd_we <= 1'b0;

      // ---- in-order WB latch (single-cycle ops) ----
      if (de_commits) begin
        wb_valid <= 1'b1;
        wb_pc    <= de_pc;
        wb_instr <= de_instr;
        wb_rd    <= rd;
        wb_rd_we <= wr_rd;
        wb_val   <= de_result;
        if (wr_rd && (rd != 5'd0)) shadow_regs[rd] <= de_result;
      end

      // ---- fetch advance ----
      if (!de_stall) begin
        if (de_redirect) begin
          pc       <= de_target;
          de_valid <= 1'b0;
          de_pc    <= de_target;
          de_instr <= 32'h0000_0013;
          de_pred  <= 1'b0;
        end else begin
          de_valid <= 1'b1;
          de_pc    <= pc;
          de_instr <= imem_rdata;
          pc       <= f_pred ? f_pred_target : pc + 32'd4;
          de_pred        <= f_pred;
          de_pred_target <= f_pred_target;
          if (f_call)     begin ras[ras_sp] <= pc + 32'd4; ras_sp <= ras_sp + 2'd1; end
          else if (f_ret) ras_sp <= ras_sp - 2'd1;
        end
      end
      // else: de_stall -> hold front end (pc, de_pc, de_instr, de_valid)
    end
  end
endmodule
