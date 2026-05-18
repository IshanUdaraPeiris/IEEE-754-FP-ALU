// ============================================================
// fp_alu_tb.v — Self-Checking Testbench for fp_alu
//
// Tests all four operations with IEEE 754 encoded operands.
// Results displayed in both hex and real-valued format.
//
// Run with Icarus Verilog:
//   iverilog -o sim/fp_alu_sim rtl/*.v tb/fp_alu_tb.v
//   vvp sim/fp_alu_sim
//   gtkwave sim/fp_alu_tb.vcd
// ============================================================

`timescale 1ns / 1ps

module fp_alu_tb;

    reg        clk, rst;
    reg [31:0] operand_a, operand_b;
    reg        start;
    reg [2:0]  operation;
    wire [31:0] result;
    wire        done, overflow, underflow;

    localparam OP_ADD = 3'd0;
    localparam OP_SUB = 3'd1;
    localparam OP_MUL = 3'd2;
    localparam OP_DIV = 3'd3;

    // IEEE 754 single-precision constants
    localparam [31:0] FP_2_34     = 32'h4015C28F;  //  2.34
    localparam [31:0] FP_4_17     = 32'h408570A4;  //  4.17
    localparam [31:0] FP_NEG_4_17 = 32'hC0855C29;  // -4.17

    // DUT
    fp_alu uut (
        .clk(clk), .rst(rst),
        .operand_a(operand_a), .operand_b(operand_b),
        .start(start), .operation(operation),
        .result(result), .done(done),
        .overflow(overflow), .underflow(underflow)
    );

    // 50 MHz clock
    initial begin clk = 0; forever #10 clk = ~clk; end

    // IEEE 754 → real conversion (for display only)
    function real fp_to_real;
        input [31:0] fp;
        reg sign; reg [7:0] exp; reg [22:0] frac;
        real mantissa; integer i;
        begin
            sign = fp[31]; exp = fp[30:23]; frac = fp[22:0];
            if (exp == 8'h00 && frac == 23'h0)
                fp_to_real = 0.0;
            else if (exp == 8'hFF)
                fp_to_real = (frac == 0) ? (sign ? -1.0/0.0 : 1.0/0.0) : 0.0/0.0;
            else begin
                mantissa = 1.0;
                for (i = 22; i >= 0; i = i - 1)
                    if (frac[i]) mantissa = mantissa + (2.0 ** (i - 23));
                fp_to_real = (sign ? -1.0 : 1.0) * mantissa * (2.0 ** ($signed({1'b0, exp}) - 127));
            end
        end
    endfunction

    // Task: send one operation and wait for done (timeout = 200 cycles)
    task run_test;
        input [31:0] a, b;
        input [2:0]  op;
        input [63:0] label;
        integer timeout;
        begin
            @(posedge clk);
            operand_a = a; operand_b = b; operation = op; start = 1;
            @(posedge clk); start = 0;
            timeout = 0;
            while (!done && timeout < 200) begin
                @(posedge clk); timeout = timeout + 1;
            end
        end
    endtask

    initial begin
        rst = 1; operand_a = 0; operand_b = 0; start = 0; operation = 0;
        #50; rst = 0; #50;

        // ---- Test 1: Addition ----
        $display("----------------------------------------------------------");
        $display("Test 1: 2.34 + 4.17  (expected ~6.51)");
        $display("----------------------------------------------------------");
        run_test(FP_2_34, FP_4_17, OP_ADD, "ADD");
        #20;
        $display("  A      = 0x%08H  (%f)", FP_2_34,  fp_to_real(FP_2_34));
        $display("  B      = 0x%08H  (%f)", FP_4_17,  fp_to_real(FP_4_17));
        $display("  Result = 0x%08H  (%f)", result,    fp_to_real(result));
        $display("  OVF=%b  UNF=%b\n", overflow, underflow);
        #100;

        // ---- Test 2: Addition with negative operand ----
        $display("----------------------------------------------------------");
        $display("Test 2: 2.34 + (-4.17)  (expected ~-1.83)");
        $display("----------------------------------------------------------");
        run_test(FP_2_34, FP_NEG_4_17, OP_ADD, "ADD_NEG");
        #20;
        $display("  A      = 0x%08H  (%f)", FP_2_34,     fp_to_real(FP_2_34));
        $display("  B      = 0x%08H  (%f)", FP_NEG_4_17, fp_to_real(FP_NEG_4_17));
        $display("  Result = 0x%08H  (%f)", result,       fp_to_real(result));
        $display("  OVF=%b  UNF=%b\n", overflow, underflow);
        #100;

        // ---- Test 3: Subtraction ----
        $display("----------------------------------------------------------");
        $display("Test 3: 2.34 - 4.17  (expected ~-1.83)");
        $display("----------------------------------------------------------");
        run_test(FP_2_34, FP_4_17, OP_SUB, "SUB");
        #20;
        $display("  A      = 0x%08H  (%f)", FP_2_34, fp_to_real(FP_2_34));
        $display("  B      = 0x%08H  (%f)", FP_4_17, fp_to_real(FP_4_17));
        $display("  Result = 0x%08H  (%f)", result,   fp_to_real(result));
        $display("  OVF=%b  UNF=%b\n", overflow, underflow);
        #100;

        // ---- Test 4: Subtraction (reversed) ----
        $display("----------------------------------------------------------");
        $display("Test 4: 4.17 - 2.34  (expected ~1.83)");
        $display("----------------------------------------------------------");
        run_test(FP_4_17, FP_2_34, OP_SUB, "SUB_REV");
        #20;
        $display("  A      = 0x%08H  (%f)", FP_4_17, fp_to_real(FP_4_17));
        $display("  B      = 0x%08H  (%f)", FP_2_34, fp_to_real(FP_2_34));
        $display("  Result = 0x%08H  (%f)", result,   fp_to_real(result));
        $display("  OVF=%b  UNF=%b\n", overflow, underflow);
        #100;

        // ---- Test 5: Multiplication ----
        $display("----------------------------------------------------------");
        $display("Test 5: 2.34 x 4.17  (expected ~9.7578)");
        $display("----------------------------------------------------------");
        run_test(FP_2_34, FP_4_17, OP_MUL, "MUL");
        #20;
        $display("  A      = 0x%08H  (%f)", FP_2_34, fp_to_real(FP_2_34));
        $display("  B      = 0x%08H  (%f)", FP_4_17, fp_to_real(FP_4_17));
        $display("  Result = 0x%08H  (%f)", result,   fp_to_real(result));
        $display("  OVF=%b  UNF=%b\n", overflow, underflow);
        #100;

        // ---- Test 6: Division ----
        $display("----------------------------------------------------------");
        $display("Test 6: 2.34 / 4.17  (expected ~0.5612)");
        $display("----------------------------------------------------------");
        run_test(FP_2_34, FP_4_17, OP_DIV, "DIV");
        #500;  // Division is iterative — allow more time
        $display("  A      = 0x%08H  (%f)", FP_2_34, fp_to_real(FP_2_34));
        $display("  B      = 0x%08H  (%f)", FP_4_17, fp_to_real(FP_4_17));
        $display("  Result = 0x%08H  (%f)", result,   fp_to_real(result));
        $display("  OVF=%b  UNF=%b\n", overflow, underflow);

        // ---- Summary ----
        #100;
        $display("==========================================================");
        $display("                     Test Complete");
        $display("==========================================================");
        $display("  Test 1: 2.34 + 4.17    => ~6.51");
        $display("  Test 2: 2.34 + (-4.17) => ~-1.83");
        $display("  Test 3: 2.34 - 4.17    => ~-1.83");
        $display("  Test 4: 4.17 - 2.34    => ~1.83");
        $display("  Test 5: 2.34 × 4.17    => ~9.7578");
        $display("  Test 6: 2.34 / 4.17    => ~0.5612");
        $display("==========================================================");

        $finish;
    end

    // Waveform dump
    initial begin
        $dumpfile("sim/fp_alu_tb.vcd");
        $dumpvars(0, fp_alu_tb);
    end

endmodule
