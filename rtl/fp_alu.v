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

    // start rising-edge detect
    reg start_d;
    wire start_pulse = start & ~start_d;

    reg [31:0] a_lat, b_lat;
    reg [2:0]  op_lat;

    reg launch;
    reg busy;

    wire do_add = (op_lat == OP_ADD) || (op_lat == OP_SUB);
    wire do_mul = (op_lat == OP_MUL);
    wire do_div = (op_lat == OP_DIV);

    wire fire_add = launch & do_add;
    wire fire_mul = launch & do_mul;
    wire fire_div = launch & do_div;

    // For SUB: flip sign of B into adder (A + (-B))
    wire [31:0] b_for_add = (op_lat == OP_SUB) ? {~b_lat[31], b_lat[30:0]} : b_lat;

    // Submodule outputs
    wire [31:0] add_result, mul_result, div_result;
    wire add_done, mul_done, div_done;
    wire add_overflow, add_underflow;
    wire mul_overflow, mul_underflow;
    wire div_overflow, div_underflow;

    fp_adder u_add (
        .clk(clk),
        .rst(rst),
        .operand_a(a_lat),
        .operand_b(b_for_add),
        .start(fire_add),
        .result(add_result),
        .done(add_done),
        .overflow(add_overflow),
        .underflow(add_underflow)
    );

    fp_multiplier u_mul (
        .clk(clk),
        .rst(rst),
        .operand_a(a_lat),
        .operand_b(b_lat),
        .start(fire_mul),
        .result(mul_result),
        .done(mul_done),
        .overflow(mul_overflow),
        .underflow(mul_underflow)
    );

    fp_divider u_div (
        .clk(clk),
        .rst(rst),
        .operand_a(a_lat),
        .operand_b(b_lat),
        .start(fire_div),
        .result(div_result),
        .done(div_done),
        .overflow(div_overflow),
        .underflow(div_underflow)
    );

    always @(posedge clk or posedge rst) begin
        if (rst) begin
            start_d    <= 1'b0;
            a_lat      <= 32'd0;
            b_lat      <= 32'd0;
            op_lat     <= 3'd0;
            launch     <= 1'b0;
            busy       <= 1'b0;

            result     <= 32'd0;
            done       <= 1'b0;
            overflow   <= 1'b0;
            underflow  <= 1'b0;
        end else begin
            start_d <= start;

            done <= 1'b0;

            if (launch) launch <= 1'b0;

            // Accept new command
            if (start_pulse && !busy) begin
                a_lat  <= operand_a;
                b_lat  <= operand_b;
                op_lat <= operation;

                overflow  <= 1'b0;
                underflow <= 1'b0;

                case (operation)
                    OP_ADD, OP_SUB, OP_MUL, OP_DIV: begin
                        busy   <= 1'b1;
                        launch <= 1'b1;   // start submodule NEXT cycle
                    end
                    default: begin
                        // unsupported op -> qNaN immediately
                        result    <= 32'h7FC00000;
                        overflow  <= 1'b0;
                        underflow <= 1'b0;
                        done      <= 1'b1;
                        busy      <= 1'b0;
                        launch    <= 1'b0;
                    end
                endcase
            end

            // Wait for selected unit
            if (busy) begin
                if (do_add && add_done) begin
                    result    <= add_result;
                    overflow  <= add_overflow;
                    underflow <= add_underflow;
                    done      <= 1'b1;
                    busy      <= 1'b0;

                end else if (do_mul && mul_done) begin
                    result    <= mul_result;
                    overflow  <= mul_overflow;
                    underflow <= mul_underflow;
                    done      <= 1'b1;
                    busy      <= 1'b0;

                end else if (do_div && div_done) begin
                    result    <= div_result;
                    overflow  <= div_overflow;
                    underflow <= div_underflow;
                    done      <= 1'b1;
                    busy      <= 1'b0;
                end
            end
        end
    end

endmodule
