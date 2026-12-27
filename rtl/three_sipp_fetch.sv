// ============================================================================
// three_sipp_fetch.sv — fetch stage with branch prediction, synchronous memory.
//
// imem_addr is the address of the NEXT word; imem_rdata returns it one clock later
// (block RAM, SRAM macro). The next address depends only on registers (pc, BTB,
// BHT, return stack) and, with RVC, on the two length bits of the fetched halves,
// so decode, execute and trap logic never feed the memory address in the same cycle.
//
//   BTB hit  : jump / return / branch with its counter "taken" steers the fetch
//   otherwise: sequential
// The execute stage checks every prediction and reports corrections through
// rdr/rdr_tgt, which must come from registers. A correction costs two bubbles.
// Predictor state only affects speed; a wrong or stale entry is always corrected.
// ============================================================================
`include "three_sipp_esr_pkg.sv"

module three_sipp_fetch
  import three_sipp_esr_pkg::*;
#(
  parameter logic [XLEN-1:0] RESET_PC = 32'h0000_0000,
  parameter bit          RVC      = 1'b1,   // 16-bit instructions
  parameter bit          BPRED    = 1'b1,
  parameter int unsigned BHT_BITS = 8,      // 2-bit gshare counters
  parameter int unsigned BTB_BITS = 7,
  // Area options; the defaults are the full-size predictor. None of them can make the core
  // execute anything wrong: a false hit, on any instruction, is a misprediction.
  parameter int unsigned BTB_TAG  = 0,      // tag bits kept, 0 = the whole address
  parameter int unsigned BTB_TGT  = 0,      // target bits kept, 0 = all; the rest come from the pc
  parameter bit          BTB_VRAM = 1'b0    // valid and replacement bits in RAM: not cleared by
                                            // reset, empty after configuration
)(
  input  logic              clk,
  input  logic              rst,
  output logic [XLEN-1:0]   imem_addr,
  input  logic [XLEN-1:0]   imem_rdata,
  // control from the execute stage
  input  logic              hold,       // execute keeps its instruction this cycle
  input  logic              freeze,     // stop issuing new instructions (debug halt)
  input  logic              rdr,        // registered redirect
  input  logic [XLEN-1:0]   rdr_tgt,
  output logic [XLEN-1:0]   f_pc,       // next instruction not yet issued
  // instruction handed to execute
  output logic              x_valid,
  output logic [XLEN-1:0]   x_pc,
  output logic [XLEN-1:0]   x_instr,    // expanded to 32 bits; illegal 16-bit code -> 0
  output logic              x_comp,
  output logic              x_csr_ok,   // bits [31:20] name a CSR this core has
  output logic              x_ptaken,
  output logic [XLEN-1:0]   x_ptarget,
  // predictor training (instruction in execute, committing)
  input  logic              ras_go,     // a jump leaves execute (return stack, at once)
  input  logic              upd_en,     // it is a branch or a jump
  input  logic              upd_cond,   // conditional branch
  input  logic              upd_taken,
  input  logic              upd_call,
  input  logic              upd_ret,
  input  logic [XLEN-1:0]   upd_target,
  input  logic [XLEN-1:0]   upd_seq     // address after it (return address of a call)
);
  localparam logic [1:0] BT_BRANCH = 2'd0, BT_JUMP = 2'd1, BT_RET = 2'd2, BT_NONE = 2'd3;
  localparam int unsigned SETB = BTB_BITS - 1;            // two ways of 2^SETB entries
  localparam int unsigned TAGW = (BTB_TAG == 0) ? XLEN - SETB - 1 : BTB_TAG;
  localparam int unsigned TGTW = (BTB_TGT == 0) ? XLEN - 1 : BTB_TGT;
  localparam logic [XLEN-1:1] TGTM = {(XLEN-1){1'b1}} >> (XLEN - 1 - TGTW);

  logic [XLEN-1:0] pc;          // instruction whose first word is on imem_rdata
  logic [XLEN-1:2] faddr;       // word address that produced imem_rdata
  logic            straddle;    // low half of a 32-bit instruction is in strad_lo
  logic [15:0]     strad_lo;
  assign f_pc = pc;

  // ---- prediction, from registers only ---------------------------------------
  (* ram_style = "distributed" *) logic [1:0]      bht     [0:(1<<BHT_BITS)-1];
  // entry: {tag, target, type}
  localparam int unsigned ENTW = TAGW + TGTW + 2;
  (* ram_style = "distributed" *) logic [ENTW-1:0] btb0 [0:(1<<SETB)-1];
  (* ram_style = "distributed" *) logic [ENTW-1:0] btb1 [0:(1<<SETB)-1];
  logic [(1<<SETB)-1:0]     valid0, valid1;
  logic [(1<<SETB)-1:0]     victim;          // way to replace next (not the last one used)
  (* ram_style = "distributed" *) logic victim_m [0:(1<<SETB)-1];   // the same with BTB_VRAM
  logic                     x_hit, x_way;
  logic [BHT_BITS-1:0]      ghist, x_ghist;
  logic [1:0]               x_ctr;
  logic [XLEN-1:1]          ras [0:7];
  logic [XLEN-1:1]          ras_top;
  logic [2:0]               ras_ptr;
  logic [3:0]               ras_cnt;
  wire                      ras_ok = (ras_cnt != 4'd0);

  // Indexed by the word address, so that code made of 4-byte instructions uses every
  // entry, with the halfword bit folded into the top index bit; the tag keeps that bit.
  // Two ways, so that two routines a multiple of the table size apart do not keep
  // evicting each other.
  function automatic logic [SETB-1:0] btb_ix(input logic [XLEN-1:0] a);
    btb_ix = a[SETB+1:2] ^ {a[1], {(SETB-1){1'b0}}};
  endfunction
  function automatic logic [BHT_BITS-1:0] bht_ix(input logic [XLEN-1:0] a);
    bht_ix = a[BHT_BITS+1:2] ^ {a[1], {(BHT_BITS-1){1'b0}}};
  endfunction
  function automatic logic [TAGW-1:0] tag_of(input logic [XLEN-1:0] a);
    tag_of = {a[SETB+2 +: TAGW-1], a[1]};
  endfunction

  wire [1:0]      ctr_rd = bht[bht_ix(pc) ^ ghist];
  wire [ENTW-1:0] e0     = btb0[btb_ix(pc)];
  wire [ENTW-1:0] e1     = btb1[btb_ix(pc)];
  wire            hit0   = (BTB_VRAM ? e0[1:0] != BT_NONE : valid0[btb_ix(pc)]) && (e0[ENTW-1 -: TAGW] == tag_of(pc));
  wire            hit1   = (BTB_VRAM ? e1[1:0] != BT_NONE : valid1[btb_ix(pc)]) && (e1[ENTW-1 -: TAGW] == tag_of(pc));
  wire            hit    = BPRED && (hit0 || hit1);
  function automatic logic taken(input logic [1:0] typ, input logic ras_avail, input logic dir);
    taken = (typ == BT_JUMP) || (typ == BT_RET && ras_avail) || (typ == BT_BRANCH && dir);
  endfunction
  // both ways are evaluated side by side and selected last
  wire            ptaken = BPRED && ((hit0 && taken(e0[1:0], ras_ok, ctr_rd[1])) ||
                                     (hit1 && !hit0 && taken(e1[1:0], ras_ok, ctr_rd[1])));
  wire [XLEN-1:1] tgt0   = (e0[1:0] == BT_RET) ? ras_top : (31'(e0[TGTW+1:2]) | (pc[XLEN-1:1] & ~TGTM));
  wire [XLEN-1:1] tgt1   = (e1[1:0] == BT_RET) ? ras_top : (31'(e1[TGTW+1:2]) | (pc[XLEN-1:1] & ~TGTM));
  wire [XLEN-1:0] ptgt   = {hit0 ? tgt0 : tgt1, 1'b0};

  // ---- fetched word -> instruction ---------------------------------------------
  logic [31:0] c_instr32;
  logic        c_comp, c_illegal;
  generate if (RVC) begin : g_rvc
    three_sipp_esr_rvc u_rvc (.instr16(pc[1] ? imem_rdata[31:16] : imem_rdata[15:0]),
      .instr32(c_instr32), .is_compressed(c_comp), .decomp_illegal(c_illegal));
  end else begin : g_norvc
    assign c_instr32 = 32'd0; assign c_comp = 1'b0; assign c_illegal = 1'b0;
  end endgenerate
  wire lo_comp = RVC && (imem_rdata[1:0]   != 2'b11);
  wire hi_comp = RVC && (imem_rdata[17:16] != 2'b11);
  wire is_comp       = !straddle && (pc[1] ? hi_comp : lo_comp);
  wire need_straddle = RVC && pc[1] && !straddle && !hi_comp;   // only after a jump
  wire [31:0] instr  = straddle ? {imem_rdata[15:0], strad_lo}
                     : is_comp  ? (c_illegal ? 32'd0 : c_instr32) : imem_rdata;

  // CSR address check, decided while the instruction is fetched: execute only sees a
  // register. Unused counters (mhpmcounter7..31 and their selectors) and mimpid,
  // mconfigptr, mstatush, mcountinhibit exist and read as zero.
  function automatic logic csr_exists(input logic [11:0] a);
    casez (a)      // first match wins (the ranges below include some of these)
      12'h300, 12'h301, 12'h304, 12'h305, 12'h310, 12'h320,        // mstatus misa mie mtvec mstatush mcountinhibit
      12'h340, 12'h341, 12'h342, 12'h343, 12'h344,                 // mscratch mepc mcause mtval mip
      12'hB00, 12'hB02, 12'hB80, 12'hB82,                          // mcycle(h) minstret(h)
      12'hC00, 12'hC02, 12'hC80, 12'hC82,                          // Zicntr views
      12'hF11, 12'hF12, 12'hF13, 12'hF14, 12'hF15: csr_exists = 1'b1;   // identification
      12'b1011_?00?_????, 12'b0011_001?_????: csr_exists = (a[4:0] >= 5'd3);   // mhpmcounter(h), mhpmevent 3..31
      default: csr_exists = 1'b0;
    endcase
  endfunction

  // Sequential flow: does the next instruction start in the upper half of this word?
  // A compressed one needs the same word again; the low half of a 32-bit one is saved
  // so that straight-line code never loses a cycle.
  wire next_hi   = RVC && (straddle || (!pc[1] && lo_comp));
  wire seq_strad = next_hi && !hi_comp;
  wire seq_same  = next_hi &&  hi_comp;

  logic [XLEN-1:2] faddr_n;
  always_comb begin
    if      (rdr)                       faddr_n = rdr_tgt[XLEN-1:2];
    else if (hold || freeze)            faddr_n = faddr;
    else if (ptaken && !need_straddle)  faddr_n = ptgt[XLEN-1:2];
    else if (seq_same)                  faddr_n = faddr;
    else                                faddr_n = faddr + 30'd1;
  end
  assign imem_addr = rst ? RESET_PC : {faddr_n, 2'b00};

  wire [XLEN-1:0] pc_seq = is_comp ? pc + 32'd2 : pc + 32'd4;

  always_ff @(posedge clk) begin
    if (rst) begin
      pc <= RESET_PC; faddr <= RESET_PC[XLEN-1:2]; straddle <= 1'b0; strad_lo <= 16'd0;
      x_valid <= 1'b0; x_pc <= RESET_PC; x_instr <= 32'h0000_0013; x_comp <= 1'b0; x_csr_ok <= 1'b0;
      x_ptaken <= 1'b0; x_ptarget <= '0; x_ghist <= '0; x_ctr <= 2'b01; x_hit <= 1'b0; x_way <= 1'b0;
    end else begin
      faddr <= faddr_n;
      if (rdr) begin
        pc <= rdr_tgt; straddle <= 1'b0; x_valid <= 1'b0;
      end else if (hold) begin
        // execute is stalled: everything stays
      end else if (freeze) begin
        x_valid <= 1'b0;
      end else if (need_straddle) begin
        strad_lo <= imem_rdata[31:16]; straddle <= 1'b1; x_valid <= 1'b0;
      end else begin
        x_valid   <= 1'b1;
        x_pc      <= pc;
        x_instr   <= instr;
        x_comp    <= is_comp;
        x_csr_ok  <= csr_exists(straddle ? imem_rdata[15:4] : imem_rdata[31:20]);
        x_ptaken  <= ptaken;
        x_ptarget <= ptgt;
        x_ghist   <= ghist;
        x_ctr     <= ctr_rd;
        x_hit     <= hit;
        x_way     <= !hit0;
        straddle  <= seq_strad && !ptaken;
        strad_lo  <= imem_rdata[31:16];
        pc        <= ptaken ? ptgt : pc_seq;
      end
    end
  end

  // ---- training, one cycle after the instruction left execute --------------------
  logic              t_en, t_cond, t_taken, t_ret, t_hit, t_way;
  logic [XLEN-1:0]   t_pc, t_target;
  logic [1:0]        t_ctr;
  logic [BHT_BITS-1:0] t_gh;
  always_ff @(posedge clk) begin
    t_en <= upd_en && !rst;
    t_cond <= upd_cond; t_taken <= upd_taken; t_ret <= upd_ret; t_target <= upd_target;
    t_pc <= x_pc; t_ctr <= x_ctr; t_gh <= x_ghist; t_hit <= x_hit; t_way <= x_way;
  end
  wire [1:0] ctr_n = t_taken ? ((t_ctr == 2'b11) ? 2'b11 : t_ctr + 2'b01)
                             : ((t_ctr == 2'b00) ? 2'b00 : t_ctr - 2'b01);
  wire              btb_we = BPRED && t_en && t_taken;
  wire [SETB-1:0]   wr_ix  = btb_ix(t_pc);
  wire              wr_way = t_hit ? t_way : BTB_VRAM ? victim_m[wr_ix] : victim[wr_ix];
  wire [ENTW-1:0]   wr_ent = {tag_of(t_pc), t_target[1 +: TGTW], t_ret ? BT_RET : t_cond ? BT_BRANCH : BT_JUMP};
  integer bi;
  initial for (bi = 0; bi < (1<<BHT_BITS); bi = bi + 1) bht[bi] = 2'b01;
  generate if (BTB_VRAM) begin : g_init
    integer vi;
    initial for (vi = 0; vi < (1<<SETB); vi = vi + 1) begin
      btb0[vi] = {{(ENTW-2){1'b0}}, BT_NONE}; btb1[vi] = {{(ENTW-2){1'b0}}, BT_NONE}; victim_m[vi] = 1'b0;
    end
    always_ff @(posedge clk) if (btb_we) victim_m[wr_ix] <= !wr_way;
  end endgenerate
  wire [2:0] ras_below = ras_ptr - 3'd2;
  always_ff @(posedge clk) begin
    if (t_en && t_cond) bht[bht_ix(t_pc) ^ t_gh] <= ctr_n;
    if (btb_we && !wr_way) btb0[wr_ix] <= wr_ent;
    if (btb_we &&  wr_way) btb1[wr_ix] <= wr_ent;
    if (ras_go && upd_call) ras[ras_ptr] <= upd_seq[XLEN-1:1];
    if (rst) begin
      valid0 <= '0; valid1 <= '0; victim <= '0; ghist <= '0; ras_ptr <= '0; ras_cnt <= '0; ras_top <= '0;
    end else begin
      if (btb_we) begin
        if (wr_way) valid1[wr_ix] <= 1'b1; else valid0[wr_ix] <= 1'b1;
        victim[wr_ix] <= !wr_way;
      end
      if (t_en && t_cond) ghist <= {ghist[BHT_BITS-2:0], t_taken};
      if (ras_go && upd_call) begin
        ras_top <= upd_seq[XLEN-1:1]; ras_ptr <= ras_ptr + 3'd1;
        if (ras_cnt != 4'd8) ras_cnt <= ras_cnt + 4'd1;
      end else if (ras_go && upd_ret && ras_ok) begin
        ras_top <= ras[ras_below]; ras_ptr <= ras_ptr - 3'd1; ras_cnt <= ras_cnt - 4'd1;
      end
    end
  end
endmodule
