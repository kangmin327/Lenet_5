`timescale 1ns / 1ps

// =================================================================
// Module: Bias_Addition (Pipelined: 1-Cycle Latency)
// =================================================================
module Bias_Addition #(
    parameter WIDTH = 32
)(
    input  wire                   clk,
    input  wire                   rst_n,
    input  wire signed [WIDTH-1:0] psum_in,
    input  wire signed [WIDTH-1:0] bias_in,
    output reg  signed [WIDTH-1:0] biased_out
);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            biased_out <= {WIDTH{1'b0}};
        end else begin
            // 32비트 덧셈을 수행하고 D-FF에 저장
            biased_out <= psum_in + bias_in;
        end
    end

endmodule