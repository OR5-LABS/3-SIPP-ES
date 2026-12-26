// ============================================================================
// three_sipp_es_soc.sv — SoC top for the OR5 FLAGSHIP core.
//
// Wraps three_sipp_es_core with IMEM, DRAM, a tohost sink, and a PQC/entropy MMIO
// block: a pseudo-random LFSR with a fixed seed (NOT an entropy source: its sequence is
// the same after every reset, never derive keys from it), an ID register and a 32-bit
// mixing register (a demonstration, not SHA-3 and not cryptographic).
//
// Address map (family-consistent):
//   IMEM   @ 0x0000_0000   (also holds the cap-fault trap vector @ 0x04)
//   PQC    @ 0x1000_0000   LFSR / ID / mixing register
//   tohost @ 0x2000_0000   (store 1 = PASS)
//   DRAM   @ 0x8000_0000
// ============================================================================
`include "three_sipp_esr_pkg.sv"

module three_sipp_es_soc
  import three_sipp_esr_pkg::*;
#(
  parameter int unsigned IMEM_WORDS = 8192,
  parameter int unsigned DRAM_WORDS = 8192,
  parameter logic [XLEN-1:0] PQC_BASE    = 32'h1000_0000,
  parameter logic [XLEN-1:0] TOHOST_ADDR = 32'h2000_0000,
  parameter logic [XLEN-1:0] DRAM_BASE   = 32'h8000_0000,
  parameter logic [XLEN-1:0] RESET_PC    = 32'h0000_0000
)(
  input  logic              clk,
  input  logic              rst,
  output logic [XLEN-1:0]   tohost,
  output logic              tohost_we,
  output logic              retire_valid,
  output logic [XLEN-1:0]   retire_pc,
  output logic [XLEN-1:0]   retire_instr,
  output logic              retire_rd_we,
  output logic [4:0]        retire_rd,
  output logic [XLEN-1:0]   retire_rd_val
);
  logic [XLEN-1:0] imem [0:IMEM_WORDS-1];
  logic [XLEN-1:0] dram [0:DRAM_WORDS-1];

  logic [XLEN-1:0] imem_addr, imem_rdata;
  logic [XLEN-1:0] dmem_addr, dmem_wdata, dmem_rdata;
  logic            dmem_re, dmem_we;
  logic [3:0]      dmem_be;
  // The core drives the address phase of a synchronous memory (core_*). This model
  // registers it and then reads its arrays combinationally, which is what a block RAM
  // does internally: address in one cycle, data in the next.
  logic [31:0] core_iaddr, core_daddr, core_dwdata;
  logic        core_dre, core_dwe;
  logic [3:0]  core_dbe;
  always_ff @(posedge clk) begin
    imem_addr <= core_iaddr; dmem_addr <= core_daddr; dmem_wdata <= core_dwdata;
    dmem_be   <= core_dbe;   dmem_re   <= core_dre && !rst; dmem_we <= core_dwe && !rst;
  end
  logic            cap_fault;
  logic [XLEN-1:0] cap_fault_addr;

  three_sipp_es_core #(.RESET_PC(RESET_PC)) u_core (
    .clk(clk), .rst(rst),
    .imem_addr(core_iaddr), .imem_rdata(imem_rdata),
    .dmem_addr(core_daddr), .dmem_re(core_dre), .dmem_we(core_dwe),
    .dmem_be(core_dbe), .dmem_wdata(core_dwdata), .dmem_rdata(dmem_rdata),
    .retire_valid(retire_valid), .retire_pc(retire_pc),
    .retire_instr(retire_instr), .retire_rd_we(retire_rd_we),
    .retire_rd(retire_rd), .retire_rd_val(retire_rd_val),
    .cap_fault_o(cap_fault), .cap_fault_addr_o(cap_fault_addr)
  );

  wire [$clog2(IMEM_WORDS)-1:0] imem_idx = imem_addr[$clog2(IMEM_WORDS)+1:2];
  assign imem_rdata = imem[imem_idx];

  // ==========================================================================
  // demonstration MMIO block  (base 0x1000_0000)
  //   +0x00 R  lfsr     — next pseudo-random word (fixed seed after reset)
  //   +0x04 R  capid    — 0x42520001 ("BR" v1): advertises the flagship RoT
  //   +0x08 W  hashin   — absorb a word into the sponge mix
  //   +0x08 R  hashout  — squeeze the current digest word
  //   +0x0C W  hashrst  — write to reset the sponge to the IV
  // ==========================================================================
  localparam logic [31:0] CAP_ID    = 32'h4252_0001;   // "BR" + version 1
  localparam logic [31:0] SPONGE_IV = 32'h6A09_E667;
  logic [31:0] trng_state;
  logic [31:0] sponge;

  wire [3:0] pqc_off = dmem_addr[3:0];
  wire       in_pqc  = (dmem_addr[31:16] == PQC_BASE[31:16]);

  wire [31:0] pqc_rdata =
        (pqc_off == 4'h0) ? trng_state :
        (pqc_off == 4'h4) ? CAP_ID     :
        (pqc_off == 4'h8) ? sponge     : 32'h0;

  // ---- memory decode -------------------------------------------------------
  wire in_dram = (dmem_addr >= DRAM_BASE) && (dmem_addr < DRAM_BASE + DRAM_WORDS*4);
  wire [$clog2(DRAM_WORDS)-1:0] dram_idx =
        dmem_addr[$clog2(DRAM_WORDS)+1:2] - DRAM_BASE[$clog2(DRAM_WORDS)+1:2];
  wire in_imem = (dmem_addr < IMEM_WORDS*4);
  wire [$clog2(IMEM_WORDS)-1:0] imem_didx = dmem_addr[$clog2(IMEM_WORDS)+1:2];

  assign dmem_rdata = in_dram ? dram[dram_idx]
                    : in_pqc  ? pqc_rdata
                    : in_imem ? imem[imem_didx] : 32'h0;

  logic            tohost_we_r;
  logic [XLEN-1:0] tohost_r;
  assign tohost    = tohost_r;
  assign tohost_we = tohost_we_r;

  wire [XLEN-1:0] cur_word = dram[dram_idx];
  wire [XLEN-1:0] merged_word = {
    dmem_be[3] ? dmem_wdata[31:24] : cur_word[31:24],
    dmem_be[2] ? dmem_wdata[23:16] : cur_word[23:16],
    dmem_be[1] ? dmem_wdata[15:8]  : cur_word[15:8],
    dmem_be[0] ? dmem_wdata[7:0]   : cur_word[7:0]
  };

  // a read of the LFSR register advances it (Galois LFSR)
  wire trng_read = dmem_re && in_pqc && (pqc_off == 4'h0);
  wire [31:0] lfsr_next = trng_state[0] ? ((trng_state >> 1) ^ 32'h8000_0057)
                                        : (trng_state >> 1);

  always_ff @(posedge clk) begin
    tohost_we_r <= 1'b0;
    if (rst) begin
      trng_state <= 32'hACE1_2345;
      sponge     <= SPONGE_IV;
    end else begin
      if (trng_read) trng_state <= lfsr_next;
      if (dmem_we) begin
        if (in_dram) dram[dram_idx] <= merged_word;
        else if (in_pqc && pqc_off == 4'h8)
          sponge <= (((sponge ^ dmem_wdata) << 7) | ((sponge ^ dmem_wdata) >> 25))
                    + 32'h9E37_79B9;
        else if (in_pqc && pqc_off == 4'hC)
          sponge <= SPONGE_IV;
        else if (dmem_addr == TOHOST_ADDR) begin
          tohost_r <= dmem_wdata; tohost_we_r <= 1'b1;
        end
      end
    end
  end
endmodule
