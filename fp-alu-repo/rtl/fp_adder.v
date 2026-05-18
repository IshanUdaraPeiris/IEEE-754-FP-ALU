// ============================================================
// fp_adder.v — IEEE 754-2008 Single-Precision FP Adder
//
// Performs addition of two 32-bit FP numbers.
// Subtraction is handled by the caller (fp_alu) by flipping
// bit [31] of operand_b before invoking this module.
//
// Latency: 1 clock cycle (registered output)
// Special cases handled: NaN, ±Inf, ±Zero, Subnormals
// Rounding: Round-toward-zero (truncation)
// ============================================================

module fp_adder (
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

    // ---- Special case flags ----
    wire zero_a = (exp_a == 8'h00) && (frac_a == 23'h0);
    wire zero_b = (exp_b == 8'h00) && (frac_b == 23'h0);
    wire inf_a  = (exp_a == 8'hFF) && (frac_a == 23'h0);
    wire inf_b  = (exp_b == 8'hFF) && (frac_b == 23'h0);
    wire nan_a  = (exp_a == 8'hFF) && (frac_a != 23'h0);
    wire nan_b  = (exp_b == 8'hFF) && (frac_b != 23'h0);

    // ---- Internal registers ----
    reg [7:0]  exp_diff;
    // Extended mantissa: [hidden bit][23-bit fraction][2 guard bits] = 27 bits
    reg [26:0] mant_a_full, mant_b_full;
    reg [26:0] mant_sum;
    reg [7:0]  exp_result;
    reg        sign_result;
    reg [4:0]  shift_count;

    always @(posedge clk or posedge rst) begin
        if (rst) begin
            result    <= 32'b0;
            done      <= 1'b0;
            overflow  <= 1'b0;
            underflow <= 1'b0;
        end else if (start && !done) begin
            done      <= 1'b1;
            overflow  <= 1'b0;
            underflow <= 1'b0;

            // --------------------------------------------------
            // Special case handling
            // --------------------------------------------------
            if (nan_a || nan_b) begin
                result <= 32'h7FC00000; // quiet NaN

            end else if (inf_a && inf_b) begin
                if (sign_a == sign_b)
                    result <= {sign_a, 8'hFF, 23'b0}; // same-sign ∞
                else
                    result <= 32'h7FC00000;            // ∞ − ∞ = NaN

            end else if (inf_a) begin
                result <= {sign_a, 8'hFF, 23'b0};

            end else if (inf_b) begin
                result <= {sign_b, 8'hFF, 23'b0};

            end else if (zero_a && zero_b) begin
                result <= {sign_a & sign_b, 31'b0};   // signed zero

            end else if (zero_a) begin
                result <= operand_b;

            end else if (zero_b) begin
                result <= operand_a;

            end else begin
                // --------------------------------------------------
                // Normal / subnormal addition
                // --------------------------------------------------

                // Prepare extended mantissas with hidden bit + 2 guard bits
                mant_a_full = (exp_a == 8'h00)
                    ? {2'b00, frac_a, 2'b00}   // subnormal: implicit 0
                    : {2'b01, frac_a, 2'b00};  // normal:    implicit 1

                mant_b_full = (exp_b == 8'h00)
                    ? {2'b00, frac_b, 2'b00}
                    : {2'b01, frac_b, 2'b00};

                // Align to the larger exponent
                if (exp_a >= exp_b) begin
                    exp_result  = exp_a;
                    exp_diff    = exp_a - exp_b;
                    mant_b_full = (exp_diff > 26) ? 27'b0 : (mant_b_full >> exp_diff);
                    mant_sum    = mant_a_full;
                    sign_result = sign_a;
                end else begin
                    exp_result  = exp_b;
                    exp_diff    = exp_b - exp_a;
                    mant_a_full = (exp_diff > 26) ? 27'b0 : (mant_a_full >> exp_diff);
                    mant_sum    = mant_b_full;
                    sign_result = sign_b;
                end

                // Add or subtract mantissas
                if (sign_a == sign_b) begin
                    mant_sum = mant_sum + (exp_a >= exp_b ? mant_b_full : mant_a_full);
                end else begin
                    if (exp_a >= exp_b)
                        mant_sum = mant_sum - mant_b_full;
                    else
                        mant_sum = mant_sum - mant_a_full;

                    // Negative result → take magnitude and flip sign
                    if (mant_sum[26]) begin
                        mant_sum    = ~mant_sum + 1'b1;
                        sign_result = ~sign_result;
                    end
                end

                // Zero result
                if (mant_sum == 27'b0) begin
                    result <= {sign_result, 31'b0};

                end else begin
                    // --------------------------------------------------
                    // Normalization
                    // --------------------------------------------------
                    if (mant_sum[26]) begin
                        // Carry-out: shift right 1
                        if (exp_result == 8'hFE) begin
                            overflow <= 1'b1;
                            result   <= {sign_result, 8'hFF, 23'b0};
                        end else begin
                            mant_sum   = mant_sum >> 1;
                            exp_result = exp_result + 1'b1;
                        end
                    end

                    if (!overflow) begin
                        // Find leading 1 from bit 25 downward
                        if      (mant_sum[25]) shift_count = 0;
                        else if (mant_sum[24]) shift_count = 1;
                        else if (mant_sum[23]) shift_count = 2;
                        else if (mant_sum[22]) shift_count = 3;
                        else if (mant_sum[21]) shift_count = 4;
                        else if (mant_sum[20]) shift_count = 5;
                        else if (mant_sum[19]) shift_count = 6;
                        else if (mant_sum[18]) shift_count = 7;
                        else if (mant_sum[17]) shift_count = 8;
                        else if (mant_sum[16]) shift_count = 9;
                        else if (mant_sum[15]) shift_count = 10;
                        else if (mant_sum[14]) shift_count = 11;
                        else if (mant_sum[13]) shift_count = 12;
                        else if (mant_sum[12]) shift_count = 13;
                        else if (mant_sum[11]) shift_count = 14;
                        else if (mant_sum[10]) shift_count = 15;
                        else if (mant_sum[9])  shift_count = 16;
                        else if (mant_sum[8])  shift_count = 17;
                        else if (mant_sum[7])  shift_count = 18;
                        else if (mant_sum[6])  shift_count = 19;
                        else if (mant_sum[5])  shift_count = 20;
                        else if (mant_sum[4])  shift_count = 21;
                        else if (mant_sum[3])  shift_count = 22;
                        else                   shift_count = 23;

                        if (shift_count > exp_result) begin
                            underflow <= 1'b1;
                            result    <= {sign_result, 31'b0};
                        end else begin
                            mant_sum   = mant_sum << shift_count;
                            exp_result = exp_result - shift_count;

                            if (exp_result == 8'h00)
                                result <= {sign_result, 8'h00, mant_sum[24:2]};  // subnormal
                            else
                                result <= {sign_result, exp_result, mant_sum[24:2]};
                        end
                    end
                end
            end

        end else if (!start) begin
            done <= 1'b0;
        end
    end

endmodule
