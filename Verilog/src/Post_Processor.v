`timescale 1ns / 1ps

// =================================================================
// Module: Post_Processor (Top Wrapper)
// Total Latency: 4 Cycles (Bias 1 + ReLU 1 + Req 2)
// =================================================================
module Post_Processor (
    input  wire                   clk,
    input  wire                   rst_n,
    
    // 제어 신호 (데이터와 함께 이동하는 꼬리표)
    input  wire                   i_vld,
    input  wire                   i_last,
    output wire                   o_vld,
    output wire                   o_last,
    
    // 입력 데이터부
    input  wire signed [31:0]     psum_in,        
    input  wire signed [31:0]     bias_in,        
    
    // 양자화 파라미터 
    input  wire signed [31:0]     m_scale,        
    input  wire signed [31:0]     round_offset,   
    
    // 최종 출력부
    output wire signed [7:0]      out_int8        
);

    // 데이터 파이프라인 내부 연결선
    wire signed [31:0] biased_psum;
    wire signed [31:0] relu_psum;
    
    // =============================================================
    // 제어 신호 파이프라인 동기화 (총 4클럭 딜레이)
    // =============================================================
    reg [3:0] vld_shift;
    reg [3:0] last_shift;
    
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            vld_shift  <= 4'b0;
            last_shift <= 4'b0;
        end else begin
            vld_shift  <= {vld_shift[2:0], i_vld};
            last_shift <= {last_shift[2:0], i_last};
        end
    end
    
    // 파이프라인을 다 빠져나온 최상위 비트(3번 인덱스)를 출력
    assign o_vld  = vld_shift[3];
    assign o_last = last_shift[3];

    // =============================================================
    // 서브 모듈 인스턴스화
    // =============================================================
    
    // 1. Bias Addition (1 Clock)
    Bias_Addition #(.WIDTH(32)) u_bias (
        .clk        (clk),
        .rst_n      (rst_n),
        .psum_in    (psum_in),
        .bias_in    (bias_in),
        .biased_out (biased_psum)
    );
    
    // 2. ReLU Activation (1 Clock)
    ReLU_Activation #(.WIDTH(32)) u_relu (
        .clk        (clk),
        .rst_n      (rst_n),
        .data_in    (biased_psum),
        .data_out   (relu_psum)
    );
    
    // 3. Requantization (2 Clocks)
    Requantization #(.SHIFT(15)) u_req (
        .clk          (clk),
        .rst_n        (rst_n),
        .data_in      (relu_psum),
        .m_scale      (m_scale),
        .round_offset (round_offset),
        .data_out     (out_int8)
    );

endmodule