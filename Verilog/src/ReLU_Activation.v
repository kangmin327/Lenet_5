`timescale 1ns / 1ps

// =================================================================
// Module: ReLU_Activation (Pipelined: 1-Cycle Latency)
// =================================================================
module ReLU_Activation #(
    parameter WIDTH = 32
)(
    input  wire                   clk,
    input  wire                   rst_n,
    input  wire signed [WIDTH-1:0] data_in,
    output reg  signed [WIDTH-1:0] data_out
);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            data_out <= {WIDTH{1'b0}};
        end else begin
            // 조건문 판별 후 D-FF에 저장
            if (data_in > 0) data_out <= data_in;
            else             data_out <= {WIDTH{1'b0}};
        end
    end

endmodule