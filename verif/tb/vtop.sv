// Verification top: 3-SIPP-ES with its memory ports, interrupts and RVFI trace exposed.
// The memory and devices are modelled in vtop.cpp.
module vtop #(
  parameter logic [31:0] RESET_PC = 32'h8000_0000
)(
  input  wire        clk, rst,
  output wire [31:0] imem_addr, output wire imem_en, input wire [31:0] imem_rdata,
  output wire [31:0] dmem_addr, output wire dmem_re, dmem_we, output wire [3:0] dmem_be,
  output wire [31:0] dmem_wdata, input wire [31:0] dmem_rdata,
  input  wire        irq_timer, irq_soft, irq_ext,
  output wire        rvfi_valid, rvfi_trap, rvfi_intr,
  output wire [31:0] rvfi_insn, rvfi_pc_rdata, rvfi_pc_wdata, rvfi_rd_wdata,
  output wire [4:0]  rvfi_rd_addr, output wire [1:0] rvfi_mode,
  output wire [31:0] rvfi_mem_addr, rvfi_mem_wdata, rvfi_mem_rdata,
  output wire [3:0]  rvfi_mem_rmask, rvfi_mem_wmask
);
  // The fetch unit has no enable output: while it waits it presents the same address again.
  assign imem_en = 1'b1;
  // This core has no interrupt inputs.
  wire unused_irq = irq_timer | irq_soft | irq_ext;
  wire rd_we; wire [4:0] rd;
  // A capability violation would jump to TRAP_VECTOR, where nothing is mapped here. After
  // reset the capability covers all memory these tests use.
  three_sipp_es_core #(.RESET_PC(RESET_PC)) u_core (
    .clk, .rst, .imem_addr, .imem_rdata, .dmem_addr, .dmem_re, .dmem_we, .dmem_be, .dmem_wdata, .dmem_rdata,
    .retire_valid(rvfi_valid), .retire_pc(rvfi_pc_rdata), .retire_instr(rvfi_insn), .retire_rd_we(rd_we),
    .retire_rd(rd), .retire_rd_val(rvfi_rd_wdata), .cap_fault_o(), .cap_fault_addr_o());
  // The core has no RVFI port: only its retirement trace is shown. Next PC, traps and
  // memory accesses are not reported.
  assign rvfi_rd_addr = rd_we ? rd : 5'd0;
  assign rvfi_trap = 1'b0, rvfi_intr = 1'b0, rvfi_mode = 2'b11, rvfi_pc_wdata = 32'd0;
  assign rvfi_mem_addr = 32'd0, rvfi_mem_wdata = 32'd0, rvfi_mem_rdata = 32'd0, rvfi_mem_rmask = 4'd0, rvfi_mem_wmask = 4'd0;
endmodule
