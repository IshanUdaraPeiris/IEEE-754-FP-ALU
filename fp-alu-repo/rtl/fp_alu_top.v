// ============================================================
// fp_alu.v — FP ALU Dispatcher
//
// Routes ADD/SUB/MUL/DIV to the appropriate submodule.
// SUB is implemented as A + (-B): bit[31] of B is flipped.
//
// Operations:
//   OP_ADD = 3'd0   OP_SUB = 3'd1
//   OP_MUL = 3'd2   OP_DIV = 3'd3
// ============================================================

module fp_alu (
    input  wire        clk,
    input  wire        rst,
    input  wire [31:0] operand_a,
    input  wire [31:0] operand_b,
    input  wire        start,
    input  wire [2:0]  operation,
    output reg  [31:0] result,
    output reg         done,
    output reg         overflow,
    output reg         underflow
);

    localparam OP_ADD = 3'd0;
    localparam OP_SUB = 3'd1;
    localparam OP_MUL = 3'd2;
    localparam OP_DIV = 3'd3;

    // Rising-edge detector on start
    reg  start_d;
    wire start_pulse = start & ~start_d;

    reg [31:0] a_lat, b_lat;
    reg [2:0]  op_lat;
    reg        launch;
    reg        busy;

    wire do_add = (op_lat == OP_ADD) || (op_lat == OP_SUB);
    wire do_mul = (op_lat == OP_MUL);
    wire do_div = (op_lat == OP_DIV);

    wire fire_add = launch & do_add;
    wire fire_mul = launch & do_mul;
    wire fire_div = launch & do_div;

    // SUB: flip sign bit of B, then add
    wire [31:0] b_for_add = (op_lat == OP_SUB)
        ? {~b_lat[31], b_lat[30:0]}
        :  b_lat;

    // Submodule result wires
    wire [31:0] add_result, mul_result, div_result;
    wire add_done, mul_done, div_done;
    wire add_overflow, add_underflow;
    wire mul_overflow, mul_underflow;
    wire div_overflow, div_underflow;

    fp_adder u_add (
        .clk(clk), .rst(rst),
        .operand_a(a_lat), .operand_b(b_for_add),
        .start(fire_add),
        .result(add_result), .done(add_done),
        .overflow(add_overflow), .underflow(add_underflow)
    );

    fp_multiplier u_mul (
        .clk(clk), .rst(rst),
        .operand_a(a_lat), .operand_b(b_lat),
        .start(fire_mul),
        .result(mul_result), .done(mul_done),
        .overflow(mul_overflow), .underflow(mul_underflow)
    );

    fp_divider u_div (
        .clk(clk), .rst(rst),
        .operand_a(a_lat), .operand_b(b_lat),
        .start(fire_div),
        .result(div_result), .done(div_done),
        .overflow(div_overflow), .underflow(div_underflow)
    );

    always @(posedge clk or posedge rst) begin
        if (rst) begin
            start_d   <= 1'b0;
            a_lat     <= 32'd0; b_lat <= 32'd0; op_lat <= 3'd0;
            launch    <= 1'b0;  busy  <= 1'b0;
            result    <= 32'd0; done  <= 1'b0;
            overflow  <= 1'b0;  underflow <= 1'b0;
        end else begin
            start_d <= start;
            done    <= 1'b0;
            if (launch) launch <= 1'b0;

            // Accept a new command on rising edge of start while not busy
            if (start_pulse && !busy) begin
                a_lat     <= operand_a;
                b_lat     <= operand_b;
                op_lat    <= operation;
                overflow  <= 1'b0;
                underflow <= 1'b0;

                case (operation)
                    OP_ADD, OP_SUB, OP_MUL, OP_DIV: begin
                        busy   <= 1'b1;
                        launch <= 1'b1;
                    end
                    default: begin
                        result    <= 32'h7FC00000;  // unsupported op → NaN
                        done      <= 1'b1;
                        busy      <= 1'b0;
                        launch    <= 1'b0;
                    end
                endcase
            end

            // Wait for active submodule to complete
            if (busy) begin
                if (do_add && add_done) begin
                    result <= add_result; overflow <= add_overflow; underflow <= add_underflow;
                    done <= 1'b1; busy <= 1'b0;
                end else if (do_mul && mul_done) begin
                    result <= mul_result; overflow <= mul_overflow; underflow <= mul_underflow;
                    done <= 1'b1; busy <= 1'b0;
                end else if (do_div && div_done) begin
                    result <= div_result; overflow <= div_overflow; underflow <= div_underflow;
                    done <= 1'b1; busy <= 1'b0;
                end
            end
        end
    end

