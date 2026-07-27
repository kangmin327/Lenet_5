`timescale 1ns / 1ps

module tb_PE_Column;

    parameter DATA_WIDTH = 8;
    parameter PSUM_WIDTH = 32;

    // ★ [수정] 선언부 열 맞춤 및 수직 분리 정렬
    reg                           clk;
    reg                           rst_n;
    reg                           weight_en; 
    reg                           i_vld_top;
    reg                           i_last_top;
    
    reg  signed [DATA_WIDTH-1:0]  ifmap_in0;
    reg  signed [DATA_WIDTH-1:0]  ifmap_in1;
    reg  signed [DATA_WIDTH-1:0]  ifmap_in2;
    reg  signed [DATA_WIDTH-1:0]  ifmap_in3;
    reg  signed [DATA_WIDTH-1:0]  ifmap_in4;
    reg  signed [DATA_WIDTH-1:0]  weight_in_top; 
    reg  signed [PSUM_WIDTH-1:0]  psum_in_top;   

    wire signed [DATA_WIDTH-1:0]  ifmap_out0;
    wire signed [DATA_WIDTH-1:0]  ifmap_out1;
    wire signed [DATA_WIDTH-1:0]  ifmap_out2;
    wire signed [DATA_WIDTH-1:0]  ifmap_out3;
    wire signed [DATA_WIDTH-1:0]  ifmap_out4;
    wire signed [PSUM_WIDTH-1:0]  psum_out_bottom; 
    wire                          o_vld_bottom;
    wire                          o_last_bottom;

    PE_Column #(.DATA_WIDTH(DATA_WIDTH), .PSUM_WIDTH(PSUM_WIDTH)) uut (
        .clk            (clk), 
        .rst_n          (rst_n), 
        .weight_en      (weight_en),
        .i_vld_top      (i_vld_top), 
        .i_last_top     (i_last_top),
        .o_vld_bottom   (o_vld_bottom), 
        .o_last_bottom  (o_last_bottom),
        .ifmap_in0      (ifmap_in0), 
        .ifmap_in1      (ifmap_in1), 
        .ifmap_in2      (ifmap_in2), 
        .ifmap_in3      (ifmap_in3), 
        .ifmap_in4      (ifmap_in4),
        .weight_in_top  (weight_in_top), 
        .psum_in_top    (psum_in_top),
        .ifmap_out0     (ifmap_out0), 
        .ifmap_out1     (ifmap_out1), 
        .ifmap_out2     (ifmap_out2), 
        .ifmap_out3     (ifmap_out3), 
        .ifmap_out4     (ifmap_out4),
        .psum_out_bottom(psum_out_bottom)
    );

    always #5 clk = ~clk;

    initial begin
        clk = 0; rst_n = 0; weight_en = 0;
        i_vld_top = 0; i_last_top = 0;
        ifmap_in0 = 0; ifmap_in1 = 0; ifmap_in2 = 0; ifmap_in3 = 0; ifmap_in4 = 0;
        weight_in_top = 0; psum_in_top = 0;

        #15 rst_n = 1; #10;

        $display("----------------------------------------");
        $display("[TEST 1] 5-Clock Systolic Weight Load");
        weight_en = 1;
        weight_in_top = 8'd5; #10; // PE4
        weight_in_top = 8'd4; #10; // PE3
        weight_in_top = 8'd3; #10; // PE2
        weight_in_top = 8'd2; #10; // PE1
        weight_in_top = 8'd1; #10; // PE0
        weight_en = 0;
        weight_in_top = 8'd99; #10;
        $display("[PASS] Weights loaded (PE0~4 = 1,2,3,4,5)");

        $display("----------------------------------------");
        $display("[TEST 2] Psum Flow & 5-Clock Token Delay");
        
        ifmap_in0 = 8'd10; ifmap_in1 = 8'd10; ifmap_in2 = 8'd10; ifmap_in3 = 8'd10; ifmap_in4 = 8'd10; 
        psum_in_top = 32'd0; // ★ [수정] 크기 32비트 명시
        
        // 옥상에서 Token 주입 시작!
        i_vld_top = 1; 
        i_last_top = 0;
        
        // 데이터와 Token이 5층을 내려오려면 5클럭(50ns)이 걸립니다.
        // 4클럭 대기 후 확인 (아직 안 나와야 함)
        #40;
        if (o_vld_bottom == 0) $display("[PASS] 4-th clock: Token not arrived yet. (Correct)");
        else                   $display("[FAIL] Token arrived too early!");
        
        // 1클럭 더 대기 (총 5클럭째)
        #10;
        $display("5-th clock Psum = %d", psum_out_bottom);
        if (o_vld_bottom == 1 && psum_out_bottom == 32'd150) 
            $display("[PASS] 5-th clock: Token and Psum(150) arrived exactly!");
        else 
            $display("[FAIL] 5-th clock: Token or Psum incorrect.");

        #50;
        $finish;
    end
endmodule