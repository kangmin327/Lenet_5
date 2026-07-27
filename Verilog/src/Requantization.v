`timescale 1ns / 1ps

// =================================================================
// Module: Requantization (Pipelined: 2-Cycle Latency)
// =================================================================
module Requantization #(
    parameter SHIFT = 15
)(
    input  wire                   clk,
    input  wire                   rst_n,
    input  wire signed [31:0]     data_in,
    input  wire signed [31:0]     m_scale,       
    input  wire signed [31:0]     round_offset,  
    output reg  signed [7:0]      data_out
);

    // 내부 파이프라인 레지스터
    reg signed [31:0] scaled_mac;

    // -------------------------------------------------------------
    // [Stage 3] 32비트 정수 곱셈 (FPGA 내의 DSP Slice 활용)
    // -------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) scaled_mac <= 32'sd0;
        else        scaled_mac <= data_in * m_scale;
    end

    // -------------------------------------------------------------
    // [Stage 4] 반올림, 15비트 우측 시프트(>>>), 그리고 8비트 클리핑
    // -------------------------------------------------------------
    wire signed [31:0] q_temp = (scaled_mac + round_offset) >>> SHIFT;
    
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            data_out <= 8'sd0;
        end else begin
            if (q_temp > 127)       data_out <= 8'sd127;
            else if (q_temp < -128) data_out <= -8'sd128;
            else                    data_out <= q_temp[7:0];
        end
    end

endmodule