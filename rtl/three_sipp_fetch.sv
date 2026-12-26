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
  parameter int unsigned BTB_BITS = 7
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
  output logic              x_ptaken,
  output logic [XLEN-1:0]   x_ptarget,
  // predictor training (instruction in execute, committing)
  input  logic              upd_en,     // it is a branch or a jump
  input  logic              upd_cond,   // conditional branch
  input  logic              upd_taken,
  input  logic              upd_call,
  input  logic              upd_ret,
  input  logic [XLEN-1:0]   upd_target,
  input  logic [XLEN-1:0]   upd_seq     // address after it (return address of a call)
);
  localparam logic [1:0] BT_BRANCH = 2'd0, BT_JUMP = 2'd1, BT_RET = 2'd2;
  localparam int unsigned TAGW = XLEN - BTB_BITS - 1;

  logic [XLEN-1:0] pc;          // instruction whose first word is on imem_rdata
  logic [XLEN-1:2] faddr;       // word address that produced imem_rdata
  logic            straddle;    // low half of a 32-bit instruction is in strad_lo
  logic [15:0]     strad_lo;
  assign f_pc = pc;

  // ---- prediction, from registers only ---------------------------------------
  (* ram_style = "distributed" *) logic [1:0]      bht     [0:(1<<BHT_BITS)-1];
  (* ram_style = "distributed" *) logic [TAGW-1:0] btb_tag [0:(1<<BTB_BITS)-1];
  (* ram_style = "distributed" *) logic [XLEN-1:1] btb_tgt [0:(1<<BTB_BITS)-1];
  (* ram_style = "distributed" *) logic [1:0]      btb_typ [0:(1<<BTB_BITS)-1];
  logic [(1<<BTB_BITS)-1:0] btb_valid;
  logic [BHT_BITS-1:0]      ghist, x_ghist;
  logic [1:0]               x_ctr;
  logic [XLEN-1:1]          ras [0:7];
  logic [XLEN-1:1]          ras_top;
  logic [2:0]               ras_ptr;
  logic [3:0]               ras_cnt;
  wire                      ras_ok = (ras_cnt != 4'd0);

  // Indexed by the word address, with the halfword bit folded into the top index bit, so
  // that code made of 4-byte instructions uses every entry; the tag keeps that bit.
  function automatic logic [BTB_BITS-1:0] btb_ix(input logic [XLEN-1:0] a);
    btb_ix = a[BTB_BITS+1:2] ^ {a[1], {(BTB_BITS-1){1'b0}}};
  endfunction
  function automatic logic [BHT_BITS-1:0] bht_ix(input logic [XLEN-1:0] a);
    bht_ix = a[BHT_BITS+1:2] ^ {a[1], {(BHT_BITS-1){1'b0}}};
  endfunction
  function automatic logic [TAGW-1:0] tag_of(input logic [XLEN-1:0] a);
    tag_of = {a[XLEN-1:BTB_BITS+2], a[1]};
  endfunction

  wire [1:0]      ctr_rd = bht[bht_ix(pc) ^ ghist];
  wire [1:0]      typ_rd = btb_typ[btb_ix(pc)];
  wire            hit    = BPRED && btb_valid[btb_ix(pc)] && (btb_tag[btb_ix(pc)] == tag_of(pc));
  wire            ptaken = hit && ((typ_rd == BT_JUMP) || (typ_rd == BT_RET && ras_ok) ||
                                   (typ_rd == BT_BRANCH && ctr_rd[1]));
  wire [XLEN-1:0] ptgt   = {(typ_rd == BT_RET) ? ras_top : btb_tgt[btb_ix(pc)], 1'b0};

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
      x_valid <= 1'b0; x_pc <= RESET_PC; x_instr <= 32'h0000_0013; x_comp <= 1'b0;
      x_ptaken <= 1'b0; x_ptarget <= '0; x_ghist <= '0; x_ctr <= 2'b01;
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
        x_ptaken  <= ptaken;
        x_ptarget <= ptgt;
        x_ghist   <= ghist;
        x_ctr     <= ctr_rd;
        straddle  <= seq_strad && !ptaken;
        strad_lo  <= imem_rdata[31:16];
        pc        <= ptaken ? ptgt : pc_seq;
      end
    end
  end

  // ---- training ----------------------------------------------------------------
  wire [1:0] ctr_n = upd_taken ? ((x_ctr == 2'b11) ? 2'b11 : x_ctr + 2'b01)
                               : ((x_ctr == 2'b00) ? 2'b00 : x_ctr - 2'b01);
  wire       btb_we = BPRED && upd_en && upd_taken;
  integer bi;
  initial for (bi = 0; bi < (1<<BHT_BITS); bi = bi + 1) bht[bi] = 2'b01;
  wire [2:0] ras_below = ras_ptr - 3'd2;
  always_ff @(posedge clk) begin
    if (upd_en && upd_cond) bht[bht_ix(x_pc) ^ x_ghist] <= ctr_n;
    if (btb_we) begin
      btb_tag[btb_ix(x_pc)] <= tag_of(x_pc);
      btb_tgt[btb_ix(x_pc)] <= upd_target[XLEN-1:1];
      btb_typ[btb_ix(x_pc)] <= upd_ret ? BT_RET : upd_cond ? BT_BRANCH : BT_JUMP;
    end
    if (upd_en && upd_call) ras[ras_ptr] <= upd_seq[XLEN-1:1];
    if (rst) begin
      btb_valid <= '0; ghist <= '0; ras_ptr <= '0; ras_cnt <= '0; ras_top <= '0;
    end else begin
      if (btb_we) btb_valid[btb_ix(x_pc)] <= 1'b1;
      if (upd_en && upd_cond) ghist <= {ghist[BHT_BITS-2:0], upd_taken};
      if (upd_en && upd_call) begin
        ras_top <= upd_seq[XLEN-1:1]; ras_ptr <= ras_ptr + 3'd1;
        if (ras_cnt != 4'd8) ras_cnt <= ras_cnt + 4'd1;
      end else if (upd_en && upd_ret && ras_ok) begin
        ras_top <= ras[ras_below]; ras_ptr <= ras_ptr - 3'd1; ras_cnt <= ras_cnt - 4'd1;
      end
    end
  end
endmodule
