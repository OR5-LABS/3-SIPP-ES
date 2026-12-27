// ============================================================================
// three_sipp_div.sv — RV32M divide/remainder unit (multi-cycle).
//
// Restoring division on absolute values, two quotient bits per cycle.
// The dividend is first aligned to the divisor, so only the quotient
// bits that can be non-zero are computed: small quotients take one step.
// A sign fix-up cycle is added only when the result is negative.
// Implements the RISC-V results for division by zero and overflow.
//
// Handshake: pulse `start` for one cycle with op/a/b valid. `busy` stays high
// while computing; `done` pulses for one cycle when `result` is valid.
// ============================================================================
`include "three_sipp_esr_pkg.sv"

module three_sipp_div
  import three_sipp_esr_pkg::*;
#(
  // Area options, results are the same. ALIGN=0 drops only the leading zeros of the dividend
  // instead of starting at the first quotient bit; STEP2=0 computes one bit per cycle.
  parameter bit ALIGN = 1'b1,
  parameter bit STEP2 = 1'b1
)(
  input  logic              clk,
  input  logic              rst,
  input  logic              start,
  input  logic              is_signed,
  input  logic              is_rem,
  input  logic [XLEN-1:0]   a,
  input  logic [XLEN-1:0]   b,
  output logic              busy,
  output wire               done,
  output wire  [XLEN-1:0]   result
);
  typedef enum logic [1:0] { S_IDLE, S_NORM, S_DIV, S_FIN } state_e;
  state_e state;

  logic            want_rem, neg_q, div_by_zero, div_overflow;
  logic [XLEN-1:0] a_q, dd, dv;            // raw dividend; |dividend|; |divisor|
  logic [XLEN-1:0] rem, rest, quot;        // partial remainder (< divisor), dividend bits left
  logic [5:0]      cnt;                    // quotient bits still to compute
  logic            done_q;
  logic [XLEN-1:0] result_q;

  assign busy   = (state != S_IDLE);
  assign done   = done_q;
  assign result = result_q;

  // ---- alignment (S_NORM) ---------------------------------------------------
  function automatic logic [4:0] msb(input logic [XLEN-1:0] v);
    msb = 5'd0;
    for (int i = 1; i < 32; i++) if (v[i]) msb = 5'(i);
  endfunction
  wire [5:0]  k     = {1'b0, msb(dd)} - {1'b0, msb(dv)};   // k[5]: quotient is certainly 0
  wire [63:0] align = ALIGN ? {32'b0, dd} << (5'd31 - k[4:0]) : {32'b0, dd << ~msb(dd)};     // remainder starts at |dividend| >> (k+1)

  // ---- two restoring steps ---------------------------------------------------
  wire [XLEN:0]   s1 = {rem, rest[31]};
  wire [XLEN:0]   d1 = s1 - {1'b0, dv};
  wire [XLEN-1:0] r1 = d1[XLEN] ? s1[XLEN-1:0] : d1[XLEN-1:0];
  wire [XLEN:0]   s2 = {r1, rest[30]};
  wire [XLEN:0]   d2 = s2 - {1'b0, dv};
  wire [XLEN-1:0] r2 = d2[XLEN] ? s2[XLEN-1:0] : d2[XLEN-1:0];
  wire            one    = !STEP2 || (cnt == 6'd1);
  wire [XLEN-1:0] rem_n  = one ? r1 : r2;
  wire [XLEN-1:0] quot_n = one ? {quot[30:0], ~d1[XLEN]} : {quot[29:0], ~d1[XLEN], ~d2[XLEN]};
  wire            last   = STEP2 ? (cnt <= 6'd2) : (cnt == 6'd1);

  always_ff @(posedge clk) begin
    if (rst) begin
      state    <= S_IDLE;
      done_q   <= 1'b0;
      result_q <= '0;
    end else begin
      done_q <= 1'b0;
      unique case (state)
        S_IDLE: if (start) begin
          want_rem     <= is_rem;
          neg_q        <= is_signed && (is_rem ? a[31] : (a[31] ^ b[31]));
          div_by_zero  <= (b == 32'd0);
          div_overflow <= is_signed && (a == 32'h8000_0000) && (b == 32'hFFFF_FFFF);
          a_q          <= a;
          dd           <= (is_signed && a[31]) ? (~a + 1'b1) : a;
          dv           <= (is_signed && b[31]) ? (~b + 1'b1) : b;
          state        <= S_NORM;
        end

        S_NORM: begin
          rem  <= align[63:32];
          rest <= align[31:0];
          quot <= '0;
          cnt  <= {1'b0, ALIGN ? k[4:0] : msb(dd)} + 6'd1;
          // without ALIGN the steps give the right result for |a| < |b| and for the overflow
          if (div_by_zero || (ALIGN && (div_overflow || k[5]))) begin
            // x/0 = -1, x%0 = x; overflow: -2^31/-1 = -2^31, remainder 0; |a| < |b|: 0 and a
            result_q <= div_by_zero  ? (want_rem ? a_q : 32'hFFFF_FFFF)
                      : !ALIGN       ? a_q
                      : div_overflow ? (want_rem ? 32'd0 : 32'h8000_0000)
                      :                (want_rem ? a_q : 32'd0);
            done_q <= 1'b1;
            state  <= S_IDLE;
          end else state <= S_DIV;
        end

        S_DIV: begin
          rem  <= rem_n;
          quot <= quot_n;
          rest <= STEP2 ? rest << 2 : rest << 1;
          cnt  <= cnt - (STEP2 ? 6'd2 : 6'd1);
          if (last) begin
            result_q <= want_rem ? rem_n : quot_n;
            done_q   <= !neg_q;
            state    <= neg_q ? S_FIN : S_IDLE;
          end
        end

        S_FIN: begin
          result_q <= ~result_q + 1'b1;
          done_q   <= 1'b1;
          state    <= S_IDLE;
        end
      endcase
    end
  end
endmodule
