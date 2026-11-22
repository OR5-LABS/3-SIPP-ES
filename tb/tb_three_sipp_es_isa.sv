// tb_three_sipp_es_isa.sv — testbench for the official riscv-tests suites on the
// 3-SIPP-ES SoC (see run_isa.sh).
//   vvp sim/tb_three_sipp_es_isa +IMEM=<image.hex> [+TIMEOUT=<cycles>]
//
// The riscv-tests "p" environment (third_party/compliance/env) links the whole
// image contiguously at 0x8000_0000, the SoC's DRAM base, so the tests can
// store to their own .data. The same image is loaded into IMEM and DRAM:
// three_sipp_es_soc indexes IMEM with the low address bits only, so a fetch of
// 0x8000_0000 + k returns image word k, while data accesses to 0x8000_0000 + k
// land in the writable DRAM at the same word. The core resets to PC 0, which
// fetches image word 0 (_start) through the same IMEM aliasing.
//
// tohost == 1 -> PASS; anything else is a FAIL and carries the riscv-tests
// verdict word ((TESTNUM << 1) | 1, or TESTNUM | 1337 for an unexpected trap).
`timescale 1ns/1ps
module tb_three_sipp_es_isa;
  logic clk = 1'b0; always #5 clk = ~clk;
  logic rst;
  logic [31:0] tohost; logic tohost_we;
  logic rv; logic [31:0] rpc, rins, rval; logic rwe; logic [4:0] rrd;

  // RESET_PC = the image's link address, so PC-relative addressing (auipc/la)
  // in the test bodies yields the same 0x8000_0000-based data addresses the
  // linker assigned.
  three_sipp_es_soc #(.RESET_PC(32'h8000_0000)) dut(
    .clk(clk), .rst(rst), .tohost(tohost), .tohost_we(tohost_we),
    .retire_valid(rv), .retire_pc(rpc), .retire_instr(rins),
    .retire_rd_we(rwe), .retire_rd(rrd), .retire_rd_val(rval)
  );

  string  imem_file;
  integer i, timeout;
  initial begin
    if (!$value$plusargs("IMEM=%s", imem_file)) begin
      $display("[TB] FATAL: no +IMEM"); $finish;
    end
    if (!$value$plusargs("TIMEOUT=%d", timeout)) timeout = 200000;
    for (i = 0; i < 8192; i = i + 1) begin dut.imem[i] = 32'h0000_0013; dut.dram[i] = 32'h0; end
    $display("[TB] Loading image into IMEM and DRAM from: %s", imem_file);
    $readmemh(imem_file, dut.imem);
    $readmemh(imem_file, dut.dram);
    rst = 1'b1; repeat (4) @(posedge clk); rst = 1'b0;
    $display("[TB] Reset released");
  end

  integer cycle = 0;
  always @(posedge clk) begin
    if (!rst) cycle <= cycle + 1;
    if (tohost_we) begin
      $display("[TB] tohost = 0x%08x at cycle %0d", tohost, cycle);
      if (tohost == 32'd1) $display("[TB] PASS");
      else                 $display("[TB] FAIL (verdict 0x%08x, test %0d)", tohost, tohost >> 1);
      $finish;
    end
    if (cycle > timeout) begin $display("[TB] TIMEOUT after %0d cycles", cycle); $finish; end
  end
endmodule
