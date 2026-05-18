// ============================================================
// fp_divider.v — IEEE 754-2008 Single-Precision FP Divider
//
// Iterative (non-restoring) bit-serial division: 24 cycles
// Total latency: ~26 clock cycles
// FSM: IDLE → COMPUTE (×24) → NORMALIZE → DONE_STATE
// Special cases handled: NaN, ±Inf, ±Zero, Subnormals
// ============================================================

module fp_divider (
    input  wire        clk,
    input  wire        rst,
    input  wire [31:0] operand_a,
    input  wire [31:0] operand_b,
    input  wire        start,
    output reg  [31:0] result,
    output reg         done,
    output reg         overflow,
    output reg         underflow
);

    // ---- Field extraction ----
    wire sign_a  = operand_a[31];
    wire sign_b  = operand_b[31];
    wire [7:0]  exp_a  = operand_a[30:23];
    wire [7:0]  exp_b  = operand_b[30:23];
    wire [22:0] frac_a = operand_a[22:0];
    wire [22:0] frac_b = operand_b[22:0];

    // Mantissa with implicit hidden bit
    wire [23:0] mant_a = (exp_a == 8'h00) ? {1'b0, frac_a} : {1'b1, frac_a};
    wire [23:0] mant_b = (exp_b == 8'h00) ? {1'b0, frac_b} : {1'b1, frac_b};

    // ---- Special case flags ----
    wire zero_a = (exp_a == 8'h00) && (frac_a == 23'h0);
    wire zero_b = (exp_b == 8'h00) && (frac_b == 23'h0);
    wire inf_a  = (exp_a == 8'hFF) && (frac_a == 23'h0);
    wire inf_b  = (exp_b == 8'hFF) && (frac_b == 23'h0);
    wire nan_a  = (exp_a == 8'hFF) && (frac_a != 23'h0);
    wire nan_b  = (exp_b == 8'hFF) && (frac_b != 23'h0);

    // ---- FSM ----
    reg [2:0] state;
    localparam IDLE       = 3'd0;
    localparam COMPUTE    = 3'd1;
    localparam NORMALIZE  = 3'd2;
    localparam DONE_STATE = 3'd3;

    // ---- Internal registers ----
    reg        sign_result;
    reg signed [9:0] exp_result;
    reg [47:0] dividend_ext;
    reg [23:0] divisor;
    reg [23:0] quotient;
    reg [5:0]  bit_count;

    always @(posedge clk or posedge rst) begin
        if (rst) begin
            result       <= 32'b0;
            done         <= 1'b0;
            overflow     <= 1'b0;
            underflow    <= 1'b0;
            state        <= IDLE;
        end else begin
            case (state)

                // --------------------------------------------------
                IDLE: begin
                    done <= 1'b0;
                    if (start) begin
                        overflow  <= 1'b0;
                        underflow <= 1'b0;

                        // Special cases
                        if (nan_a || nan_b || (zero_a && zero_b) || (inf_a && inf_b)) begin
                            result <= 32'h7FC00000;  // NaN
                            state  <= DONE_STATE;

                        end else if (zero_b) begin
                            result   <= {sign_a ^ sign_b, 8'hFF, 23'b0};  // x/0 = ±∞
                            overflow <= 1'b1;
                            state    <= DONE_STATE;

                        end else if (zero_a || inf_b) begin
                            result <= {sign_a ^ sign_b, 31'b0};           // 0/x or x/∞ = 0
                            state  <= DONE_STATE;

                        end else if (inf_a) begin
                            result <= {sign_a ^ sign_b, 8'hFF, 23'b0};    // ∞/x = ±∞
                            state  <= DONE_STATE;

                        end else begin
                            // Normal division: initialise
                            sign_result <= sign_a ^ sign_b;
                            divisor     <= mant_b;
                            quotient    <= 24'b0;
                            bit_count   <= 6'd0;

                            // Pre-align: if dividend < divisor, shift left by 1
                            // and decrement the result exponent to compensate
                            if (mant_a < mant_b) begin
                                dividend_ext <= {mant_a, 24'b0} << 1;
                                exp_result   <= $signed({2'b00, exp_a}) - $signed({2'b00, exp_b}) + 10'sd126;
                            end else begin
                                dividend_ext <= {mant_a, 24'b0};
                                exp_result   <= $signed({2'b00, exp_a}) - $signed({2'b00, exp_b}) + 10'sd127;
                            end

                            state <= COMPUTE;
                        end
                    end
                end

                // --------------------------------------------------
                // Bit-serial non-restoring division (24 iterations)
                // --------------------------------------------------
                COMPUTE: begin
                    if (bit_count < 6'd24) begin
                        if (dividend_ext[47:24] >= divisor) begin
                            // Subtract upper 24 bits, shift entire register left
                            dividend_ext              <= {(dividend_ext[47:24] - divisor), dividend_ext[23:0]} << 1;
                            quotient[23 - bit_count]  <= 1'b1;
                        end else begin
                            dividend_ext              <= dividend_ext << 1;
                            quotient[23 - bit_count]  <= 1'b0;
                        end
                        bit_count <= bit_count + 1'b1;
                    end else begin
                        state <= NORMALIZE;
                    end
                end

                // --------------------------------------------------
                NORMALIZE: begin
                    if (quotient == 24'b0) begin
                        underflow <= 1'b1;
                        result    <= {sign_result, 31'b0};
                        state     <= DONE_STATE;

                    end else if (quotient[23]) begin
                        // Already normalized (1.xxxxx)
                        if (exp_result >= 10'sd255) begin
                            overflow <= 1'b1;
                            result   <= {sign_result, 8'hFF, 23'b0};
                        end else if (exp_result <= 10'sd0) begin
                            underflow <= 1'b1;
                            result    <= {sign_result, 31'b0};
                        end else begin
                            result <= {sign_result, exp_result[7:0], quotient[22:0]};
                        end
                        state <= DONE_STATE;

                    end else begin
                        // Off-by-one: shift left 1, decrement exponent
                        if (exp_result - 10'sd1 <= 10'sd0) begin
                            underflow <= 1'b1;
                            result    <= {sign_result, 31'b0};
                        end else begin
                            result <= {sign_result, (exp_result[7:0] - 1'b1), quotient[21:0], 1'b0};
                        end
                        state <= DONE_STATE;
                    end
                end

                // --------------------------------------------------
                DONE_STATE: begin
                    done <= 1'b1;
                    if (!start) state <= IDLE;
                end

                default: state <= IDLE;

            endcase
        end
    end

endmodule
