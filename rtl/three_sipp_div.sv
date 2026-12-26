// ============================================================================
// three_sipp_div.sv — RV32M divide/remainder, iterative (one quotient bit per clock,
// starting at the dividend's top set bit). Multiplies are not here: the cores
// register the DSP partial products and add them in the last pipeline stage.
//   start: one-cycle pulse with op/a/b. done: one-cycle pulse with result valid.
// ============================================================================
`include "three_sipp_esr_pkg.sv"

module three_sipp_div
  import three_sipp_esr_pkg::*;
(
  input  logic            clk,
  input  logic            rst,
  input  logic            start,
  input  logic            is_signed,
  input  logic            is_rem,
  input  logic [XLEN-1:0] a,
  input  logic [XLEN-1:0] b,
  output logic            busy,
  output logic            done,
  output logic [XLEN-1:0] result
);
  typedef enum logic [1:0] { S_IDLE, S_NORM, S_DIV, S_FIN } state_e;
  state_e          state;
  logic            rem_q, neg_q, by_zero;
  logic [4:0]      idx, msb;
  logic [XLEN-1:0] n, d, q, r;          // magnitudes, quotient, remainder
  wire  [XLEN:0]   sh  = {r, n[idx]};
  wire  [XLEN:0]   sub = sh - {1'b0, d};
  wire  [XLEN-1:0] mag = rem_q ? r : q;

  always_comb begin
    msb = 5'd0;
    for (int i = 1; i < 32; i++) if (n[i]) msb = 5'(i);
  end
  assign busy = (state != S_IDLE);

  always_ff @(posedge clk) begin
    if (rst) begin
      state <= S_IDLE; done <= 1'b0; result <= '0;
    end else begin
      done <= 1'b0;
      unique case (state)
        S_IDLE: if (start) begin
          n       <= (is_signed && a[31]) ? -a : a;
          d       <= (is_signed && b[31]) ? -b : b;
          rem_q   <= is_rem;
          // x/0 = -1 and x%0 = x fall out of the iteration (every step subtracts 0),
          // as does INT_MIN/-1; only the sign of a quotient by zero needs care.
          neg_q   <= is_signed && (is_rem ? a[31] : (a[31] ^ b[31]));
          by_zero <= (b == 32'd0);
          q <= '0; r <= '0;
          state   <= S_NORM;
        end
        S_NORM: begin idx <= msb; state <= S_DIV; end
        S_DIV: begin
          q   <= {q[XLEN-2:0], !sub[XLEN]};
          r   <= sub[XLEN] ? sh[XLEN-1:0] : sub[XLEN-1:0];
          idx <= idx - 5'd1;
          if (idx == 5'd0) state <= S_FIN;
        end
        S_FIN: begin
          result <= (by_zero && !rem_q) ? '1 : neg_q ? -mag : mag;
          done   <= 1'b1;
          state  <= S_IDLE;
        end
      endcase
    end
  end
endmodule
