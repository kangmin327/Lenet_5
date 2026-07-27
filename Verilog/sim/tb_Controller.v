`timescale 1ns / 1ps

module tb_Controller;

    // ★ [수정] 선언부 열 맞춤 정렬
    reg           clk;
    reg           rst_n;
    reg           start;

    wire          weight_en;
    wire [9:0]    ifmap_base_addr;
    wire          calc_valid;
    wire          done;
    
    wire [5:0]    pop_en;
    wire          token_vld;
    wire          token_last;

    reg  [127:0]  state_name; 

    always @(*) begin
        case (uut.current_state)
            3'd0: state_name = "IDLE";
            3'd1: state_name = "LOAD_WEIGHT";
            3'd2: state_name = "CALC";
            3'd3: state_name = "FLUSH";
            3'd4: state_name = "DONE_STATE";
            default: state_name = "UNKNOWN";
        endcase
    end

    // UUT 인스턴스화 포트 매핑 열 정렬
    Controller uut (
        .clk             (clk), 
        .rst_n           (rst_n), 
        .start           (start),
        .weight_en       (weight_en), 
        .ifmap_base_addr (ifmap_base_addr),
        .calc_valid      (calc_valid), 
        .done            (done),
        .pop_en          (pop_en), 
        .token_vld       (token_vld), 
        .token_last      (token_last)
    );

    always #5 clk = ~clk;

    initial begin
        clk = 0; rst_n = 0; start = 0;
        
        // 리셋 해제
        #15 rst_n = 1; #10;

        $display("=================================================");
        $display("[SYSTEM] Testbench for Temporal Accumulation Controller");
        $display("=================================================");
        
        @(posedge clk); #1;
        start = 1;
        @(posedge clk); #1;
        start = 0; 

        // Phase 0은 버퍼에서 읽어올 이전 데이터가 없으므로 pop_en이 모두 0이어야 함
        wait(calc_valid == 1'b1);
        $display("[INFO] Phase 0 Started. Checking pop_en (Should be all 0)...");
        #10;
        if (pop_en == 6'b000000) $display("[PASS] Phase 0: pop_en is 0! (Correct)");
        else                     $display("[FAIL] Phase 0: pop_en is %b (Error!)", pop_en);

        // Phase 1이 시작될 때까지 대기 (Conv1 기준 약 784+5 클럭 소요됨)
        $display("[INFO] Waiting for Phase 1 to begin... (Takes some time)");
        wait(uut.phase_cnt == 5'd1 && calc_valid == 1'b1);
        
        // 계단식으로 켜지는지 1클럭 단위로 추적!
        $display("[CHECK] Phase 1 Started! Tracing pop_en staircase...");
        
        #1; // 비동기 변화 확인용 약간의 딜레이
        $display("Clock 0: pop_en = %b", pop_en);
        @(posedge clk); #1; $display("Clock 1: pop_en = %b", pop_en);
        @(posedge clk); #1; $display("Clock 2: pop_en = %b", pop_en);
        @(posedge clk); #1; $display("Clock 3: pop_en = %b", pop_en);
        @(posedge clk); #1; $display("Clock 4: pop_en = %b", pop_en);
        @(posedge clk); #1; $display("Clock 5: pop_en = %b", pop_en);
        
        $display("-------------------------------------------------");
        if (pop_en == 6'b111111) $display("[PASS] pop_en fully activated as 111111!");
        else                     $display("[FAIL] pop_en activation failed!");

        //임의 종료
        #100;
        $finish;
    end
endmodule