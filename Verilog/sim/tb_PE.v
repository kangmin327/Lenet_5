`timescale 1ns / 1ps

module tb_PE;

    parameter DATA_WIDTH = 8;
    parameter PSUM_WIDTH = 32;

    // ★ [수정] 선언부 열 맞춤 정렬 및 가독성 개선
    reg                           clk;
    reg                           rst_n;
    reg                           weight_en;
    reg                           i_vld;
    reg                           i_last;
    
    reg  signed [DATA_WIDTH-1:0]  ifmap_in;
    reg  signed [DATA_WIDTH-1:0]  weight_in;
    reg  signed [PSUM_WIDTH-1:0]  psum_in;

    wire signed [DATA_WIDTH-1:0]  weight_out;
    wire signed [DATA_WIDTH-1:0]  ifmap_out;
    wire signed [PSUM_WIDTH-1:0]  psum_out;
    wire                          o_vld;
    wire                          o_last;

    // ★ [수정] 인스턴스 포트 매핑 열 맞춤 정렬
    PE #(.DATA_WIDTH(DATA_WIDTH), .PSUM_WIDTH(PSUM_WIDTH)) uut (
        .clk        (clk), 
        .rst_n      (rst_n), 
        .weight_en  (weight_en),
        .i_vld      (i_vld), 
        .i_last     (i_last),
        .o_vld      (o_vld), 
        .o_last     (o_last),
        .ifmap_in   (ifmap_in), 
        .weight_in  (weight_in), 
        .psum_in    (psum_in),
        .weight_out (weight_out), 
        .ifmap_out  (ifmap_out), 
        .psum_out   (psum_out)
    );

    always #5 clk = ~clk;

    initial begin
        clk = 0; rst_n = 0; weight_en = 0; 
        i_vld = 0; i_last = 0; 
        ifmap_in = 0; weight_in = 0; psum_in = 0;
        
        #15; rst_n = 1; #10;

        $display("----------------------------------------");
        $display("[TEST 1] Weight Load & Lock");
        weight_en = 1; weight_in = 8'd15; #10; 
        weight_en = 0; weight_in = 8'd99; #10;
        if (weight_out == 8'd15) $display("[PASS] Weight locked!");
        else                     $display("[FAIL] Weight lock!");

        $display("----------------------------------------");
        $display("[TEST 2] MAC & Token Passing (vld=1, last=0)");
        ifmap_in = 8'd10; psum_in = 32'd100; // ★ [수정] PSUM_WIDTH 32비트에 맞춰 상수 크기 변경
        i_vld = 1; i_last = 0; // Token 주입
        #10; 
        
        if (psum_out == 32'd250 && o_vld == 1 && o_last == 0) 
            $display("[PASS] MAC & Token passed! (psum = 250, vld = 1, last = 0)");
        else 
            $display("[FAIL] MAC or Token failed!");

        $display("----------------------------------------");
        $display("[TEST 3] MAC & Last Token (vld=1, last=1)");
        ifmap_in = -8'sd5; psum_in = 32'd250; // ★ [수정] 음수 상수에 sd 키워드 추가
        i_vld = 1; i_last = 1; // Last Token 주입
        #10;
        
        // -5 * 15 = -75, 250 - 75 = 175
        if (psum_out == 32'd175 && o_vld == 1 && o_last == 1) 
            $display("[PASS] Negative MAC passed! (psum = 175, vld = 1, last = 1)");
        else 
            $display("[FAIL] Negative MAC failed!");

        #50;
        $finish;
    end
endmodule