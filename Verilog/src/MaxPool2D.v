`timescale 1ns / 1ps

// =================================================================
// Module: MaxPool2D (Single Channel)
// Description: 2x2 Max Pooling with Stride 2 (Line Buffer 방식)
// Update: Conv1(28x28)과 Conv2(10x10)를 모두 지원하도록 map_width 동적 입력 추가
// =================================================================
module MaxPool2D #(
    parameter DATA_WIDTH = 8
)(
    input  wire                         clk,
    input  wire                         rst_n,
    
    // ★ 추가된 포트: 레이어에 따라 28 또는 10이 들어옴
    input  wire [5:0]                   map_width, 
    
    input  wire                         i_vld,     // 데이터 유효 꼬리표
    input  wire signed [DATA_WIDTH-1:0] data_in,   // Post_Processor에서 나온 INT8 데이터
    
    output reg                          o_vld,     // 2x2 풀링 완료 꼬리표
    output reg  signed [DATA_WIDTH-1:0] data_out
);
    // 1. 유효 데이터(i_vld)가 들어올 때만 움직이는 2D 좌표 카운터
    reg [4:0] col_cnt; // 0 ~ 27
    reg [4:0] row_cnt; // 0 ~ 27
    
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            col_cnt <= 0;
            row_cnt <= 0;
        end else if (i_vld) begin
            // 하드코딩된 MAP_WIDTH 대신 외부에서 들어오는 map_width 사용
            if (col_cnt == map_width - 1'b1) begin
                col_cnt <= 0;
                if (row_cnt == map_width - 1'b1) row_cnt <= 0;
                else                             row_cnt <= row_cnt + 1'b1;
            end else begin
                col_cnt <= col_cnt + 1'b1;
            end
        end
    end

    // 2. 2x2 연산을 위한 임시 저장소
    reg signed [DATA_WIDTH-1:0] reg_x; // 가로(열) 비교를 위한 1픽셀 보관소
    
    // 라인 버퍼는 제일 긴 Conv1(28/2 = 14)을 수용할 수 있게 [0:13] 고정 크기로 잡습니다.
    reg signed [DATA_WIDTH-1:0] line_buf [0:13]; 
    
    wire is_col_odd = col_cnt[0]; // 현재 들어온 값이 두 번째 열(1, 3, 5...)인지
    wire is_row_odd = row_cnt[0]; // 현재 들어온 값이 두 번째 행(1, 3, 5...)인지
    
    // 현재 들어온 값(data_in)과 방금 전 값(reg_x) 중 더 큰 값 -> '가로 방향 Max'
    wire signed [DATA_WIDTH-1:0] max_horizontal = (data_in > reg_x) ? data_in : reg_x;

    // 3. Max Pooling 핵심 로직
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            o_vld    <= 1'b0;
            data_out <= {DATA_WIDTH{1'b0}};
            reg_x    <= {DATA_WIDTH{1'b0}};
        end else begin
            o_vld <= 1'b0; // 출력은 기본적으로 0으로 닫아둠
            
            if (i_vld) begin
                if (!is_col_odd) begin
                    // [첫 번째 열] 픽셀을 임시 레지스터에 저장만 함
                    reg_x <= data_in;
                end else begin
                    // [두 번째 열] 가로 방향 2개의 픽셀 중 큰 값을 구함 (max_horizontal)
                    
                    if (!is_row_odd) begin
                        // [첫 번째 줄] 윗줄이므로, 가로 Max값을 일단 라인 버퍼에 대피시킴
                        line_buf[col_cnt[4:1]] <= max_horizontal;
                    end else begin
                        // [두 번째 줄] 아랫줄이므로, 라인 버퍼에 대피했던 윗줄 Max값과 최종 비교! -> 2x2 풀링 완성
                        o_vld <= 1'b1;
                        if (max_horizontal > line_buf[col_cnt[4:1]]) begin
                            data_out <= max_horizontal;
                        end else begin
                            data_out <= line_buf[col_cnt[4:1]];
                        end
                    end
                end
            end
        end
    end

endmodule