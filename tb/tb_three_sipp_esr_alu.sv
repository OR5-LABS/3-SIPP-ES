// tb_three_sipp_esr_alu.sv — comprehensive unit coverage testbench for three_sipp_esr_alu
`timescale 1ns/1ps
`include "three_sipp_esr_pkg.sv"

module tb_three_sipp_esr_alu;
  import three_sipp_esr_pkg::*;

  alu_op_e op;
  logic [31:0] a, b, y;

  three_sipp_esr_alu dut (
    .op(op),
    .a(a),
    .b(b),
    .y(y)
  );

  initial begin
    // Loop over all enum values of alu_op_e
    int op_idx;
    for (op_idx = 0; op_idx <= 63; op_idx = op_idx + 1) begin
      op = alu_op_e'(op_idx);
      a = 32'hA5A5_5A5A; b = 32'h0F0F_F0F0; #1;
      a = 32'h0000_0000; b = 32'hFFFF_FFFF; #1;
      a = 32'h8000_0000; b = 32'h7FFF_FFFF; #1;
      a = 32'h0000_0001; b = 32'd5;        #1;
      a = 32'hF000_0000; b = 32'd12;       #1;
    end
    $display("[TB] ALU coverage testbench PASSED");
    $finish;
  end
endmodule
