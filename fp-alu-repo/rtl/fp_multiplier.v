// ============================================================
// fp_multiplier.v — IEEE 754-2008 Single-Precision FP Multiplier
//
// 3-state FSM: IDLE → MULTIPLY → NORMALIZE → DONE_STATE
// Latency: 3 clock cycles
// Special cases handled: NaN, ±Inf, ±Zero, Subnormals
// Rounding: Round-toward-zero (truncation)
// ============================================================

module fp_multiplier (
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

    // Mantissa with implicit hidden bit (subnormal → implicit 0)
    wire [23:0] mant_a = (exp_a == 8'h00) ? {1'b0, frac_a} : {1'b1, frac_a};
    wire [23:0] mant_b = (exp_b == 8'h00) ? {1'b0, frac_b} : {1'b1, frac_b};

    // ---- Special case flags ----
    wire zero_a = (exp_a == 8'h00) && (frac_a == 23'h0);
    wire zero_b = (exp_b == 8'h00) && (frac_b == 23'h0);
    wire inf_a  = (exp_a == 8'hFF) && (frac_a == 23'h0);
    wire inf_b  = (exp_b == 8'hFF) && (frac_b == 23'h0);
    wire nan_a  = (exp_a == 8'hFF) && (frac_a != 23'h0);
    wire nan_b  = (exp_b == 8'hFF) && (frac_b != 23'h0);

    // ---- Combinational pre-computation (latched in MULTIPLY state) ----
    wire [8:0]  exp_a_eff_w  = (exp_a == 8'h00) ? 9'd1 : {1'b0, exp_a};
    wire [8:0]  exp_b_eff_w  = (exp_b == 8'h00) ? 9'd1 : {1'b0, exp_b};
    wire signed [9:0] exp_sum_w =
        $signed({1'b0, exp_a_eff_w}) + $signed({1'b0, exp_b_eff_w}) - 10'sd127;
    wire [47:0] mant_product_w = mant_a * mant_b;
    wire        sign_w         = sign_a ^ sign_b;

    // ---- FSM ----
    reg [1:0] state;
    localparam IDLE       = 2'd0;
    localparam MULTIPLY   = 2'd1;
    localparam NORMALIZE  = 2'd2;
    localparam DONE_STATE = 2'd3;

    // ---- Latched internal registers ----
    reg        sign_result;
    reg signed [9:0] exp_result;
    reg [47:0] mant_product;
    reg [47:0] mant_temp;
    reg signed [9:0] adjusted_exp;
    reg [22:0] frac_out;
    integer    shift;
    integer    right_shift;
    reg [23:0] mant24;
    reg [23:0] mant_denorm;

    always @(posedge clk or posedge rst) begin
        if (rst) begin
            result       <= 32'b0;
            done         <= 1'b0;
            overflow     <= 1'b0;
            underflow    <= 1'b0;
            state        <= IDLE;
            sign_result  <= 1'b0;
            exp_result   <= 10'sd0;
            mant_product <= 48'd0;
        end else begin
            case (state)

                // --------------------------------------------------
                IDLE: begin
                    done <= 1'b0;
                    if (start) begin
                        overflow  <= 1'b0;
                        underflow <= 1'b0;

                        if (nan_a || nan_b) begin
                            result <= 32'h7FC00000;          // qNaN
                            state  <= DONE_STATE;
                        end else if ((inf_a && zero_b) || (zero_a && inf_b)) begin
                            result <= 32'h7FC00000;          // ∞ × 0 = NaN
                            state  <= DONE_STATE;
                        end else if (inf_a || inf_b) begin
                            result <= {sign_a ^ sign_b, 8'hFF, 23'b0}; // ±∞
                            state  <= DONE_STATE;
                        end else if (zero_a || zero_b) begin
                            result <= {sign_a ^ sign_b, 31'b0};        // signed zero
                            state  <= DONE_STATE;
                        end else begin
                            state <= MULTIPLY;
                        end
                    end
                end

                // --------------------------------------------------
                MULTIPLY: begin
                    // Latch combinational results
                    sign_result  <= sign_w;
                    exp_result   <= exp_sum_w;
                    mant_product <= mant_product_w;
                    state        <= NORMALIZE;
                end

                // --------------------------------------------------
                NORMALIZE: begin
                    if (mant_product == 48'b0) begin
                        result <= {sign_result, 31'b0};
                        state  <= DONE_STATE;
                    end else begin
                        // Place leading 1 at bit 46
                        if (mant_product[47]) begin
                            mant_temp    = mant_product >> 1;
                            adjusted_exp = exp_result + 10'sd1;
                        end else begin
                            mant_temp    = mant_product;
                            adjusted_exp = exp_result;
                        end

                        // Additional left-normalisation if needed
                        shift = 0;
                        if (!mant_temp[46]) begin
                            if      (mant_temp[45]) shift = 1;
                            else if (mant_temp[44]) shift = 2;
                            else if (mant_temp[43]) shift = 3;
                            else if (mant_temp[42]) shift = 4;
                            else if (mant_temp[41]) shift = 5;
                            else if (mant_temp[40]) shift = 6;
                            else if (mant_temp[39]) shift = 7;
                            else if (mant_temp[38]) shift = 8;
                            else if (mant_temp[37]) shift = 9;
                            else if (mant_temp[36]) shift = 10;
                            else if (mant_temp[35]) shift = 11;
                            else if (mant_temp[34]) shift = 12;
                            else if (mant_temp[33]) shift = 13;
                            else if (mant_temp[32]) shift = 14;
                            else if (mant_temp[31]) shift = 15;
                            else if (mant_temp[30]) shift = 16;
                            else if (mant_temp[29]) shift = 17;
                            else if (mant_temp[28]) shift = 18;
                            else if (mant_temp[27]) shift = 19;
                            else if (mant_temp[26]) shift = 20;
                            else if (mant_temp[25]) shift = 21;
                            else if (mant_temp[24]) shift = 22;
                            else if (mant_temp[23]) shift = 23;
                            else                    shift = 24;

                            if (shift >= 24) begin
                                underflow <= 1'b1;
                                result    <= {sign_result, 31'b0};
                                state     <= DONE_STATE;
                            end else begin
                                mant_temp    = mant_temp << shift;
                                adjusted_exp = adjusted_exp - shift;
                            end
                        end

                        if (state != DONE_STATE) begin
                            frac_out = mant_temp[45:23];

                            if (adjusted_exp >= 10'sd255) begin
                                overflow <= 1'b1;
                                result   <= {sign_result, 8'hFF, 23'b0};

                            end else if (adjusted_exp >= 10'sd1) begin
                                result <= {sign_result, adjusted_exp[7:0], frac_out};

                            end else begin
                                // Subnormal result
                                right_shift = 1 - adjusted_exp;
                                mant24      = mant_temp[46:23];

                                if (right_shift >= 25) begin
                                    underflow <= 1'b1;
                                    result    <= {sign_result, 31'b0};
                                end else begin
                                    mant_denorm = mant24 >> right_shift;
                                    result      <= {sign_result, 8'h00, mant_denorm[22:0]};
                                end
                            end
                            state <= DONE_STATE;
                        end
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
