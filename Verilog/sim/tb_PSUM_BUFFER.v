`timescale 1ns / 1ps

// =================================================================
// Module: tb_PSUM_BUFFER
// Description: Testbench for PSUM_BUFFER (Temporal Accumulation)
// Target: Fixed-point 32-bit (Psum)
//
//  ★ [IP 버전 대응 수정]
//   새 PSUM_BUFFER 는 내부에 FIFO Generator IP(psum_fifo)를 쓰고, 리셋 직후
//   FIFO 동기리셋(srst)을 몇 클럭 유지하는 "리셋 스트레처"가 들어있다.
//   따라서 rst_n 을 올린 직후 곧바로 push 하면 첫 데이터가 리셋에 씹힌다.
//   -> 아래처럼 rst_n=1 이후 대기 클럭 수를 늘려 스트레처가 풀린 뒤 push 한다.
//
//  ※ 이 TB 를 돌리려면 Vivado 프로젝트에 psum_fifo IP 가 생성되어 있어야 하며,
//    Behavioral Simulation 을 돌리면 IP 시뮬 모델이 자동으로 함께 컴파일된다.
//    NOTE: $display logs must be English only.
// =================================================================

module tb_PSUM_BUFFER;

    parameter PSUM_WIDTH = 32;
    parameter FIFO_DEPTH = 1024;

    reg                          clk;
    reg                          rst_n;
    
    // Controller 모방 제어 신호
    reg  [5:0]                   pop_en;
    
    // PE Array 하단 모방 꼬리표 신호
    reg  [5:0]                   i_vld;
    reg  [5:0]                   i_last;
    
    // PE Array 하단에서 들어오는 가상 데이터 (Push)
    reg  signed [PSUM_WIDTH-1:0] psum_in_c0;
    reg  signed [PSUM_WIDTH-1:0] psum_in_c1;
    reg  signed [PSUM_WIDTH-1:0] psum_in_c2;
    reg  signed [PSUM_WIDTH-1:0] psum_in_c3;
    reg  signed [PSUM_WIDTH-1:0] psum_in_c4;
    reg  signed [PSUM_WIDTH-1:0] psum_in_c5;

    // PE Array 꼭대기로 다시 올려보낼 결과 데이터 (Pop)
    wire signed [PSUM_WIDTH-1:0] psum_out_c0;
    wire signed [PSUM_WIDTH-1:0] psum_out_c1;
    wire signed [PSUM_WIDTH-1:0] psum_out_c2;
    wire signed [PSUM_WIDTH-1:0] psum_out_c3;
    wire signed [PSUM_WIDTH-1:0] psum_out_c4;
    wire signed [PSUM_WIDTH-1:0] psum_out_c5;

    // UUT 인스턴스
    PSUM_BUFFER #(
        .PSUM_WIDTH(PSUM_WIDTH),
        .FIFO_DEPTH(FIFO_DEPTH)
    ) uut (
        .clk(clk), .rst_n(rst_n),
        .pop_en(pop_en), .i_vld(i_vld), .i_last(i_last),
        .psum_in_c0(psum_in_c0), .psum_in_c1(psum_in_c1), .psum_in_c2(psum_in_c2), 
        .psum_in_c3(psum_in_c3), .psum_in_c4(psum_in_c4), .psum_in_c5(psum_in_c5),
        .psum_out_c0(psum_out_c0), .psum_out_c1(psum_out_c1), .psum_out_c2(psum_out_c2), 
        .psum_out_c3(psum_out_c3), .psum_out_c4(psum_out_c4), .psum_out_c5(psum_out_c5)
    );

    always #5 clk = ~clk;

    initial begin
        clk = 0; rst_n = 0;
        pop_en = 6'b0; i_vld = 6'b0; i_last = 6'b0;
        psum_in_c0 = 0; psum_in_c1 = 0; psum_in_c2 = 0; 
        psum_in_c3 = 0; psum_in_c4 = 0; psum_in_c5 = 0;

        // 리셋 구간 (넉넉히 유지)
        repeat(4) @(posedge clk);
        #1; 
        rst_n = 1;
        
        // ★ [수정] rst_n=1 이후 리셋 스트레처(약 3클럭)가 풀릴 때까지 넉넉히 대기.
        //   (기존 2클럭 -> 6클럭). 이 대기가 부족하면 첫 push 가 FIFO 동기리셋에
        //    씹혀 [FAIL] C0 expected 100 이 뜬다.
        repeat(6) @(posedge clk);
        #1; 

        $display("=================================================");
        $display("[TEST 1] Phase 0 - Skewed Data PUSH (No POP)");
        $display("=================================================");
        
        // C0 도착
        i_vld[0] = 1; psum_in_c0 = 32'sd100;
        @(posedge clk); #1;
        
        // C1 도착
        i_vld[1] = 1; psum_in_c1 = 32'sd110;
        psum_in_c0 = 32'sd200;
        @(posedge clk); #1;
        
        // C2 도착
        i_vld[2] = 1; psum_in_c2 = 32'sd120;
        psum_in_c1 = 32'sd210; psum_in_c0 = 32'sd300;
        @(posedge clk); #1;

        // C3 도착
        i_vld[3] = 1; psum_in_c3 = 32'sd130;
        psum_in_c2 = 32'sd220; psum_in_c1 = 32'sd310; psum_in_c0 = 32'sd400;
        @(posedge clk); #1;

        // C4 도착
        i_vld[4] = 1; psum_in_c4 = 32'sd140;
        psum_in_c3 = 32'sd230; psum_in_c2 = 32'sd320; psum_in_c1 = 32'sd410; psum_in_c0 = 32'sd500;
        @(posedge clk); #1; // ★ C0의 마지막 데이터(500)가 정상 기록되도록 1클럭 여유 추가

        // C5 도착 및 C0 끝남
        i_vld[5] = 1; psum_in_c5 = 32'sd150;
        i_vld[0] = 0; psum_in_c0 = 32'sd0;
        psum_in_c4 = 32'sd240; psum_in_c3 = 32'sd330; psum_in_c2 = 32'sd420; psum_in_c1 = 32'sd510;
        @(posedge clk); #1;

        // C1 끝남
        i_vld[1] = 0; psum_in_c1 = 32'sd0;
        @(posedge clk); #1;

        // 입력 싹 종료
        i_vld = 6'b0;
        $display("[%0t] Phase 0 PUSH Completed.", $time);

        $display("=================================================");
        $display("[TEST 2] Bubble - 10-Clock Delay (FLUSH + LOAD_WEIGHT)");
        $display("=================================================");
        
        repeat(10) @(posedge clk);
        #1; // ★ [핵심 해결책] 10클럭 대기 후, 다음 코드가 클럭 엣지와 충돌하지 않도록 1ns 밀어줍니다!
        
        $display("[%0t] Bubble Completed.", $time);


        $display("=================================================");
        $display("[TEST 3] Phase 1 - Skewed Data POP (with 1-Cycle Latency Check)");
        $display("=================================================");
        
        // C0 문 엶
        pop_en[0] = 1; 
        if (psum_out_c0 !== 32'sd0) $display("[%0t] [ERROR] C0 data arrived too early!", $time);
        @(posedge clk); #1;
        
        // 1클럭 뒤: C0 데이터 나옴, C1 문 엶
        if (psum_out_c0 == 32'sd100) $display("[%0t] [PASS] C0 1st Data = %0d", $time, psum_out_c0);
        else                         $display("[%0t] [FAIL] C0 expected 100, got %0d", $time, psum_out_c0);
        pop_en[1] = 1;
        @(posedge clk); #1;
        
        // C0 두 번째, C1 첫 번째, C2 문 엶
        if (psum_out_c0 == 32'sd200) $display("[%0t] [PASS] C0 2nd Data = %0d", $time, psum_out_c0);
        if (psum_out_c1 == 32'sd110) $display("[%0t] [PASS] C1 1st Data = %0d", $time, psum_out_c1);
        pop_en[2] = 1;
        @(posedge clk); #1;

        // C0 세 번째, C1 두 번째, C2 첫 번째, C3 문 엶
        if (psum_out_c0 == 32'sd300) $display("[%0t] [PASS] C0 3rd Data = %0d", $time, psum_out_c0);
        if (psum_out_c1 == 32'sd210) $display("[%0t] [PASS] C1 2nd Data = %0d", $time, psum_out_c1);
        if (psum_out_c2 == 32'sd120) $display("[%0t] [PASS] C2 1st Data = %0d", $time, psum_out_c2);
        pop_en[3] = 1;
        @(posedge clk); #1;

        pop_en = 6'b0;

        #50;
        $finish;
    end
endmodule
