`timescale 1ns / 1ps

// =================================================================
// Module: FC_Lane_6x
// Description: Fully Connected Layer Output Stationary MAC Array
// Update: Clear 신호 우선순위 및 누적 타이밍 완벽 분리
// =================================================================

module FC_Lane_6x #(
    parameter DATA_WIDTH = 8,
    parameter PSUM_WIDTH = 32
)(
    input  wire                         clk,
    input  wire                         rst_n,
    
    input  wire                         mac_en,   
    input  wire                         mac_clear, 
    
    input  wire signed [DATA_WIDTH-1:0] ifmap_in,
    
    input  wire signed [DATA_WIDTH-1:0] weight_c0,
    input  wire signed [DATA_WIDTH-1:0] weight_c1,
    input  wire signed [DATA_WIDTH-1:0] weight_c2,
    input  wire signed [DATA_WIDTH-1:0] weight_c3,
    input  wire signed [DATA_WIDTH-1:0] weight_c4,
    input  wire signed [DATA_WIDTH-1:0] weight_c5,

    output reg  signed [PSUM_WIDTH-1:0] psum_out_c0,
    output reg  signed [PSUM_WIDTH-1:0] psum_out_c1,
    output reg  signed [PSUM_WIDTH-1:0] psum_out_c2,
    output reg  signed [PSUM_WIDTH-1:0] psum_out_c3,
    output reg  signed [PSUM_WIDTH-1:0] psum_out_c4,
    output reg  signed [PSUM_WIDTH-1:0] psum_out_c5
);

    wire signed [15:0] mult_c0 = ifmap_in * weight_c0;
    wire signed [15:0] mult_c1 = ifmap_in * weight_c1;
    wire signed [15:0] mult_c2 = ifmap_in * weight_c2;
    wire signed [15:0] mult_c3 = ifmap_in * weight_c3;
    wire signed [15:0] mult_c4 = ifmap_in * weight_c4;
    wire signed [15:0] mult_c5 = ifmap_in * weight_c5;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            psum_out_c0 <= {PSUM_WIDTH{1'b0}};
            psum_out_c1 <= {PSUM_WIDTH{1'b0}};
            psum_out_c2 <= {PSUM_WIDTH{1'b0}};
            psum_out_c3 <= {PSUM_WIDTH{1'b0}};
            psum_out_c4 <= {PSUM_WIDTH{1'b0}};
            psum_out_c5 <= {PSUM_WIDTH{1'b0}};
        end else if (mac_clear) begin
            // Clear 신호가 오면 무조건 0으로 깨끗하게 비웁니다.
            psum_out_c0 <= {PSUM_WIDTH{1'b0}};
            psum_out_c1 <= {PSUM_WIDTH{1'b0}};
            psum_out_c2 <= {PSUM_WIDTH{1'b0}};
            psum_out_c3 <= {PSUM_WIDTH{1'b0}};
            psum_out_c4 <= {PSUM_WIDTH{1'b0}};
            psum_out_c5 <= {PSUM_WIDTH{1'b0}};
        end else if (mac_en) begin
            // 0인 상태부터 새로운 뉴런의 곱셈결과를 누적합니다.
            psum_out_c0 <= psum_out_c0 + mult_c0;
            psum_out_c1 <= psum_out_c1 + mult_c1;
            psum_out_c2 <= psum_out_c2 + mult_c2;
            psum_out_c3 <= psum_out_c3 + mult_c3;
            psum_out_c4 <= psum_out_c4 + mult_c4;
            psum_out_c5 <= psum_out_c5 + mult_c5;
        end
    end

endmodule