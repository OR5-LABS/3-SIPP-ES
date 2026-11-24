// tb_three_sipp_es.sv — flagship SoC testbench for 3-SIPP-ES (Verilator / Icarus)
`timescale 1ns/1ps
module tb_three_sipp_es;
  logic clk = 1'b0; always #5 clk = ~clk;
  logic rst;
  logic [31:0] tohost; logic tohost_we;
  logic rv; logic [31:0] rpc, rins, rval; logic rwe; logic [4:0] rrd;

  three_sipp_es_soc #(
    .IMEM_WORDS(16384),
    .DRAM_WORDS(16384)
  ) dut (
    .clk(clk), .rst(rst), .tohost(tohost), .tohost_we(tohost_we),
    .retire_valid(rv), .retire_pc(rpc), .retire_instr(rins),
    .retire_rd_we(rwe), .retire_rd(rrd), .retire_rd_val(rval)
  );

  string imem_file, dmem_file;
  longint maxcyc = 64'd1000000000;
  integer i;

  initial begin
    if (!$value$plusargs("IMEM=%s", imem_file)) begin
      $display("FATAL: no +IMEM=<file> given");
      $finish;
    end
    for (i = 0; i < 16384; i = i + 1) begin
      dut.imem[i] = 32'h0000_0013;
      dut.dram[i] = 32'h0;
    end
    $display("[TB] Loading IMEM from: %s", imem_file);
    $readmemh(imem_file, dut.imem);
    if ($value$plusargs("DMEM=%s", dmem_file)) begin
      $display("[TB] Loading DRAM from: %s", dmem_file);
      $readmemh(dmem_file, dut.dram);
    end
    if ($value$plusargs("MAXCYC=%d", maxcyc)) ;
    if ($value$plusargs("TIMEOUT=%d", maxcyc)) ;

    rst = 1'b1; repeat (4) @(posedge clk); rst = 1'b0;
    $display("[TB] Reset released");
  end

  // Simulated console / UART output on writes to 0x1000_0000 or 0x3000_0000
  always @(posedge clk) begin
    if (!rst && dut.dmem_we && (dut.dmem_addr == 32'h1000_0000 || dut.dmem_addr == 32'h3000_0000)) begin
      $write("%c", dut.dmem_wdata[7:0]);
      $fflush();
    end
  end

  longint cycle = 0;
  longint n_ret = 0;
  always @(posedge clk) begin
    if (!rst && rv) n_ret <= n_ret + 1;
  end

  always @(posedge clk) begin
    if (!rst) cycle <= cycle + 1;
    if (tohost_we) begin
      $display("[TB] tohost = 0x%08x at cycle %0d", tohost, cycle);
      $display("[TB] retired instructions: %0d", n_ret);
      if (n_ret > 0) $display("[TB] CPI: %0.5f", real'(cycle) / real'(n_ret));
      if (tohost == 32'd1) $display("[TB] PASS");
      else                 $display("[TB] FAIL (code %0d)", tohost);
      $finish;
    end
    if (cycle > maxcyc) begin
      $display("[TB] TIMEOUT after %0d cycles at pc=0x%08x rpc=0x%08x rins=0x%08x", cycle, dut.imem_addr, rpc, rins);
      $finish;
    end
  end
endmodule
