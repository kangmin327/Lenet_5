`timescale 1ns / 1ps

// =================================================================
// Module: CNN_System_Top
// Function: 보드 배포용 최상위. PS(AXI-Lite 제어 + AXI-DMA 스트림)와
//           PL(가속기 + BRAM)을 연결한다.
//
//   PS ──AXI-Lite──> AXI_Lite_CtrlReg ──start/done/load_target──┐
//   PS ──AXI-Stream(DMA MM2S)──> Stream_To_BRAM_Writer ──write──┤
//                                                               │
//   BRAM 7개 (True Dual Port RAM)                               │
//     Port A = Writer가 기록                                    │
//     Port B = CNN_Accelerator_Top 이 읽음  <───────────────────┘
//
//  [클럭] 단일 PL 클럭 도메인 가정: s_axi_aclk = 스트림 클럭 = 가속기 클럭.
//         (AXI DMA도 동일 PL 클럭에 물릴 것. 다른 클럭이면 CDC 추가 필요)
//  [리셋] s_axi_aresetn(active-low)을 그대로 가속기 rst_n 으로 사용.
// =================================================================
module CNN_System_Top #(
    parameter DATA_WIDTH = 8,
    parameter PSUM_WIDTH = 32
)(
    // ---- 공통 클럭/리셋 (PL 클럭) ----
    input  wire                   aclk,
    input  wire                   aresetn,      // active-low

    // ================= AXI4-Lite Slave (제어) =================
    input  wire [5:0]             s_axi_awaddr,
    input  wire                   s_axi_awvalid,
    output wire                   s_axi_awready,
    input  wire [31:0]            s_axi_wdata,
    input  wire [3:0]             s_axi_wstrb,
    input  wire                   s_axi_wvalid,
    output wire                   s_axi_wready,
    output wire [1:0]             s_axi_bresp,
    output wire                   s_axi_bvalid,
    input  wire                   s_axi_bready,
    input  wire [5:0]             s_axi_araddr,
    input  wire                   s_axi_arvalid,
    output wire                   s_axi_arready,
    output wire [31:0]            s_axi_rdata,
    output wire [1:0]             s_axi_rresp,
    output wire                   s_axi_rvalid,
    input  wire                   s_axi_rready,

    // ================= AXI4-Stream Slave (DMA 데이터) =========
    input  wire [31:0]            s_axis_tdata,
    input  wire                   s_axis_tvalid,
    output wire                   s_axis_tready,
    input  wire                   s_axis_tlast
);

    // 가속기는 기존 그대로 active-low rst_n 사용
    wire clk   = aclk;
    wire rst_n = aresetn;

    // -------------------------------------------------------------
    // 제어 신호 (AXI-Lite <-> 가속기/Writer)
    // -------------------------------------------------------------
    wire        start_pulse;
    wire [2:0]  load_target;
    wire        acc_done;
    wire        load_busy;
    wire        acc_busy = ~acc_done & ~load_busy; // 간이 busy(확장 가능)

    // -------------------------------------------------------------
    // Writer -> BRAM Port A 쓰기 버스
    // -------------------------------------------------------------
    wire        in_we;
    wire [9:0]  in_waddr;
    wire [7:0]  in_wdata;
    wire [5:0]  w_we;
    wire [13:0] w_waddr;
    wire [7:0]  w_wdata;

    // -------------------------------------------------------------
    // 가속기 -> BRAM Port B 읽기 인터페이스
    // -------------------------------------------------------------
    wire [9:0]                    ifmap_read_addr;
    wire signed [DATA_WIDTH-1:0]  ifmap_raw0;
    wire [13:0]                   weight_read_addr;
    wire                          weight_read_en;
    wire signed [DATA_WIDTH-1:0]  weight_c0, weight_c1, weight_c2;
    wire signed [DATA_WIDTH-1:0]  weight_c3, weight_c4, weight_c5;

    wire signed [PSUM_WIDTH-1:0]  psum_out_c0, psum_out_c1, psum_out_c2;
    wire signed [PSUM_WIDTH-1:0]  psum_out_c3, psum_out_c4, psum_out_c5;
    wire [5:0]                    out_valid;

    // 결과 회수(Global Buffer 읽기) - 현재는 미사용/확장용으로 노출만 유지
    wire [7:0]                    gb_read_addr = 8'd0;
    wire signed [DATA_WIDTH-1:0]  gb_out_c0, gb_out_c1, gb_out_c2;
    wire signed [DATA_WIDTH-1:0]  gb_out_c3, gb_out_c4, gb_out_c5;

    // -------------------------------------------------------------
    // 가속기 관찰용 신호(결과 포착에 사용) + 포착된 10개 클래스 점수
    // -------------------------------------------------------------
    wire [2:0]                    dbg_layer_cnt;
    wire [4:0]                    dbg_iter_cnt;
    wire signed [PSUM_WIDTH-1:0]  dbg_bias_c0, dbg_bias_c1, dbg_bias_c2;
    wire signed [PSUM_WIDTH-1:0]  dbg_bias_c3, dbg_bias_c4, dbg_bias_c5;

    // Output(Layer4) 최종 점수 = psum_out + cur_bias (ReLU/Requant 없이 argmax 대상)
    reg signed [PSUM_WIDTH-1:0]   res [0:9];
    reg                           res_valid;
    integer                       ri;

    // 결과 포착: layer==4 에서 out_valid[0] 시, iter별로 6개+4개 = 10개 포착
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            res_valid <= 1'b0;
            for (ri = 0; ri < 10; ri = ri + 1) res[ri] <= 32'sd0;
        end else begin
            if (start_pulse) res_valid <= 1'b0;   // 새 실행 시작 시 클리어
            if (dbg_layer_cnt == 3'd4 && out_valid[0]) begin
                if (dbg_iter_cnt == 5'd0) begin
                    res[0] <= psum_out_c0 + dbg_bias_c0;
                    res[1] <= psum_out_c1 + dbg_bias_c1;
                    res[2] <= psum_out_c2 + dbg_bias_c2;
                    res[3] <= psum_out_c3 + dbg_bias_c3;
                    res[4] <= psum_out_c4 + dbg_bias_c4;
                    res[5] <= psum_out_c5 + dbg_bias_c5;
                end else if (dbg_iter_cnt == 5'd1) begin
                    res[6] <= psum_out_c0 + dbg_bias_c0;
                    res[7] <= psum_out_c1 + dbg_bias_c1;
                    res[8] <= psum_out_c2 + dbg_bias_c2;
                    res[9] <= psum_out_c3 + dbg_bias_c3;
                end
            end
            if (acc_done) res_valid <= 1'b1;       // done 시 결과 확정
        end
    end

    // 하드웨어 argmax (10개 signed 점수 중 최대값 인덱스)
    reg  [3:0] argmax_idx;
    reg signed [PSUM_WIDTH-1:0] argmax_val;
    integer ai;
    always @(*) begin
        argmax_idx = 4'd0;
        argmax_val = res[0];
        for (ai = 1; ai < 10; ai = ai + 1) begin
            if (res[ai] > argmax_val) begin
                argmax_val = res[ai];
                argmax_idx = ai[3:0];
            end
        end
    end

    // =============================================================
    // 1) AXI-Lite 제어 레지스터
    // =============================================================
    AXI_Lite_CtrlReg #(.ADDR_WIDTH(6)) u_ctrlreg (
        .s_axi_aclk(aclk), .s_axi_aresetn(aresetn),
        .s_axi_awaddr(s_axi_awaddr), .s_axi_awvalid(s_axi_awvalid), .s_axi_awready(s_axi_awready),
        .s_axi_wdata(s_axi_wdata), .s_axi_wstrb(s_axi_wstrb), .s_axi_wvalid(s_axi_wvalid), .s_axi_wready(s_axi_wready),
        .s_axi_bresp(s_axi_bresp), .s_axi_bvalid(s_axi_bvalid), .s_axi_bready(s_axi_bready),
        .s_axi_araddr(s_axi_araddr), .s_axi_arvalid(s_axi_arvalid), .s_axi_arready(s_axi_arready),
        .s_axi_rdata(s_axi_rdata), .s_axi_rresp(s_axi_rresp), .s_axi_rvalid(s_axi_rvalid), .s_axi_rready(s_axi_rready),
        .start_pulse(start_pulse), .load_target(load_target),
        .acc_done(acc_done), .acc_busy(acc_busy), .load_busy(load_busy),
        .result_valid(res_valid), .result_argmax(argmax_idx),
        .result0(res[0]), .result1(res[1]), .result2(res[2]), .result3(res[3]), .result4(res[4]),
        .result5(res[5]), .result6(res[6]), .result7(res[7]), .result8(res[8]), .result9(res[9])
    );

    // =============================================================
    // 2) Stream -> BRAM Writer
    // =============================================================
    Stream_To_BRAM_Writer u_writer (
        .aclk(aclk), .aresetn(aresetn),
        .s_axis_tdata(s_axis_tdata), .s_axis_tvalid(s_axis_tvalid),
        .s_axis_tready(s_axis_tready), .s_axis_tlast(s_axis_tlast),
        .load_target(load_target), .load_busy(load_busy),
        .in_we(in_we), .in_waddr(in_waddr), .in_wdata(in_wdata),
        .w_we(w_we), .w_waddr(w_waddr), .w_wdata(w_wdata)
    );

    // =============================================================
    // 3) BRAM 인스턴스 (True Dual Port RAM)
    //    Port A = Writer 기록 / Port B = 가속기 읽기
    //    ※ 합성 시 이 이름의 실제 Vivado IP가 바인딩됨.
    //
    //  [충돌 방지] 로드 중 Writer가 Port A로 주소 N을 쓰는 바로 그 사이클에
    //  놀고 있는 가속기가 Port B로 같은 주소를 읽으면, Vivado 시뮬 모델이
    //  read-while-write 충돌로 그 셀을 X로 만들어 버린다(특히 주소 0).
    //  실제 하드웨어에선 무해하지만 시뮬을 오염시키므로, "그 뱅크에 쓰기가
    //  일어나는 사이클에는 Port B 읽기 주소를 쓰기 주소의 비트반전(~addr)으로
    //  돌려" 같은 주소를 동시에 건드리지 않게 한다(~N != N 항상 성립).
    //  로드 중 가속기는 idle이라 이 우회 읽기값은 아무도 쓰지 않으므로 안전하고,
    //  연산 중에는 쓰기가 없어(we=0) 가속기의 정상 읽기 주소가 그대로 전달된다.
    // =============================================================
    wire [9:0]  in_addrb_muxed = in_we    ? ~in_waddr : ifmap_read_addr;
    wire [13:0] w0_addrb_muxed = w_we[0]  ? ~w_waddr  : weight_read_addr;
    wire [13:0] w1_addrb_muxed = w_we[1]  ? ~w_waddr  : weight_read_addr;
    wire [13:0] w2_addrb_muxed = w_we[2]  ? ~w_waddr  : weight_read_addr;
    wire [13:0] w3_addrb_muxed = w_we[3]  ? ~w_waddr  : weight_read_addr;
    wire [13:0] w4_addrb_muxed = w_we[4]  ? ~w_waddr  : weight_read_addr;
    wire [13:0] w5_addrb_muxed = w_we[5]  ? ~w_waddr  : weight_read_addr;

    // ---- 입력 이미지 BRAM ----
    input_bram u_input_bram (
        // Port A (write)
        .clka (clk), .wea(in_we), .addra(in_waddr), .dina(in_wdata), .douta(),
        // Port B (read by accelerator, 로드 중 충돌 회피 주소)
        .clkb (clk), .web(1'b0), .addrb(in_addrb_muxed), .dinb(8'd0), .doutb(ifmap_raw0)
    );

    // ---- 가중치 BRAM 6뱅크 ----
    weight_bram_c0 u_weight_bram_c0 (
        .clka(clk), .wea(w_we[0]), .addra(w_waddr), .dina(w_wdata), .douta(),
        .clkb(clk), .web(1'b0), .addrb(w0_addrb_muxed), .dinb(8'd0), .doutb(weight_c0));
    weight_bram_c1 u_weight_bram_c1 (
        .clka(clk), .wea(w_we[1]), .addra(w_waddr), .dina(w_wdata), .douta(),
        .clkb(clk), .web(1'b0), .addrb(w1_addrb_muxed), .dinb(8'd0), .doutb(weight_c1));
    weight_bram_c2 u_weight_bram_c2 (
        .clka(clk), .wea(w_we[2]), .addra(w_waddr), .dina(w_wdata), .douta(),
        .clkb(clk), .web(1'b0), .addrb(w2_addrb_muxed), .dinb(8'd0), .doutb(weight_c2));
    weight_bram_c3 u_weight_bram_c3 (
        .clka(clk), .wea(w_we[3]), .addra(w_waddr), .dina(w_wdata), .douta(),
        .clkb(clk), .web(1'b0), .addrb(w3_addrb_muxed), .dinb(8'd0), .doutb(weight_c3));
    weight_bram_c4 u_weight_bram_c4 (
        .clka(clk), .wea(w_we[4]), .addra(w_waddr), .dina(w_wdata), .douta(),
        .clkb(clk), .web(1'b0), .addrb(w4_addrb_muxed), .dinb(8'd0), .doutb(weight_c4));
    weight_bram_c5 u_weight_bram_c5 (
        .clka(clk), .wea(w_we[5]), .addra(w_waddr), .dina(w_wdata), .douta(),
        .clkb(clk), .web(1'b0), .addrb(w5_addrb_muxed), .dinb(8'd0), .doutb(weight_c5));


    // =============================================================
    // 4) CNN 가속기 (기존 검증된 모듈 그대로)
    // =============================================================
    CNN_Accelerator_Top #(
        .DATA_WIDTH(DATA_WIDTH), .PSUM_WIDTH(PSUM_WIDTH)
    ) u_acc (
        .clk(clk), .rst_n(rst_n), .start(start_pulse),
        .ifmap_read_addr(ifmap_read_addr), .ifmap_raw0(ifmap_raw0),
        .weight_read_addr(weight_read_addr), .weight_read_en(weight_read_en),
        .weight_c0(weight_c0), .weight_c1(weight_c1), .weight_c2(weight_c2),
        .weight_c3(weight_c3), .weight_c4(weight_c4), .weight_c5(weight_c5),
        .psum_out_c0(psum_out_c0), .psum_out_c1(psum_out_c1), .psum_out_c2(psum_out_c2),
        .psum_out_c3(psum_out_c3), .psum_out_c4(psum_out_c4), .psum_out_c5(psum_out_c5),
        .out_valid(out_valid),
        .gb_read_addr(gb_read_addr),
        .gb_out_c0(gb_out_c0), .gb_out_c1(gb_out_c1), .gb_out_c2(gb_out_c2),
        .gb_out_c3(gb_out_c3), .gb_out_c4(gb_out_c4), .gb_out_c5(gb_out_c5),
        .done(acc_done),
        .dbg_layer_cnt(dbg_layer_cnt), .dbg_iter_cnt(dbg_iter_cnt),
        .dbg_bias_c0(dbg_bias_c0), .dbg_bias_c1(dbg_bias_c1), .dbg_bias_c2(dbg_bias_c2),
        .dbg_bias_c3(dbg_bias_c3), .dbg_bias_c4(dbg_bias_c4), .dbg_bias_c5(dbg_bias_c5)
    );

endmodule