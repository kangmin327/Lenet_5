`timescale 1ns / 1ps

// =================================================================
// Module: CNN_Accelerator_Top
// Update: calc_valid 마스킹 제거 (첫 번째 픽셀 증발 버그 완벽 해결)
// =================================================================

module CNN_Accelerator_Top #(
    parameter DATA_WIDTH = 8,
    parameter PSUM_WIDTH = 32
)(
    input  wire                          clk,
    input  wire                          rst_n,
    input  wire                          start,           

    output wire [9:0]                    ifmap_read_addr, 
    input  wire signed [DATA_WIDTH-1:0]  ifmap_raw0,
    
    output wire [13:0]                   weight_read_addr,
    output wire                          weight_read_en,
    input  wire signed [DATA_WIDTH-1:0]  weight_c0,        
    input  wire signed [DATA_WIDTH-1:0]  weight_c1,        
    input  wire signed [DATA_WIDTH-1:0]  weight_c2,        
    input  wire signed [DATA_WIDTH-1:0]  weight_c3,        
    input  wire signed [DATA_WIDTH-1:0]  weight_c4,        
    input  wire signed [DATA_WIDTH-1:0]  weight_c5,        
    
    output wire signed [PSUM_WIDTH-1:0]  psum_out_c0,
    output wire signed [PSUM_WIDTH-1:0]  psum_out_c1,
    output wire signed [PSUM_WIDTH-1:0]  psum_out_c2,
    output wire signed [PSUM_WIDTH-1:0]  psum_out_c3,
    output wire signed [PSUM_WIDTH-1:0]  psum_out_c4,
    output wire signed [PSUM_WIDTH-1:0]  psum_out_c5,
    
    output wire [5:0]                    out_valid,
    
    input  wire [7:0]                    gb_read_addr, 
    output wire signed [DATA_WIDTH-1:0]  gb_out_c0,
    output wire signed [DATA_WIDTH-1:0]  gb_out_c1,
    output wire signed [DATA_WIDTH-1:0]  gb_out_c2,
    output wire signed [DATA_WIDTH-1:0]  gb_out_c3,
    output wire signed [DATA_WIDTH-1:0]  gb_out_c4,
    output wire signed [DATA_WIDTH-1:0]  gb_out_c5,

    output wire                          done,

    // ★ [결과 회수용 추가 출력] 동작에는 영향 없는 관찰용 신호.
    //   Output(Layer4) 최종 점수 = psum_out + cur_bias 를 상위(System_Top)에서
    //   포착하기 위해 필요한 내부 신호들을 그대로 밖으로 노출한다.
    output wire [2:0]                    dbg_layer_cnt,
    output wire [4:0]                    dbg_iter_cnt,
    output wire signed [PSUM_WIDTH-1:0]  dbg_bias_c0,
    output wire signed [PSUM_WIDTH-1:0]  dbg_bias_c1,
    output wire signed [PSUM_WIDTH-1:0]  dbg_bias_c2,
    output wire signed [PSUM_WIDTH-1:0]  dbg_bias_c3,
    output wire signed [PSUM_WIDTH-1:0]  dbg_bias_c4,
    output wire signed [PSUM_WIDTH-1:0]  dbg_bias_c5
);
    wire weight_en, calc_valid;
    wire [5:0] pop_en;
    wire [5:0] token_vld_top, token_last_top;
    wire [5:0] array_vld_bottom, array_last_bottom;
    
    wire [2:0] ctrl_layer_cnt;
    wire [2:0] ctrl_in_ch_cnt;
    // ★ [버그 수정] 현재 iteration 번호 (필터별 bias 선택용)
    wire [4:0] ctrl_iter_cnt;
    
    wire signed [PSUM_WIDTH-1:0] buffer_to_array_c0, buffer_to_array_c1, buffer_to_array_c2;
    wire signed [PSUM_WIDTH-1:0] buffer_to_array_c3, buffer_to_array_c4, buffer_to_array_c5;

    reg [5:0] pop_en_d;
    // ★ [연속추론 지원] start 마다 1클럭 Low로 떨어지는 내부 리셋.
    //   전역 rst_n 은 부팅시 1회만 걸리므로, 이것만으로는 2장째 추론때
    //   이전 연산 잔재(FIFO 포인터/카운터/누산기/라인버퍼)가 그대로 남아 결과가 오염된다.
    //   따라서 start 시 연산 관련 모든 서브모듈을 함께 초기화한다.
    //   (weight/input BRAM 은 CNN_System_Top 소속이라 영향 없음 -> 로드값 유지됨)
    reg acc_rst_n;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pop_en_d  <= 6'b0;
            acc_rst_n <= 1'b0;
        end else begin
            pop_en_d <= pop_en;
            if (start) acc_rst_n <= 1'b0;   // start 순간 연산부 리셋
            else       acc_rst_n <= 1'b1;
        end
    end

    wire signed [PSUM_WIDTH-1:0] roof_in_c0 = pop_en_d[0] ? buffer_to_array_c0 : 32'sd0;
    wire signed [PSUM_WIDTH-1:0] roof_in_c1 = pop_en_d[1] ? buffer_to_array_c1 : 32'sd0;
    wire signed [PSUM_WIDTH-1:0] roof_in_c2 = pop_en_d[2] ? buffer_to_array_c2 : 32'sd0;
    wire signed [PSUM_WIDTH-1:0] roof_in_c3 = pop_en_d[3] ? buffer_to_array_c3 : 32'sd0;
    wire signed [PSUM_WIDTH-1:0] roof_in_c4 = pop_en_d[4] ? buffer_to_array_c4 : 32'sd0;
    wire signed [PSUM_WIDTH-1:0] roof_in_c5 = pop_en_d[5] ? buffer_to_array_c5 : 32'sd0;

    wire fc_mac_en, fc_mac_clear, fc_out_valid;

    Controller u_ctrl (
        .clk(clk), .rst_n(rst_n), .start(start),
        .ifmap_base_addr(ifmap_read_addr), .weight_read_addr(weight_read_addr),
        .weight_read_en(weight_read_en), .weight_en(weight_en), 
        .calc_valid(calc_valid), .done(done), .pop_en(pop_en),
        .token_vld(token_vld_top), .token_last(token_last_top),
        .layer_cnt_out(ctrl_layer_cnt), .in_ch_cnt_out(ctrl_in_ch_cnt),
        .iter_cnt_out(ctrl_iter_cnt),
        .fc_mac_en(fc_mac_en), .fc_mac_clear(fc_mac_clear), .fc_out_valid(fc_out_valid)
    );

    wire is_fc_layer = (ctrl_layer_cnt >= 3'd3);
    
    // MUX 1-Cycle 동기화 (Global Buffer Read Latency 보상)
    reg [2:0] mux_ch_d;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) mux_ch_d <= 3'd0;
        else        mux_ch_d <= ctrl_in_ch_cnt % 6;
    end
    wire [2:0] mux_ch = mux_ch_d;

    wire signed [DATA_WIDTH-1:0] broadcast_ifmap = 
        (ctrl_layer_cnt == 3'd0) ? ifmap_raw0 :
        (mux_ch == 3'd0) ? gb_out_c0 :
        (mux_ch == 3'd1) ? gb_out_c1 :
        (mux_ch == 3'd2) ? gb_out_c2 :
        (mux_ch == 3'd3) ? gb_out_c3 :
        (mux_ch == 3'd4) ? gb_out_c4 : gb_out_c5;

    // 1. PE Array
    wire signed [31:0] pe_psum_c0, pe_psum_c1, pe_psum_c2, pe_psum_c3, pe_psum_c4, pe_psum_c5;
    
    PE_Array_5x6 #(DATA_WIDTH, PSUM_WIDTH) u_pe_array (
        .clk(clk), .rst_n(acc_rst_n), .calc_valid(calc_valid), .weight_en(weight_en), 
        .i_vld_top(token_vld_top), .i_last_top(token_last_top),
        .o_vld_bottom(array_vld_bottom), .o_last_bottom(array_last_bottom),
        .ifmap_raw0(broadcast_ifmap), .ifmap_raw1(broadcast_ifmap), .ifmap_raw2(broadcast_ifmap), 
        .ifmap_raw3(broadcast_ifmap), .ifmap_raw4(broadcast_ifmap),
        .weight_c0(weight_c0), .weight_c1(weight_c1), .weight_c2(weight_c2), 
        .weight_c3(weight_c3), .weight_c4(weight_c4), .weight_c5(weight_c5),
        .psum_in_top_c0(roof_in_c0), .psum_in_top_c1(roof_in_c1), .psum_in_top_c2(roof_in_c2), 
        .psum_in_top_c3(roof_in_c3), .psum_in_top_c4(roof_in_c4), .psum_in_top_c5(roof_in_c5),
        .psum_out_c0(pe_psum_c0), .psum_out_c1(pe_psum_c1), .psum_out_c2(pe_psum_c2), 
        .psum_out_c3(pe_psum_c3), .psum_out_c4(pe_psum_c4), .psum_out_c5(pe_psum_c5)
    );

    PSUM_BUFFER #(.PSUM_WIDTH(PSUM_WIDTH), .FIFO_DEPTH(1024)) u_psum_buffer (
        .clk(clk), .rst_n(acc_rst_n), .pop_en(pop_en),
        .i_vld(array_vld_bottom), .i_last(array_last_bottom),
        .psum_in_c0(pe_psum_c0), .psum_in_c1(pe_psum_c1), .psum_in_c2(pe_psum_c2), 
        .psum_in_c3(pe_psum_c3), .psum_in_c4(pe_psum_c4), .psum_in_c5(pe_psum_c5),
        .psum_out_c0(buffer_to_array_c0), .psum_out_c1(buffer_to_array_c1), .psum_out_c2(buffer_to_array_c2), 
        .psum_out_c3(buffer_to_array_c3), .psum_out_c4(buffer_to_array_c4), .psum_out_c5(buffer_to_array_c5)
    );

    // 2. FC_Lane_6x 
    wire signed [31:0] fc_psum_c0, fc_psum_c1, fc_psum_c2, fc_psum_c3, fc_psum_c4, fc_psum_c5;
    
    FC_Lane_6x #(DATA_WIDTH, PSUM_WIDTH) u_fc_lane (
        .clk(clk), .rst_n(acc_rst_n), .mac_en(fc_mac_en), .mac_clear(fc_mac_clear),
        .ifmap_in(broadcast_ifmap), 
        .weight_c0(weight_c0), .weight_c1(weight_c1), .weight_c2(weight_c2),
        .weight_c3(weight_c3), .weight_c4(weight_c4), .weight_c5(weight_c5),
        .psum_out_c0(fc_psum_c0), .psum_out_c1(fc_psum_c1), .psum_out_c2(fc_psum_c2),
        .psum_out_c3(fc_psum_c3), .psum_out_c4(fc_psum_c4), .psum_out_c5(fc_psum_c5)
    );

    // 3. Conv / FC 스위칭 MUX
    assign psum_out_c0 = is_fc_layer ? fc_psum_c0 : pe_psum_c0;
    assign psum_out_c1 = is_fc_layer ? fc_psum_c1 : pe_psum_c1;
    assign psum_out_c2 = is_fc_layer ? fc_psum_c2 : pe_psum_c2;
    assign psum_out_c3 = is_fc_layer ? fc_psum_c3 : pe_psum_c3;
    assign psum_out_c4 = is_fc_layer ? fc_psum_c4 : pe_psum_c4;
    assign psum_out_c5 = is_fc_layer ? fc_psum_c5 : pe_psum_c5;

    assign out_valid[0] = is_fc_layer ? fc_out_valid : (array_vld_bottom[0] & array_last_bottom[0]);
    assign out_valid[1] = is_fc_layer ? fc_out_valid : (array_vld_bottom[1] & array_last_bottom[1]);
    assign out_valid[2] = is_fc_layer ? fc_out_valid : (array_vld_bottom[2] & array_last_bottom[2]);
    assign out_valid[3] = is_fc_layer ? fc_out_valid : (array_vld_bottom[3] & array_last_bottom[3]);
    assign out_valid[4] = is_fc_layer ? fc_out_valid : (array_vld_bottom[4] & array_last_bottom[4]);
    assign out_valid[5] = is_fc_layer ? fc_out_valid : (array_vld_bottom[5] & array_last_bottom[5]);

    // 4. 파라미터 (질문자님 데이터) - [버그 수정] Iteration별 필터 bias ROM
    // ---------------------------------------------------------------------
    //  [기존 버그] bias가 layer_cnt에만 의존하는 "뱅크당 단일 고정값"이었음.
    //  Conv2/Conv5/FC6/Output 처럼 iteration이 여러 번 도는 레이어는 각 뱅크가
    //  iteration마다 다른 필터(filter = iter*6 + bank)를 처리하므로, iteration 0
    //  (필터 0~5)만 bias가 맞고 iter >= 1 은 전부 틀린 bias를 재사용했음.
    //  Conv1/Conv2 로그는 채널0(=필터0, iter0)만 찍혀서 오차가 안 보였고,
    //  16채널을 모두 소비하는 Conv5에서 처음으로 오차가 드러난 것.
    //  [수정] 뱅크별 40-entry ROM을 두고, index = layer_base + iter_cnt 로
    //  현재 iteration이 처리하는 실제 필터의 bias를 매 사이클 선택한다.
    //  (범위 밖 slot: Conv2 iter2의 뱅크4/5 = 필터16/17, Output iter1의 뱅크4/5
    //   = 필터10/11 은 실제로 사용되지 않는 garbage 이며 0으로 채움.)
    //  layer_base: L0->0, L1->1(3iter), L2->4(20iter), L3->24(14iter), L4->38(2iter)
    // ---------------------------------------------------------------------
    reg signed [31:0] bias_rom_c0 [0:39];
    reg signed [31:0] bias_rom_c1 [0:39];
    reg signed [31:0] bias_rom_c2 [0:39];
    reg signed [31:0] bias_rom_c3 [0:39];
    reg signed [31:0] bias_rom_c4 [0:39];
    reg signed [31:0] bias_rom_c5 [0:39];
    initial begin
        bias_rom_c0[0] = -32'sd1489;
        bias_rom_c0[1] = -32'sd260;
        bias_rom_c0[2] = -32'sd661;
        bias_rom_c0[3] = -32'sd640;
        bias_rom_c0[4] = -32'sd92;
        bias_rom_c0[5] = 32'sd40;
        bias_rom_c0[6] = 32'sd129;
        bias_rom_c0[7] = 32'sd5;
        bias_rom_c0[8] = 32'sd95;
        bias_rom_c0[9] = -32'sd83;
        bias_rom_c0[10] = 32'sd37;
        bias_rom_c0[11] = 32'sd139;
        bias_rom_c0[12] = -32'sd127;
        bias_rom_c0[13] = -32'sd97;
        bias_rom_c0[14] = 32'sd87;
        bias_rom_c0[15] = 32'sd104;
        bias_rom_c0[16] = -32'sd137;
        bias_rom_c0[17] = 32'sd89;
        bias_rom_c0[18] = -32'sd80;
        bias_rom_c0[19] = -32'sd122;
        bias_rom_c0[20] = 32'sd140;
        bias_rom_c0[21] = -32'sd62;
        bias_rom_c0[22] = 32'sd13;
        bias_rom_c0[23] = 32'sd159;
        bias_rom_c0[24] = -32'sd336;
        bias_rom_c0[25] = 32'sd418;
        bias_rom_c0[26] = 32'sd362;
        bias_rom_c0[27] = -32'sd198;
        bias_rom_c0[28] = -32'sd336;
        bias_rom_c0[29] = -32'sd358;
        bias_rom_c0[30] = -32'sd323;
        bias_rom_c0[31] = -32'sd177;
        bias_rom_c0[32] = 32'sd254;
        bias_rom_c0[33] = 32'sd306;
        bias_rom_c0[34] = -32'sd26;
        bias_rom_c0[35] = 32'sd198;
        bias_rom_c0[36] = -32'sd293;
        bias_rom_c0[37] = -32'sd198;
        bias_rom_c0[38] = -32'sd23;
        bias_rom_c0[39] = -32'sd60;
        bias_rom_c1[0] = -32'sd2023;
        bias_rom_c1[1] = -32'sd463;
        bias_rom_c1[2] = -32'sd370;
        bias_rom_c1[3] = -32'sd16;
        bias_rom_c1[4] = -32'sd63;
        bias_rom_c1[5] = -32'sd23;
        bias_rom_c1[6] = 32'sd140;
        bias_rom_c1[7] = 32'sd3;
        bias_rom_c1[8] = 32'sd13;
        bias_rom_c1[9] = 32'sd159;
        bias_rom_c1[10] = 32'sd140;
        bias_rom_c1[11] = -32'sd50;
        bias_rom_c1[12] = -32'sd119;
        bias_rom_c1[13] = -32'sd100;
        bias_rom_c1[14] = -32'sd43;
        bias_rom_c1[15] = 32'sd139;
        bias_rom_c1[16] = -32'sd179;
        bias_rom_c1[17] = -32'sd125;
        bias_rom_c1[18] = 32'sd105;
        bias_rom_c1[19] = 32'sd170;
        bias_rom_c1[20] = 32'sd38;
        bias_rom_c1[21] = -32'sd38;
        bias_rom_c1[22] = -32'sd119;
        bias_rom_c1[23] = 32'sd52;
        bias_rom_c1[24] = 32'sd310;
        bias_rom_c1[25] = -32'sd121;
        bias_rom_c1[26] = 32'sd30;
        bias_rom_c1[27] = -32'sd60;
        bias_rom_c1[28] = -32'sd345;
        bias_rom_c1[29] = -32'sd405;
        bias_rom_c1[30] = -32'sd22;
        bias_rom_c1[31] = 32'sd99;
        bias_rom_c1[32] = 32'sd181;
        bias_rom_c1[33] = 32'sd366;
        bias_rom_c1[34] = 32'sd164;
        bias_rom_c1[35] = 32'sd405;
        bias_rom_c1[36] = 32'sd17;
        bias_rom_c1[37] = -32'sd60;
        bias_rom_c1[38] = 32'sd584;
        bias_rom_c1[39] = 32'sd69;
        bias_rom_c2[0] = -32'sd3568;
        bias_rom_c2[1] = -32'sd500;
        bias_rom_c2[2] = -32'sd604;
        bias_rom_c2[3] = 32'sd380;
        bias_rom_c2[4] = -32'sd27;
        bias_rom_c2[5] = -32'sd127;
        bias_rom_c2[6] = -32'sd102;
        bias_rom_c2[7] = 32'sd80;
        bias_rom_c2[8] = 32'sd102;
        bias_rom_c2[9] = -32'sd80;
        bias_rom_c2[10] = 32'sd119;
        bias_rom_c2[11] = 32'sd120;
        bias_rom_c2[12] = 32'sd25;
        bias_rom_c2[13] = 32'sd5;
        bias_rom_c2[14] = 32'sd117;
        bias_rom_c2[15] = 32'sd35;
        bias_rom_c2[16] = 32'sd134;
        bias_rom_c2[17] = 32'sd107;
        bias_rom_c2[18] = 32'sd114;
        bias_rom_c2[19] = 32'sd127;
        bias_rom_c2[20] = -32'sd164;
        bias_rom_c2[21] = -32'sd25;
        bias_rom_c2[22] = 32'sd65;
        bias_rom_c2[23] = 32'sd129;
        bias_rom_c2[24] = 32'sd237;
        bias_rom_c2[25] = 32'sd547;
        bias_rom_c2[26] = -32'sd181;
        bias_rom_c2[27] = 32'sd267;
        bias_rom_c2[28] = -32'sd362;
        bias_rom_c2[29] = -32'sd172;
        bias_rom_c2[30] = 32'sd4;
        bias_rom_c2[31] = 32'sd314;
        bias_rom_c2[32] = 32'sd177;
        bias_rom_c2[33] = 32'sd353;
        bias_rom_c2[34] = 32'sd190;
        bias_rom_c2[35] = 32'sd52;
        bias_rom_c2[36] = -32'sd73;
        bias_rom_c2[37] = 32'sd125;
        bias_rom_c2[38] = -32'sd83;
        bias_rom_c2[39] = 32'sd317;
        bias_rom_c3[0] = -32'sd1770;
        bias_rom_c3[1] = -32'sd265;
        bias_rom_c3[2] = -32'sd213;
        bias_rom_c3[3] = 32'sd182;
        bias_rom_c3[4] = -32'sd159;
        bias_rom_c3[5] = -32'sd179;
        bias_rom_c3[6] = 32'sd107;
        bias_rom_c3[7] = 32'sd15;
        bias_rom_c3[8] = 32'sd212;
        bias_rom_c3[9] = -32'sd130;
        bias_rom_c3[10] = 32'sd7;
        bias_rom_c3[11] = -32'sd35;
        bias_rom_c3[12] = -32'sd119;
        bias_rom_c3[13] = 32'sd22;
        bias_rom_c3[14] = 32'sd15;
        bias_rom_c3[15] = 32'sd150;
        bias_rom_c3[16] = -32'sd90;
        bias_rom_c3[17] = -32'sd175;
        bias_rom_c3[18] = 32'sd82;
        bias_rom_c3[19] = 32'sd23;
        bias_rom_c3[20] = 32'sd132;
        bias_rom_c3[21] = -32'sd77;
        bias_rom_c3[22] = -32'sd114;
        bias_rom_c3[23] = 32'sd68;
        bias_rom_c3[24] = -32'sd293;
        bias_rom_c3[25] = 32'sd211;
        bias_rom_c3[26] = 32'sd155;
        bias_rom_c3[27] = -32'sd99;
        bias_rom_c3[28] = 32'sd4;
        bias_rom_c3[29] = 32'sd116;
        bias_rom_c3[30] = -32'sd336;
        bias_rom_c3[31] = -32'sd90;
        bias_rom_c3[32] = 32'sd151;
        bias_rom_c3[33] = -32'sd13;
        bias_rom_c3[34] = 32'sd164;
        bias_rom_c3[35] = 32'sd228;
        bias_rom_c3[36] = 32'sd4;
        bias_rom_c3[37] = -32'sd138;
        bias_rom_c3[38] = 32'sd152;
        bias_rom_c3[39] = -32'sd161;
        bias_rom_c4[0] = -32'sd1236;
        bias_rom_c4[1] = -32'sd390;
        bias_rom_c4[2] = -32'sd625;
        bias_rom_c4[3] = 32'sd0;
        bias_rom_c4[4] = -32'sd114;
        bias_rom_c4[5] = 32'sd135;
        bias_rom_c4[6] = 32'sd43;
        bias_rom_c4[7] = -32'sd109;
        bias_rom_c4[8] = 32'sd155;
        bias_rom_c4[9] = -32'sd150;
        bias_rom_c4[10] = 32'sd164;
        bias_rom_c4[11] = -32'sd89;
        bias_rom_c4[12] = -32'sd125;
        bias_rom_c4[13] = 32'sd127;
        bias_rom_c4[14] = 32'sd95;
        bias_rom_c4[15] = 32'sd187;
        bias_rom_c4[16] = -32'sd154;
        bias_rom_c4[17] = -32'sd145;
        bias_rom_c4[18] = 32'sd112;
        bias_rom_c4[19] = 32'sd117;
        bias_rom_c4[20] = 32'sd119;
        bias_rom_c4[21] = -32'sd169;
        bias_rom_c4[22] = 32'sd77;
        bias_rom_c4[23] = -32'sd100;
        bias_rom_c4[24] = 32'sd69;
        bias_rom_c4[25] = -32'sd375;
        bias_rom_c4[26] = -32'sd168;
        bias_rom_c4[27] = -32'sd276;
        bias_rom_c4[28] = 32'sd30;
        bias_rom_c4[29] = 32'sd254;
        bias_rom_c4[30] = -32'sd323;
        bias_rom_c4[31] = -32'sd194;
        bias_rom_c4[32] = -32'sd172;
        bias_rom_c4[33] = 32'sd267;
        bias_rom_c4[34] = 32'sd349;
        bias_rom_c4[35] = -32'sd237;
        bias_rom_c4[36] = -32'sd164;
        bias_rom_c4[37] = 32'sd323;
        bias_rom_c4[38] = 32'sd234;
        bias_rom_c4[39] = 32'sd0;
        bias_rom_c5[0] = -32'sd1938;
        bias_rom_c5[1] = 32'sd161;
        bias_rom_c5[2] = -32'sd416;
        bias_rom_c5[3] = 32'sd0;
        bias_rom_c5[4] = -32'sd58;
        bias_rom_c5[5] = -32'sd12;
        bias_rom_c5[6] = -32'sd60;
        bias_rom_c5[7] = -32'sd167;
        bias_rom_c5[8] = 32'sd15;
        bias_rom_c5[9] = 32'sd62;
        bias_rom_c5[10] = 32'sd132;
        bias_rom_c5[11] = -32'sd149;
        bias_rom_c5[12] = 32'sd60;
        bias_rom_c5[13] = -32'sd37;
        bias_rom_c5[14] = 32'sd57;
        bias_rom_c5[15] = 32'sd95;
        bias_rom_c5[16] = 32'sd137;
        bias_rom_c5[17] = -32'sd42;
        bias_rom_c5[18] = -32'sd102;
        bias_rom_c5[19] = -32'sd137;
        bias_rom_c5[20] = -32'sd5;
        bias_rom_c5[21] = 32'sd33;
        bias_rom_c5[22] = -32'sd33;
        bias_rom_c5[23] = -32'sd145;
        bias_rom_c5[24] = 32'sd526;
        bias_rom_c5[25] = -32'sd60;
        bias_rom_c5[26] = -32'sd362;
        bias_rom_c5[27] = -32'sd289;
        bias_rom_c5[28] = -32'sd52;
        bias_rom_c5[29] = 32'sd90;
        bias_rom_c5[30] = -32'sd358;
        bias_rom_c5[31] = 32'sd198;
        bias_rom_c5[32] = -32'sd254;
        bias_rom_c5[33] = 32'sd164;
        bias_rom_c5[34] = -32'sd284;
        bias_rom_c5[35] = -32'sd108;
        bias_rom_c5[36] = 32'sd108;
        bias_rom_c5[37] = 32'sd181;
        bias_rom_c5[38] = 32'sd382;
        bias_rom_c5[39] = 32'sd0;
    end

    wire signed [31:0] scale_L0 = 32'sd88;
    wire signed [31:0] scale_L1 = 32'sd79;
    wire signed [31:0] scale_L2 = 32'sd100;
    wire signed [31:0] scale_L3 = 32'sd118;
    wire signed [31:0] scale_L4 = 32'sd0;

    // 현재 레이어의 ROM 시작 오프셋 (layer_base)
    wire [5:0] bias_layer_base = (ctrl_layer_cnt==0) ? 6'd0  :
                                 (ctrl_layer_cnt==1) ? 6'd1  :
                                 (ctrl_layer_cnt==2) ? 6'd4  :
                                 (ctrl_layer_cnt==3) ? 6'd24 : 6'd38;
    // 현재 iteration이 가리키는 ROM 인덱스 (out_valid 시점의 iter_cnt는 아직
    // 현재 iteration 값을 유지하고 있으므로 live 값 사용 가능)
    wire [5:0] bias_group = bias_layer_base + ctrl_iter_cnt;

    wire signed [31:0] cur_bias_c0 = bias_rom_c0[bias_group];
    wire signed [31:0] cur_bias_c1 = bias_rom_c1[bias_group];
    wire signed [31:0] cur_bias_c2 = bias_rom_c2[bias_group];
    wire signed [31:0] cur_bias_c3 = bias_rom_c3[bias_group];
    wire signed [31:0] cur_bias_c4 = bias_rom_c4[bias_group];
    wire signed [31:0] cur_bias_c5 = bias_rom_c5[bias_group];
    wire signed [31:0] cur_scale   = (ctrl_layer_cnt==0)?scale_L0 : (ctrl_layer_cnt==1)?scale_L1 : (ctrl_layer_cnt==2)?scale_L2 : (ctrl_layer_cnt==3)?scale_L3 : scale_L4;

    // ★ [결과 회수용] 내부 신호를 관찰용 출력으로 노출 (동작 영향 없음)
    assign dbg_layer_cnt = ctrl_layer_cnt;
    assign dbg_iter_cnt  = ctrl_iter_cnt;
    assign dbg_bias_c0   = cur_bias_c0;
    assign dbg_bias_c1   = cur_bias_c1;
    assign dbg_bias_c2   = cur_bias_c2;
    assign dbg_bias_c3   = cur_bias_c3;
    assign dbg_bias_c4   = cur_bias_c4;
    assign dbg_bias_c5   = cur_bias_c5;

    wire signed [31:0] round_offset = 32'sd16384; 
    wire signed [7:0] post_out_c0, post_out_c1, post_out_c2, post_out_c3, post_out_c4, post_out_c5;
    wire [5:0]        post_vld;

    Post_Processor u_post_c0 (.clk(clk), .rst_n(acc_rst_n), .i_vld(out_valid[0]), .i_last(1'b0), .o_vld(post_vld[0]), .o_last(), .psum_in(psum_out_c0), .bias_in(cur_bias_c0), .m_scale(cur_scale), .round_offset(round_offset), .out_int8(post_out_c0));
    Post_Processor u_post_c1 (.clk(clk), .rst_n(acc_rst_n), .i_vld(out_valid[1]), .i_last(1'b0), .o_vld(post_vld[1]), .o_last(), .psum_in(psum_out_c1), .bias_in(cur_bias_c1), .m_scale(cur_scale), .round_offset(round_offset), .out_int8(post_out_c1));
    Post_Processor u_post_c2 (.clk(clk), .rst_n(acc_rst_n), .i_vld(out_valid[2]), .i_last(1'b0), .o_vld(post_vld[2]), .o_last(), .psum_in(psum_out_c2), .bias_in(cur_bias_c2), .m_scale(cur_scale), .round_offset(round_offset), .out_int8(post_out_c2));
    Post_Processor u_post_c3 (.clk(clk), .rst_n(acc_rst_n), .i_vld(out_valid[3]), .i_last(1'b0), .o_vld(post_vld[3]), .o_last(), .psum_in(psum_out_c3), .bias_in(cur_bias_c3), .m_scale(cur_scale), .round_offset(round_offset), .out_int8(post_out_c3));
    Post_Processor u_post_c4 (.clk(clk), .rst_n(acc_rst_n), .i_vld(out_valid[4]), .i_last(1'b0), .o_vld(post_vld[4]), .o_last(), .psum_in(psum_out_c4), .bias_in(cur_bias_c4), .m_scale(cur_scale), .round_offset(round_offset), .out_int8(post_out_c4));
    Post_Processor u_post_c5 (.clk(clk), .rst_n(acc_rst_n), .i_vld(out_valid[5]), .i_last(1'b0), .o_vld(post_vld[5]), .o_last(), .psum_in(psum_out_c5), .bias_in(cur_bias_c5), .m_scale(cur_scale), .round_offset(round_offset), .out_int8(post_out_c5));

    // 5. 풀링 MUX 
    wire signed [7:0] pool_out_c0, pool_out_c1, pool_out_c2, pool_out_c3, pool_out_c4, pool_out_c5;
    wire [5:0]        pool_vld;
    wire [5:0] current_map_width = (ctrl_layer_cnt == 3'd0) ? 6'd28 : 6'd10; 

    MaxPool2D #(.DATA_WIDTH(8)) u_pool_c0 (.clk(clk), .rst_n(acc_rst_n), .map_width(current_map_width), .i_vld(post_vld[0]), .data_in(post_out_c0), .o_vld(pool_vld[0]), .data_out(pool_out_c0));
    MaxPool2D #(.DATA_WIDTH(8)) u_pool_c1 (.clk(clk), .rst_n(acc_rst_n), .map_width(current_map_width), .i_vld(post_vld[1]), .data_in(post_out_c1), .o_vld(pool_vld[1]), .data_out(pool_out_c1));
    MaxPool2D #(.DATA_WIDTH(8)) u_pool_c2 (.clk(clk), .rst_n(acc_rst_n), .map_width(current_map_width), .i_vld(post_vld[2]), .data_in(post_out_c2), .o_vld(pool_vld[2]), .data_out(pool_out_c2));
    MaxPool2D #(.DATA_WIDTH(8)) u_pool_c3 (.clk(clk), .rst_n(acc_rst_n), .map_width(current_map_width), .i_vld(post_vld[3]), .data_in(post_out_c3), .o_vld(pool_vld[3]), .data_out(pool_out_c3));
    MaxPool2D #(.DATA_WIDTH(8)) u_pool_c4 (.clk(clk), .rst_n(acc_rst_n), .map_width(current_map_width), .i_vld(post_vld[4]), .data_in(post_out_c4), .o_vld(pool_vld[4]), .data_out(pool_out_c4));
    MaxPool2D #(.DATA_WIDTH(8)) u_pool_c5 (.clk(clk), .rst_n(acc_rst_n), .map_width(current_map_width), .i_vld(post_vld[5]), .data_in(post_out_c5), .o_vld(pool_vld[5]), .data_out(pool_out_c5));

    wire is_pool_layer = (ctrl_layer_cnt == 3'd0 || ctrl_layer_cnt == 3'd1);
    
    wire [7:0] gb_in_c0 = is_pool_layer ? pool_out_c0 : post_out_c0;
    wire [7:0] gb_in_c1 = is_pool_layer ? pool_out_c1 : post_out_c1;
    wire [7:0] gb_in_c2 = is_pool_layer ? pool_out_c2 : post_out_c2;
    wire [7:0] gb_in_c3 = is_pool_layer ? pool_out_c3 : post_out_c3;
    wire [7:0] gb_in_c4 = is_pool_layer ? pool_out_c4 : post_out_c4;
    wire [7:0] gb_in_c5 = is_pool_layer ? pool_out_c5 : post_out_c5;
    wire [5:0] gb_i_vld = is_pool_layer ? pool_vld    : post_vld;


    wire [9:0] actual_gb_read_addr = ifmap_read_addr;

    // 1024 버퍼 내장
    Global_Buffer_1024 u_global_buf (
        .clk        (clk), .rst_n      (acc_rst_n), .i_vld      (gb_i_vld),
        .in_c0      (gb_in_c0), .in_c1      (gb_in_c1), .in_c2      (gb_in_c2),
        .in_c3      (gb_in_c3), .in_c4      (gb_in_c4), .in_c5      (gb_in_c5),
        .read_addr  (actual_gb_read_addr), 
        .out_c0     (gb_out_c0), .out_c1     (gb_out_c1), .out_c2     (gb_out_c2),
        .out_c3     (gb_out_c3), .out_c4     (gb_out_c4), .out_c5     (gb_out_c5)
    );

endmodule