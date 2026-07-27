`timescale 1ns / 1ps

// =================================================================
// Module: tb_Post_Processor
// Description: 4-Stage Pipelined Post_Processor 검증 테스트벤치
// =================================================================

module tb_Post_Processor;

    // 입력 제어 신호
    reg                 clk;
    reg                 rst_n;
    reg                 i_vld;
    reg                 i_last;
    
    // 데이터 입력
    reg  signed [31:0]  psum_in;
    reg  signed [31:0]  bias_in;
    reg  signed [31:0]  m_scale;
    reg  signed [31:0]  round_offset;
    
    // 출력 신호
    wire                o_vld;
    wire                o_last;
    wire signed [7:0]   out_int8;

    // UUT 인스턴스
    Post_Processor uut (
        .clk         (clk),
        .rst_n       (rst_n),
        .i_vld       (i_vld),
        .i_last      (i_last),
        .o_vld       (o_vld),
        .o_last      (o_last),
        .psum_in     (psum_in),
        .bias_in     (bias_in),
        .m_scale     (m_scale),
        .round_offset(round_offset),
        .out_int8    (out_int8)
    );

    // 10ns 클럭 생성
    always #5 clk = ~clk;

    initial begin
        // 1. 초기화
        clk = 0; rst_n = 0;
        i_vld = 0; i_last = 0; psum_in = 0;
        
        // C언어의 재양자화 로직(Scale)을 모방하기 위한 쉬운 테스트 상수 설정
        // m_scale = 32768 (2^15)로 설정하면 15비트 우측 시프트와 상쇄되어 결과적으로 곱하기 1.0이 됨
        bias_in      = 32'sd10;    
        m_scale      = 32'sd32768; // Q15 포맷에서의 1.0
        round_offset = 32'sd16384; // Q15 포맷에서의 0.5 (반올림용)

        // 리셋 해제 (안전 지대)
        repeat(2) @(posedge clk); #1; 
        rst_n = 1;
        repeat(2) @(posedge clk); #1; 

        $display("=================================================");
        $display("[START] Pipelined Post-Processor Test (4-Cycle Latency)");
        $display("=================================================");

        // -------------------------------------------------------------
        // [클럭 1] 첫 번째 데이터 주입 (정상 양수 케이스)
        // -------------------------------------------------------------
        i_vld = 1; 
        psum_in = 32'sd5; 
        // 예상 연산: 5 + 10(Bias) = 15 -> ReLU(15) -> Requantize(15) -> 최종 15
        @(posedge clk); #1;

        // -------------------------------------------------------------
        // [클럭 2] 두 번째 데이터 주입 (ReLU 음수 차단 케이스)
        // -------------------------------------------------------------
        i_vld = 1; 
        psum_in = -32'sd20; 
        // 예상 연산: -20 + 10(Bias) = -10 -> ReLU(0) -> Requantize(0) -> 최종 0
        @(posedge clk); #1;

        // -------------------------------------------------------------
        // [클럭 3] 세 번째 데이터 주입 (INT8 오버플로우 클리핑 케이스)
        // -------------------------------------------------------------
        i_vld = 1; 
        i_last = 1; // 마지막 데이터임을 표시
        psum_in = 32'sd200; 
        // 예상 연산: 200 + 10(Bias) = 210 -> ReLU(210) -> INT8 최대값(127) 초과 -> 최종 127
        @(posedge clk); #1;

        // -------------------------------------------------------------
        // [클럭 4] 주입 종료 (이제 4클럭 전인 [클럭 1]의 결과가 나올 때를 기다림)
        // -------------------------------------------------------------
        i_vld = 0; i_last = 0; psum_in = 32'sd0;
        @(posedge clk); #1;

        // =============================================================
        // 결과 모니터링 (클럭 5, 6, 7에서 순차적으로 결과 출력)
        // =============================================================
        
        // [클럭 5] 첫 번째 결과 도착 확인
        if (o_vld == 1 && out_int8 == 8'sd15) 
            $display("[%0t] [PASS] Case 1 (Normal)  : Expected 15, Got %0d", $time, out_int8);
        else 
            $display("[%0t] [FAIL] Case 1 (Normal)  : Expected 15, Got %0d", $time, out_int8);
        @(posedge clk); #1;

        // [클럭 6] 두 번째 결과 도착 확인
        if (o_vld == 1 && out_int8 == 8'sd0) 
            $display("[%0t] [PASS] Case 2 (ReLU 0)  : Expected 0, Got %0d", $time, out_int8);
        else 
            $display("[%0t] [FAIL] Case 2 (ReLU 0)  : Expected 0, Got %0d", $time, out_int8);
        @(posedge clk); #1;

        // [클럭 7] 세 번째 결과 도착 확인 (o_last 확인 포함)
        if (o_vld == 1 && o_last == 1 && out_int8 == 8'sd127) 
            $display("[%0t] [PASS] Case 3 (Clipping): Expected 127, Got %0d (Last=%b)", $time, out_int8, o_last);
        else 
            $display("[%0t] [FAIL] Case 3 (Clipping): Expected 127, Got %0d", $time, out_int8);
        @(posedge clk); #1;

        // [클럭 8] 꼬리표(Valid)가 잘 꺼지는지 확인
        if (o_vld == 0) $display("[%0t] [PASS] VLD signal successfully turned OFF.", $time);
        else            $display("[%0t] [FAIL] VLD signal is still ON!", $time);

        #50;
        $finish;
    end
endmodule