endmodule


// ============================================================
// fp_alu_top.v — FPGA Top-Level (Altera DE2 Board)
//
// User Interface via switches and push-buttons:
//   SW[17:16] : operation select (00=ADD, 01=SUB, 10=MUL, 11=DIV)
//   SW[15:0]  : data input
//   KEY[0]    : active-low reset
//   KEY[1]    : load lower 16 bits of current operand
//   KEY[2]    : load upper 16 bits of current operand + advance state
//   KEY[3]    : confirm / trigger computation
//   HEX7–0   : 32-bit hex display of operands or result
//   LEDR      : status indicators
// ============================================================

`timescale 1ns / 1ps
module fp_alu_top (
    input  wire        CLOCK_50,
    input  wire [17:0] SW,
    input  wire [3:0]  KEY,
    output wire [6:0]  HEX0, HEX1, HEX2, HEX3, HEX4, HEX5, HEX6, HEX7,
    output wire [17:0] LEDR
);

    // ---- Internal state ----
    reg [31:0] operand_a, operand_b, result_reg, display_value;
    reg [3:0]  key_prev;
    reg [2:0]  state;
    reg [1:0]  operation_saved;
    reg [3:0]  operation_change_delay;

    localparam IDLE        = 3'd0;
    localparam LOAD_A      = 3'd1;
    localparam DISPLAY_A   = 3'd2;
    localparam LOAD_B      = 3'd3;
    localparam DISPLAY_B   = 3'd4;
    localparam COMPUTING   = 3'd5;
    localparam SHOW_RESULT = 3'd6;

    // ---- ALU wiring ----
    reg [2:0]  operation;
    reg        alu_start, computing_flag;
    wire [31:0] alu_result;
    wire        alu_done, alu_overflow, alu_underflow;

    fp_alu u_alu (
        .clk(CLOCK_50), .rst(~KEY[0]),
        .operand_a(operand_a), .operand_b(operand_b),
        .start(alu_start), .operation(operation),
        .result(alu_result), .done(alu_done),
        .overflow(alu_overflow), .underflow(alu_underflow)
    );

    // Operation decode (combinational)
    always @(*) begin
        case (SW[17:16])
            2'b00: operation = 3'b000;
            2'b01: operation = 3'b001;
            2'b10: operation = 3'b010;
            2'b11: operation = 3'b011;
            default: operation = 3'b000;
        endcase
    end

    wire operation_changed = (SW[17:16] != operation_saved) && (state == SHOW_RESULT);

    // ---- Main FSM ----
    always @(posedge CLOCK_50) begin
        if (~KEY[0]) begin
            operand_a <= 32'h0; operand_b <= 32'h0;
            result_reg <= 32'h0; display_value <= 32'h0;
            state <= IDLE; alu_start <= 1'b0; computing_flag <= 1'b0;
            key_prev <= 4'b1111; operation_saved <= 2'b00;
            operation_change_delay <= 4'd0;
        end else begin
            key_prev <= KEY;

            case (state)
                IDLE: begin
                    display_value <= 32'h0;
                    alu_start <= 1'b0; computing_flag <= 1'b0;
                    operation_change_delay <= 4'd0;
                    state <= LOAD_A;
                end

                LOAD_A: begin
                    display_value <= operand_a;
                    alu_start <= 1'b0; computing_flag <= 1'b0;
                    if (key_prev[1] && !KEY[1]) operand_a[15:0]  <= SW[15:0];
                    if (key_prev[2] && !KEY[2]) begin
                        operand_a[31:16] <= SW[15:0];
                        state <= DISPLAY_A;
                    end
                end

                DISPLAY_A: begin
                    display_value <= operand_a;
                    alu_start <= 1'b0; computing_flag <= 1'b0;
                    if (key_prev[3] && !KEY[3]) state <= LOAD_B;
                end

                LOAD_B: begin
                    display_value <= operand_b;
                    alu_start <= 1'b0; computing_flag <= 1'b0;
                    if (key_prev[1] && !KEY[1]) operand_b[15:0]  <= SW[15:0];
                    if (key_prev[2] && !KEY[2]) begin
                        operand_b[31:16] <= SW[15:0];
                        state <= DISPLAY_B;
                    end
                end

                DISPLAY_B: begin
                    display_value <= operand_b;
                    alu_start <= 1'b0; computing_flag <= 1'b0;
                    if (key_prev[3] && !KEY[3]) begin
                        alu_start <= 1'b1; computing_flag <= 1'b1;
                        operation_saved <= SW[17:16];
                        state <= COMPUTING;
                    end
                end

                COMPUTING: begin
                    display_value <= alu_result;
                    if (alu_done && computing_flag) begin
                        result_reg <= alu_result;
                        alu_start <= 1'b0; computing_flag <= 1'b0;
                        operation_change_delay <= 4'd0;
                        state <= SHOW_RESULT;
                    end
                end

                SHOW_RESULT: begin
                    display_value <= result_reg;
                    if (operation_changed) begin
                        if (operation_change_delay < 4'd10) begin
                            operation_change_delay <= operation_change_delay + 1'b1;
                            alu_start <= 1'b0;
                        end else begin
                            alu_start <= 1'b1; computing_flag <= 1'b1;
                            operation_saved <= SW[17:16];
                            operation_change_delay <= 4'd0;
                            state <= COMPUTING;
                        end
                    end else begin
                        alu_start <= 1'b0;
                        operation_change_delay <= 4'd0;
                    end
                    if (key_prev[1] && !KEY[1]) begin
                        alu_start <= 1'b0; operation_change_delay <= 4'd0;
                        state <= LOAD_A;
                    end
                    if (key_prev[2] && !KEY[2]) begin
                        alu_start <= 1'b0; operation_change_delay <= 4'd0;
                        state <= LOAD_B;
                    end
                end

                default: state <= IDLE;
            endcase
        end
    end

    // ---- LED indicators ----
    assign LEDR[0]     = (state == LOAD_A);
    assign LEDR[1]     = (state == DISPLAY_A);
    assign LEDR[2]     = (state == LOAD_B);
    assign LEDR[3]     = (state == DISPLAY_B);
    assign LEDR[4]     = (state == COMPUTING);
    assign LEDR[5]     = (state == SHOW_RESULT);
    assign LEDR[6]     = alu_overflow;
    assign LEDR[7]     = alu_underflow;
    assign LEDR[10:8]  = state;
    assign LEDR[12:11] = SW[17:16];
    assign LEDR[13]    = alu_start;
    assign LEDR[14]    = alu_done;
    assign LEDR[15]    = operation_changed;
    assign LEDR[17:16] = operation_saved;

    // ---- 7-Segment display ----
    HexDriver h0 (.hex(display_value[3:0]),   .seg(HEX0));
    HexDriver h1 (.hex(display_value[7:4]),   .seg(HEX1));
    HexDriver h2 (.hex(display_value[11:8]),  .seg(HEX2));
    HexDriver h3 (.hex(display_value[15:12]), .seg(HEX3));
    HexDriver h4 (.hex(display_value[19:16]), .seg(HEX4));
    HexDriver h5 (.hex(display_value[23:20]), .seg(HEX5));
    HexDriver h6 (.hex(display_value[27:24]), .seg(HEX6));
    HexDriver h7 (.hex(display_value[31:28]), .seg(HEX7));

endmodule


// ============================================================
// HexDriver.v — 4-bit to 7-Segment Decoder (active low)
// ============================================================

module HexDriver (
    input  wire [3:0] hex,
    output reg  [6:0] seg
);
    always @(*) begin
        case (hex)
            4'h0: seg = 7'b1000000;
            4'h1: seg = 7'b1111001;
            4'h2: seg = 7'b0100100;
            4'h3: seg = 7'b0110000;
            4'h4: seg = 7'b0011001;
            4'h5: seg = 7'b0010010;
            4'h6: seg = 7'b0000010;
            4'h7: seg = 7'b1111000;
            4'h8: seg = 7'b0000000;
            4'h9: seg = 7'b0010000;
            4'hA: seg = 7'b0001000;
            4'hB: seg = 7'b0000011;
            4'hC: seg = 7'b1000110;
            4'hD: seg = 7'b0100001;
            4'hE: seg = 7'b0000110;
            4'hF: seg = 7'b0001110;
            default: seg = 7'b1111111;
        endcase
    end
endmodule
