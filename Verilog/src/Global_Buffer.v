`timescale 1ns / 1ps

// =================================================================
// Module: Global_Buffer_1024
// Function: 레이어와 레이어 사이의 "중간 특징맵(intermediate feature map)" 저장소.
//
//   [역할] 한 레이어(Post_Processor/MaxPool 통과)의 출력을 저장했다가,
//          다음 레이어의 PE Array 입력(ifmap)으로 다시 먹여준다.
//          - Conv1 출력 -> GB 저장 -> Conv2 가 GB 읽어 연산 -> 다시 GB 저장 -> ...
//          - (첫 레이어 Conv1 은 예외: input BRAM 에서 원본 이미지를 읽음)
//          - 6뱅크(c0~c5) = 6채널 병렬 처리. int8(8bit) 값, 깊이 1024.
//
//   [BRAM/IP 통일]  ★ 질문자님 요구사항 ★
//          예전엔 (* ram_style="block" *) reg 배열로 BRAM을 "추론(infer)"했으나,
//          모든 메모리를 Vivado IP Catalog로 통일하기 위해, 6개 배열을
//          Block Memory Generator IP(module name = gbuf_bram)로 교체했다.
//          - gbuf_bram = Simple Dual Port RAM (Port A=쓰기 / Port B=읽기)
//          - Write Width=8 / Write Depth=1024 / 읽기 지연(latency)=1
//          - 읽기 지연 1은 기존 "out_cX <= mem[read_addr]" 동작과 동일하다.
//            (CNN_Accelerator_Top의 mux_ch_d 1클럭 보상이 이 지연 1을 전제로 함)
//
//   [연속추론] rst_n 에는 상위(CNN_Accelerator_Top)의 acc_rst_n 이 연결되어,
//          start 마다 write_ptr 가 0 으로 리셋된다 -> 2장째부터도 올바르게 동작.
//          (BRAM 셀 자체는 리셋 불필요: 각 위치는 쓰기 후 읽으므로 무해)
//
//   ※ 포트/동작은 이전 버전과 동일. 내부 메모리 구현만 IP로 교체함.
// =================================================================
module Global_Buffer_1024 (
    input  wire                          clk,
    input  wire                          rst_n,        // 상위에서 acc_rst_n 연결(start마다 리셋)
    input  wire [5:0]                    i_vld,        // 뱅크별 쓰기 유효
    input  wire signed [7:0]             in_c0,
    input  wire signed [7:0]             in_c1,
    input  wire signed [7:0]             in_c2,
    input  wire signed [7:0]             in_c3,
    input  wire signed [7:0]             in_c4,
    input  wire signed [7:0]             in_c5,
    input  wire [9:0]                    read_addr,
    // ★ [변경] 읽기 출력이 IP(BMG)의 doutb 배선이 되므로 reg -> wire 로 변경
    output wire signed [7:0]             out_c0,
    output wire signed [7:0]             out_c1,
    output wire signed [7:0]             out_c2,
    output wire signed [7:0]             out_c3,
    output wire signed [7:0]             out_c4,
    output wire signed [7:0]             out_c5
);

    // -------------------------------------------------------------
    // 쓰기 포인터: rst_n(=acc_rst_n) 으로 start 마다 0 리셋
    //   (기존과 동일: i_vld[0] 기준으로 6뱅크가 같은 주소에 동시 기록)
    // -------------------------------------------------------------
    reg [9:0] write_ptr;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) write_ptr <= 0;
        else if (i_vld[0]) write_ptr <= write_ptr + 1;
    end

    // -------------------------------------------------------------
    // 6개 뱅크 = Block Memory Generator IP (Simple Dual Port RAM)
    //   Port A(쓰기): wea=i_vld[c], addra=write_ptr, dina=in_cX
    //   Port B(읽기): addrb=read_addr, doutb=out_cX (읽기 지연 1)
    //   ※ ena/enb 핀은 IP에서 "Always Enabled"로 설정하여 존재하지 않음.
    //      (BMG 생성 시 Port A/B Enable = Always Enabled 로 체크)
    // -------------------------------------------------------------
    gbuf_bram u_mem_c0 (
        .clka(clk), .wea(i_vld[0]), .addra(write_ptr), .dina(in_c0),
        .clkb(clk), .addrb(read_addr), .doutb(out_c0)
    );
    gbuf_bram u_mem_c1 (
        .clka(clk), .wea(i_vld[1]), .addra(write_ptr), .dina(in_c1),
        .clkb(clk), .addrb(read_addr), .doutb(out_c1)
    );
    gbuf_bram u_mem_c2 (
        .clka(clk), .wea(i_vld[2]), .addra(write_ptr), .dina(in_c2),
        .clkb(clk), .addrb(read_addr), .doutb(out_c2)
    );
    gbuf_bram u_mem_c3 (
        .clka(clk), .wea(i_vld[3]), .addra(write_ptr), .dina(in_c3),
        .clkb(clk), .addrb(read_addr), .doutb(out_c3)
    );
    gbuf_bram u_mem_c4 (
        .clka(clk), .wea(i_vld[4]), .addra(write_ptr), .dina(in_c4),
        .clkb(clk), .addrb(read_addr), .doutb(out_c4)
    );
    gbuf_bram u_mem_c5 (
        .clka(clk), .wea(i_vld[5]), .addra(write_ptr), .dina(in_c5),
        .clkb(clk), .addrb(read_addr), .doutb(out_c5)
    );

endmodule
