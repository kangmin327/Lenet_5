`timescale 1ns / 1ps

// =================================================================
// Module: PSUM_BUFFER
// Function: PE Array 하단에서 나오는 "부분합(partial sum)"을 채널(뱅크)별
//           FIFO에 저장했다가, 다음 phase 때 위(roof)로 다시 흘려보내
//           누적 덧셈이 이어지게 하는 버퍼.
//
//   [핵심 동작]
//     - phase 0        : pop 없음(위에서 0이 들어옴) -> 첫 부분합만 push
//     - phase 1..N-1   : 이전 phase 값을 pop 해서 위로 올리고(누적),
//                        새로 계산된 부분합을 다시 push
//     - phase N(마지막) : 이전 phase 값을 pop 하지만, 이때 나온 최종 결과는
//                        Post_Processor로 바로 소비되므로 push 하지 않는다.
//
//   [쓰레기(garbage) 제거]  ★ 질문자님 요구사항 ★
//     PE Array를 통과해 내려온 유효신호 i_vld(=array_vld_bottom)는
//     Controller의 base_valid(pixel_x<=max_x && pixel_y<=max_y)에서 유래한다.
//     즉 슬라이딩 윈도우가 경계를 벗어난 "노란색 쓰레기 픽셀"은 i_vld=0 이므로
//     wr_en 이 0이 되어 FIFO에 저장되지 않는다.
//     또한 마지막 phase(i_last=1)의 값은 최종 출력이라 push하면 안 되므로 제외한다.
//        => wr_en = i_vld & ~i_last
//
//   [읽기 타이밍]
//     Controller의 pop_en(위쪽으로 올릴 부분합 요청)을 rd_en으로 사용한다.
//     FIFO(표준 모드, First-Word-Fall-Through 아님)는 rd_en 인가 후 "1클럭 뒤"에
//     dout이 나오며, 상위(CNN_Accelerator_Top)에서 pop_en을 1클럭 지연시킨
//     pop_en_d로 roof_in을 게이팅하므로 타이밍이 정확히 맞는다.
//        rd_en(=pop_en) @T  ->  dout 확정 @T+1  ->  pop_en_d[c] @T+1 로 사용
//
//   [BRAM/FIFO 통일]  ★ 질문자님 요구사항 ★
//     예전처럼 reg 배열로 FIFO를 추론(infer)하면 합성 단계에서 문제가 생겼으므로,
//     이 모듈은 6개 채널 모두 Vivado IP Catalog로 생성한 FIFO Generator IP
//     (module name = psum_fifo)를 인스턴스화한다.
//     (IP 설정: Native / Common Clock Block RAM / Standard(Non-FWFT) /
//      Sync Reset(srst) / Write Width=32 / Write Depth=1024)
//
//   [연속추론] rst_n 에는 상위의 acc_rst_n 이 연결되어 start 마다 초기화된다.
//     FIFO Generator의 동기 리셋(srst)은 몇 클럭 안정적으로 유지되는 편이
//     안전하므로, 아래 리셋 스트레처로 rst_n 이 내려간 뒤 몇 클럭 동안
//     srst 를 유지한다. (start 직후 LOAD_WEIGHT 구간이라 FIFO는 idle -> 안전)
//
//   [오버/언더플로우] 설계상 phase당 push 개수와 pop 개수가 균형을 이루고
//     (phase0: push만, 중간: push=pop, 마지막: pop만) 최대 저장량(<=784)이
//     depth(1024)보다 작으므로 full/empty는 사용하지 않는다.
// =================================================================
module PSUM_BUFFER #(
    parameter PSUM_WIDTH = 32,
    parameter FIFO_DEPTH = 1024   // 인터페이스 호환용(실제 깊이는 IP 설정으로 고정)
)(
    input  wire                          clk,
    input  wire                          rst_n,     // 상위 acc_rst_n (start마다 리셋)

    input  wire [5:0]                    pop_en,    // 채널별 pop 요청 (Controller)
    input  wire [5:0]                    i_vld,     // 채널별 유효(=array_vld_bottom)
    input  wire [5:0]                    i_last,    // 채널별 마지막 phase(=array_last_bottom)

    input  wire signed [PSUM_WIDTH-1:0]  psum_in_c0,
    input  wire signed [PSUM_WIDTH-1:0]  psum_in_c1,
    input  wire signed [PSUM_WIDTH-1:0]  psum_in_c2,
    input  wire signed [PSUM_WIDTH-1:0]  psum_in_c3,
    input  wire signed [PSUM_WIDTH-1:0]  psum_in_c4,
    input  wire signed [PSUM_WIDTH-1:0]  psum_in_c5,

    output wire signed [PSUM_WIDTH-1:0]  psum_out_c0,
    output wire signed [PSUM_WIDTH-1:0]  psum_out_c1,
    output wire signed [PSUM_WIDTH-1:0]  psum_out_c2,
    output wire signed [PSUM_WIDTH-1:0]  psum_out_c3,
    output wire signed [PSUM_WIDTH-1:0]  psum_out_c4,
    output wire signed [PSUM_WIDTH-1:0]  psum_out_c5
);

    // -------------------------------------------------------------
    // 리셋 스트레처: rst_n(=acc_rst_n)이 내려가면 srst를 몇 클럭 유지
    //   - rst_n=0 이면 즉시(async) 3'b111 로드 -> srst 유지
    //   - rst_n=1 이면 111 -> 110 -> 100 -> 000 으로 3클럭 더 유지 후 해제
    //   FIFO Generator(공용 클럭)의 동기 리셋에 안정적인 폭을 보장한다.
    // -------------------------------------------------------------
    reg [2:0] rst_stretch;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) rst_stretch <= 3'b111;
        else        rst_stretch <= {rst_stretch[1:0], 1'b0};
    end
    wire fifo_srst = |rst_stretch;   // 리셋 구간 동안 1 (동기 리셋 신호)

    // -------------------------------------------------------------
    // 입출력 신호를 배열로 묶어 6채널을 generate로 인스턴스화
    // -------------------------------------------------------------
    wire signed [PSUM_WIDTH-1:0] din  [0:5];
    wire signed [PSUM_WIDTH-1:0] dout [0:5];

    assign din[0] = psum_in_c0;
    assign din[1] = psum_in_c1;
    assign din[2] = psum_in_c2;
    assign din[3] = psum_in_c3;
    assign din[4] = psum_in_c4;
    assign din[5] = psum_in_c5;

    assign psum_out_c0 = dout[0];
    assign psum_out_c1 = dout[1];
    assign psum_out_c2 = dout[2];
    assign psum_out_c3 = dout[3];
    assign psum_out_c4 = dout[4];
    assign psum_out_c5 = dout[5];

    genvar gi;
    generate
        for (gi = 0; gi < 6; gi = gi + 1) begin : g_psum_fifo
            // ★ 쓰레기 제거 + 마지막 phase 제외
            //   유효 픽셀(i_vld=1)이면서 마지막 phase(i_last=1)가 아닐 때만 push
            wire wr_en = i_vld[gi] & ~i_last[gi];
            // pop 요청 그대로 read enable (표준 FIFO: dout은 1클럭 뒤 확정)
            wire rd_en = pop_en[gi];

            // Vivado IP Catalog에서 생성한 FIFO Generator IP
            //   (module name = psum_fifo, 공용 클럭 / 동기 리셋 / 표준 읽기)
            //   width=32, depth=1024
            psum_fifo u_fifo (
                .clk   (clk),
                .srst  (fifo_srst),
                .din   (din[gi]),
                .wr_en (wr_en),
                .rd_en (rd_en),
                .dout  (dout[gi]),
                .full  (),          // 설계상 오버플로우 발생 안 함 -> 미사용
                .empty ()           // 설계상 언더플로우 발생 안 함 -> 미사용
            );
        end
    endgenerate

endmodule
