`timescale 1ns / 1ps

// =================================================================
// Module: PE_Array_5x6
// Update: 6개의 Column이 완벽하게 동시에 동작하도록 Full-Broadcast 적용
//         (가로 방향 쉬프트 딜레이 완전 제거)
// =================================================================

module PE_Array_5x6 #(
    parameter DATA_WIDTH = 8,
    parameter PSUM_WIDTH = 32
)(
    input  wire                         clk,
    input  wire                         rst_n,
    input  wire                         calc_valid,
    input  wire                         weight_en,
    
    // Control Signals (모든 채널 동일하게 동시 인가됨)
    input  wire [5:0]                   i_vld_top, 
    input  wire [5:0]                   i_last_top, 
    output wire [5:0]                   o_vld_bottom,
    output wire [5:0]                   o_last_bottom,
    
    // Raw Input Feature Maps (Broadcasted from Top)
    input  wire signed [DATA_WIDTH-1:0] ifmap_raw0, ifmap_raw1, ifmap_raw2, ifmap_raw3, ifmap_raw4,
    
    // 6-Channel Weights
    input  wire signed [DATA_WIDTH-1:0] weight_c0, weight_c1, weight_c2, weight_c3, weight_c4, weight_c5,

    // Psum inputs from Top
    input  wire signed [PSUM_WIDTH-1:0] psum_in_top_c0, psum_in_top_c1, psum_in_top_c2, psum_in_top_c3, psum_in_top_c4, psum_in_top_c5,

    // Final Psum outputs to Bottom
    output wire signed [PSUM_WIDTH-1:0] psum_out_c0, psum_out_c1, psum_out_c2, psum_out_c3, psum_out_c4, psum_out_c5
);

    // =================================================================
    // ★ [핵심] 6개의 PE Column 모두 ifmap_raw를 다이렉트로 받습니다.
    // 서로 간의 ifmap_out 지연 연결을 끊어 완벽한 동시 연산을 보장합니다.
    // =================================================================
    
    PE_Column #(DATA_WIDTH, PSUM_WIDTH) u_col0 (
        .clk(clk), .rst_n(rst_n), .weight_en(weight_en),
        .i_vld_top(i_vld_top[0]), .i_last_top(i_last_top[0]), .o_vld_bottom(o_vld_bottom[0]), .o_last_bottom(o_last_bottom[0]), 
        .ifmap_in0(ifmap_raw0), .ifmap_in1(ifmap_raw1), .ifmap_in2(ifmap_raw2), .ifmap_in3(ifmap_raw3), .ifmap_in4(ifmap_raw4),
        .weight_in_top(weight_c0), .psum_in_top(psum_in_top_c0),
        .ifmap_out0(), .ifmap_out1(), .ifmap_out2(), .ifmap_out3(), .ifmap_out4(), // 사용 안함
        .psum_out_bottom(psum_out_c0)
    );

    PE_Column #(DATA_WIDTH, PSUM_WIDTH) u_col1 (
        .clk(clk), .rst_n(rst_n), .weight_en(weight_en),
        .i_vld_top(i_vld_top[1]), .i_last_top(i_last_top[1]), .o_vld_bottom(o_vld_bottom[1]), .o_last_bottom(o_last_bottom[1]), 
        .ifmap_in0(ifmap_raw0), .ifmap_in1(ifmap_raw1), .ifmap_in2(ifmap_raw2), .ifmap_in3(ifmap_raw3), .ifmap_in4(ifmap_raw4),
        .weight_in_top(weight_c1), .psum_in_top(psum_in_top_c1),
        .ifmap_out0(), .ifmap_out1(), .ifmap_out2(), .ifmap_out3(), .ifmap_out4(),
        .psum_out_bottom(psum_out_c1)
    );

    PE_Column #(DATA_WIDTH, PSUM_WIDTH) u_col2 (
        .clk(clk), .rst_n(rst_n), .weight_en(weight_en),
        .i_vld_top(i_vld_top[2]), .i_last_top(i_last_top[2]), .o_vld_bottom(o_vld_bottom[2]), .o_last_bottom(o_last_bottom[2]), 
        .ifmap_in0(ifmap_raw0), .ifmap_in1(ifmap_raw1), .ifmap_in2(ifmap_raw2), .ifmap_in3(ifmap_raw3), .ifmap_in4(ifmap_raw4),
        .weight_in_top(weight_c2), .psum_in_top(psum_in_top_c2),
        .ifmap_out0(), .ifmap_out1(), .ifmap_out2(), .ifmap_out3(), .ifmap_out4(),
        .psum_out_bottom(psum_out_c2)
    );

    PE_Column #(DATA_WIDTH, PSUM_WIDTH) u_col3 (
        .clk(clk), .rst_n(rst_n), .weight_en(weight_en),
        .i_vld_top(i_vld_top[3]), .i_last_top(i_last_top[3]), .o_vld_bottom(o_vld_bottom[3]), .o_last_bottom(o_last_bottom[3]), 
        .ifmap_in0(ifmap_raw0), .ifmap_in1(ifmap_raw1), .ifmap_in2(ifmap_raw2), .ifmap_in3(ifmap_raw3), .ifmap_in4(ifmap_raw4),
        .weight_in_top(weight_c3), .psum_in_top(psum_in_top_c3),
        .ifmap_out0(), .ifmap_out1(), .ifmap_out2(), .ifmap_out3(), .ifmap_out4(),
        .psum_out_bottom(psum_out_c3)
    );

    PE_Column #(DATA_WIDTH, PSUM_WIDTH) u_col4 (
        .clk(clk), .rst_n(rst_n), .weight_en(weight_en),
        .i_vld_top(i_vld_top[4]), .i_last_top(i_last_top[4]), .o_vld_bottom(o_vld_bottom[4]), .o_last_bottom(o_last_bottom[4]), 
        .ifmap_in0(ifmap_raw0), .ifmap_in1(ifmap_raw1), .ifmap_in2(ifmap_raw2), .ifmap_in3(ifmap_raw3), .ifmap_in4(ifmap_raw4),
        .weight_in_top(weight_c4), .psum_in_top(psum_in_top_c4),
        .ifmap_out0(), .ifmap_out1(), .ifmap_out2(), .ifmap_out3(), .ifmap_out4(),
        .psum_out_bottom(psum_out_c4)
    );

    PE_Column #(DATA_WIDTH, PSUM_WIDTH) u_col5 (
        .clk(clk), .rst_n(rst_n), .weight_en(weight_en),
        .i_vld_top(i_vld_top[5]), .i_last_top(i_last_top[5]), .o_vld_bottom(o_vld_bottom[5]), .o_last_bottom(o_last_bottom[5]), 
        .ifmap_in0(ifmap_raw0), .ifmap_in1(ifmap_raw1), .ifmap_in2(ifmap_raw2), .ifmap_in3(ifmap_raw3), .ifmap_in4(ifmap_raw4),
        .weight_in_top(weight_c5), .psum_in_top(psum_in_top_c5),
        .ifmap_out0(), .ifmap_out1(), .ifmap_out2(), .ifmap_out3(), .ifmap_out4(), 
        .psum_out_bottom(psum_out_c5)
    );

endmodule