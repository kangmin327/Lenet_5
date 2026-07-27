`timescale 1ns / 1ps

// =================================================================
// Module: PE_Column
// Function: 5 PEs connected vertically for one output channel.
// Update: 모든 데이터/부분합 포트 및 내부 와이어에 signed 추가, 포트 정렬
// =================================================================

module PE_Column #(
    parameter DATA_WIDTH = 8,
    parameter PSUM_WIDTH = 32
)(
    // ★ [수정] 포트 선언 열 맞춤 및 signed 키워드 추가
    input  wire                         clk,
    input  wire                         rst_n,
    input  wire                         weight_en, 
    
    // vld 와 last 입출력 (제어 신호이므로 signed 불필요)
    input  wire                         i_vld_top,
    input  wire                         i_last_top,
    output wire                         o_vld_bottom,
    output wire                         o_last_bottom,
    
    // Data Inputs (왼쪽에서 들어오는 입력 픽셀)
    input  wire signed [DATA_WIDTH-1:0] ifmap_in0, ifmap_in1, ifmap_in2, ifmap_in3, ifmap_in4,
    
    // Weight & Psum Inputs (맨 위에서 들어오는 데이터)
    input  wire signed [DATA_WIDTH-1:0] weight_in_top,
    input  wire signed [PSUM_WIDTH-1:0] psum_in_top,
    
    // Data Outputs (오른쪽으로 나가는 픽셀 및 아래로 떨어지는 부분합)
    output wire signed [DATA_WIDTH-1:0] ifmap_out0, ifmap_out1, ifmap_out2, ifmap_out3, ifmap_out4,
    output wire signed [PSUM_WIDTH-1:0] psum_out_bottom 
);

    // PE 사이를 연결하는 내부 배선(Wire)에도 signed 추가
    wire signed [PSUM_WIDTH-1:0] psum_connect [0:3];
    wire signed [DATA_WIDTH-1:0] w_connect    [0:3]; // 가중치를 밑으로 전달할 선
    
    // 제어 신호 배선 (signed 불필요)
    wire                         vld_connect  [0:3];
    wire                         last_connect [0:3];

    // =================================================================
    // PE Instances
    // =================================================================
    
    PE #(.DATA_WIDTH(DATA_WIDTH), .PSUM_WIDTH(PSUM_WIDTH)) pe0 (
        .clk(clk), .rst_n(rst_n), .weight_en(weight_en), .ifmap_in(ifmap_in0),
        .weight_in(weight_in_top), .weight_out(w_connect[0]),
        .psum_in(psum_in_top),     .ifmap_out(ifmap_out0),    .psum_out(psum_connect[0]),
        .i_vld(i_vld_top),         .i_last(i_last_top),       .o_vld(vld_connect[0]),     .o_last(last_connect[0])
    );

    PE #(.DATA_WIDTH(DATA_WIDTH), .PSUM_WIDTH(PSUM_WIDTH)) pe1 (
        .clk(clk), .rst_n(rst_n), .weight_en(weight_en), .ifmap_in(ifmap_in1),
        .weight_in(w_connect[0]),  .weight_out(w_connect[1]),
        .psum_in(psum_connect[0]), .ifmap_out(ifmap_out1),    .psum_out(psum_connect[1]),
        .i_vld(vld_connect[0]),    .i_last(last_connect[0]),  .o_vld(vld_connect[1]),     .o_last(last_connect[1])
    );

    PE #(.DATA_WIDTH(DATA_WIDTH), .PSUM_WIDTH(PSUM_WIDTH)) pe2 (
        .clk(clk), .rst_n(rst_n), .weight_en(weight_en), .ifmap_in(ifmap_in2),
        .weight_in(w_connect[1]),  .weight_out(w_connect[2]),
        .psum_in(psum_connect[1]), .ifmap_out(ifmap_out2),    .psum_out(psum_connect[2]),
        .i_vld(vld_connect[1]),    .i_last(last_connect[1]),  .o_vld(vld_connect[2]),     .o_last(last_connect[2])
    );

    PE #(.DATA_WIDTH(DATA_WIDTH), .PSUM_WIDTH(PSUM_WIDTH)) pe3 (
        .clk(clk), .rst_n(rst_n), .weight_en(weight_en), .ifmap_in(ifmap_in3),
        .weight_in(w_connect[2]),  .weight_out(w_connect[3]),
        .psum_in(psum_connect[2]), .ifmap_out(ifmap_out3),    .psum_out(psum_connect[3]),
        .i_vld(vld_connect[2]),    .i_last(last_connect[2]),  .o_vld(vld_connect[3]),     .o_last(last_connect[3])
    );

    PE #(.DATA_WIDTH(DATA_WIDTH), .PSUM_WIDTH(PSUM_WIDTH)) pe4 (
        .clk(clk), .rst_n(rst_n), .weight_en(weight_en), .ifmap_in(ifmap_in4),
        .weight_in(w_connect[3]),  .weight_out(), // 마지막 PE이므로 밑으로 전달 불필요
        .psum_in(psum_connect[3]), .ifmap_out(ifmap_out4),    .psum_out(psum_out_bottom),
        .i_vld(vld_connect[3]),    .i_last(last_connect[3]),  .o_vld(o_vld_bottom),       .o_last(o_last_bottom)
    );

endmodule