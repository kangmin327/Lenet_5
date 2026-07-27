`timescale 1ns / 1ps

// =================================================================
// Project: CNN Accelerator for LeNet-5
// Module: Processing Element (PE) for Weight Stationary Dataflow
// Target: Fixed-point 8-bit (Data) / 32-bit (Psum)
// =================================================================

module PE #(
    parameter DATA_WIDTH = 8,
    parameter PSUM_WIDTH = 32
)(
    // ★ [수정] 포트 선언 열 맞춤 정렬 및 signed 키워드 일괄 추가
    input  wire                         clk,
    input  wire                         rst_n,
    input  wire                         weight_en,  // 1: 흐름, 0: 고정(Stationary)
    
    input  wire                         i_vld,     
    input  wire                         i_last,
    output reg                          o_vld,     
    output reg                          o_last,
    
    // Data Inputs (signed 추가)
    input  wire signed [DATA_WIDTH-1:0] ifmap_in,   // 위 또는 왼쪽에서 오는 입력 픽셀
    input  wire signed [DATA_WIDTH-1:0] weight_in,  // 가중치 로드용 데이터
    input  wire signed [PSUM_WIDTH-1:0] psum_in,    // 위쪽 PE에서 내려오는 부분합
    
    // Data Outputs (signed 추가)
    output wire signed [DATA_WIDTH-1:0] weight_out, // 아래쪽 PE로 가중치 전달
    output reg  signed [DATA_WIDTH-1:0] ifmap_out,  // 다음 PE로 전달할 입력 픽셀
    output reg  signed [PSUM_WIDTH-1:0] psum_out    // 아래쪽 PE로 전달할 누적된 부분합
);

    // ★ [수정] 내부 가중치 레지스터도 음수를 담기 위해 signed로 변경
    reg signed [DATA_WIDTH-1:0] weight_reg;
    assign weight_out = weight_reg;

    // 1. 가중치 저장 로직
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            weight_reg <= {DATA_WIDTH{1'b0}};
        end else if (weight_en) begin
            weight_reg <= weight_in;
        end
    end

    // 2. 입력 데이터 전달 (Systolic Array를 위한 1클럭 지연)
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ifmap_out <= {DATA_WIDTH{1'b0}};
        end else begin
            ifmap_out <= ifmap_in;
        end
    end

    // 3. 곱셈 및 부분합 누적 (MAC: Multiply-Accumulate)
    // ★ [수정] signed 처리가 완료되었으므로, Verilog가 알아서 부호 있는 곱셈을 수행합니다.
    wire signed [PSUM_WIDTH-1:0] mult_res = ifmap_in * weight_reg;
    wire signed [PSUM_WIDTH-1:0] add_res  = psum_in + mult_res;

    // 4. 누적값 전달 (1클럭 지연)
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            psum_out <= {PSUM_WIDTH{1'b0}};
        end else begin
            psum_out <= add_res;
        end
    end

    // 5. Valid 및 Last 꼬리표 파이프라인
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            o_vld  <= 1'b0;
            o_last <= 1'b0;
        end else begin
            o_vld  <= i_vld;
            o_last <= i_last;
        end
    end

endmodule