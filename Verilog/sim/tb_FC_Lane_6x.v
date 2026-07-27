`timescale 1ns / 1ps

// =================================================================
// Module: tb_FC_Lane_6x
// Description: FC_Lane_6x 모듈 독립(Unit) 검증용 테스트벤치
// =================================================================

module tb_FC_Lane_6x();

    reg clk;
    reg rst_n;
    reg mac_en;
    reg mac_clear;
    reg signed [7:0] ifmap_in;
    reg signed [7:0] weight_c0;
    reg signed [7:0] weight_c1;
    reg signed [7:0] weight_c2;
    reg signed [7:0] weight_c3;
    reg signed [7:0] weight_c4;
    reg signed [7:0] weight_c5;

    wire signed [31:0] psum_out_c0;
    wire signed [31:0] psum_out_c1;
    wire signed [31:0] psum_out_c2;
    wire signed [31:0] psum_out_c3;
    wire signed [31:0] psum_out_c4;
    wire signed [31:0] psum_out_c5;

    // 검증할 대상 모듈 (FC_Lane_6x) 인스턴스화
    FC_Lane_6x #(
        .DATA_WIDTH(8),
        .PSUM_WIDTH(32)
    ) uut (
        .clk(clk),
        .rst_n(rst_n),
        .mac_en(mac_en),
        .mac_clear(mac_clear),
        .ifmap_in(ifmap_in),
        .weight_c0(weight_c0),
        .weight_c1(weight_c1),
        .weight_c2(weight_c2),
        .weight_c3(weight_c3),
        .weight_c4(weight_c4),
        .weight_c5(weight_c5),
        .psum_out_c0(psum_out_c0),
        .psum_out_c1(psum_out_c1),
        .psum_out_c2(psum_out_c2),
        .psum_out_c3(psum_out_c3),
        .psum_out_c4(psum_out_c4),
        .psum_out_c5(psum_out_c5)
    );

    // 10ns 클럭 생성
    initial begin
        clk = 0;
        forever #5 clk = ~clk;
    end

    // 데이터 배열 선언
    reg signed [7:0] arr_ifmap [0:9];
    reg signed [7:0] arr_w_c0 [0:9];
    reg signed [7:0] arr_w_c1 [0:9];
    reg signed [7:0] arr_w_c2 [0:9];
    reg signed [7:0] arr_w_c3 [0:9];
    reg signed [7:0] arr_w_c4 [0:9];
    reg signed [7:0] arr_w_c5 [0:9];

    integer i;

    initial begin
        // C코드와 동일한 가상 데이터 초기화
        arr_ifmap[0] = 8'sd10; arr_ifmap[1] = -8'sd20; arr_ifmap[2] = 8'sd30; arr_ifmap[3] = -8'sd40; arr_ifmap[4] = 8'sd50;
        arr_ifmap[5] = -8'sd60; arr_ifmap[6] = 8'sd70; arr_ifmap[7] = -8'sd80; arr_ifmap[8] = 8'sd90; arr_ifmap[9] = -8'sd100;

        arr_w_c0[0] = 8'sd1; arr_w_c0[1] = 8'sd2; arr_w_c0[2] = 8'sd3; arr_w_c0[3] = 8'sd4; arr_w_c0[4] = 8'sd5;
        arr_w_c0[5] = 8'sd6; arr_w_c0[6] = 8'sd7; arr_w_c0[7] = 8'sd8; arr_w_c0[8] = 8'sd9; arr_w_c0[9] = 8'sd10;

        arr_w_c1[0] = -8'sd1; arr_w_c1[1] = -8'sd2; arr_w_c1[2] = -8'sd3; arr_w_c1[3] = -8'sd4; arr_w_c1[4] = -8'sd5;
        arr_w_c1[5] = -8'sd6; arr_w_c1[6] = -8'sd7; arr_w_c1[7] = -8'sd8; arr_w_c1[8] = -8'sd9; arr_w_c1[9] = -8'sd10;

        arr_w_c2[0] = 8'sd2; arr_w_c2[1] = -8'sd2; arr_w_c2[2] = 8'sd2; arr_w_c2[3] = -8'sd2; arr_w_c2[4] = 8'sd2;
        arr_w_c2[5] = -8'sd2; arr_w_c2[6] = 8'sd2; arr_w_c2[7] = -8'sd2; arr_w_c2[8] = 8'sd2; arr_w_c2[9] = -8'sd2;

        arr_w_c3[0] = 8'sd0; arr_w_c3[1] = 8'sd5; arr_w_c3[2] = 8'sd0; arr_w_c3[3] = 8'sd5; arr_w_c3[4] = 8'sd0;
        arr_w_c3[5] = 8'sd5; arr_w_c3[6] = 8'sd0; arr_w_c3[7] = 8'sd5; arr_w_c3[8] = 8'sd0; arr_w_c3[9] = 8'sd5;

        arr_w_c4[0] = 8'sd10; arr_w_c4[1] = 8'sd10; arr_w_c4[2] = 8'sd10; arr_w_c4[3] = 8'sd10; arr_w_c4[4] = 8'sd10;
        arr_w_c4[5] = 8'sd10; arr_w_c4[6] = 8'sd10; arr_w_c4[7] = 8'sd10; arr_w_c4[8] = 8'sd10; arr_w_c4[9] = 8'sd10;

        arr_w_c5[0] = -8'sd10; arr_w_c5[1] = -8'sd10; arr_w_c5[2] = -8'sd10; arr_w_c5[3] = -8'sd10; arr_w_c5[4] = -8'sd10;
        arr_w_c5[5] = -8'sd10; arr_w_c5[6] = -8'sd10; arr_w_c5[7] = -8'sd10; arr_w_c5[8] = -8'sd10; arr_w_c5[9] = -8'sd10;

        // 초기화
        rst_n = 0;
        mac_en = 0;
        mac_clear = 0;
        ifmap_in = 0;
        weight_c0 = 0; weight_c1 = 0; weight_c2 = 0;
        weight_c3 = 0; weight_c4 = 0; weight_c5 = 0;

        #20;
        rst_n = 1;
        #10;

        // 누적기 강제 Clear (0으로 비움)
        mac_clear = 1;
        #10;
        
        // 데이터 주입 시작 (mac_en 활성화)
        mac_clear = 0;
        mac_en = 1;

        // 10클럭 동안 데이터 10개 연속 주입
        for (i = 0; i < 10; i = i + 1) begin
            ifmap_in  = arr_ifmap[i];
            weight_c0 = arr_w_c0[i];
            weight_c1 = arr_w_c1[i];
            weight_c2 = arr_w_c2[i];
            weight_c3 = arr_w_c3[i];
            weight_c4 = arr_w_c4[i];
            weight_c5 = arr_w_c5[i];
            #10; // 1 클럭 대기
        end

        // 데이터 주입 종료
        mac_en = 0;
        #10; // 마지막 계산이 출력될 때까지 1클럭 대기

        // 결과 비교 출력
        $display("=================================================");
        $display("[Verilog] FC_Lane_6x Unit Test Result");
        $display("=================================================");
        $display("PSUM_C0: %d", psum_out_c0);
        $display("PSUM_C1: %d", psum_out_c1);
        $display("PSUM_C2: %d", psum_out_c2);
        $display("PSUM_C3: %d", psum_out_c3);
        $display("PSUM_C4: %d", psum_out_c4);
        $display("PSUM_C5: %d", psum_out_c5);
        $display("=================================================");

        $finish;
    end
endmodule