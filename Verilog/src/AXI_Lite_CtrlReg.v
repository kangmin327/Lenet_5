`timescale 1ns / 1ps

// =================================================================
// Module: AXI_Lite_CtrlReg
// Function: PS(ARM)가 가속기를 제어하는 AXI4-Lite 슬레이브 레지스터 뱅크.
//
//  [레지스터 맵] (word offset, 32bit)
//    0x00 CONTROL   (W)  : bit0 에 1을 쓰면 start_pulse 1-cycle 생성 (self-clear)
//    0x04 STATUS    (R)  : bit0=done(래치) bit1=load_busy bit2=acc_busy bit3=result_valid
//    0x08 LOAD_TARGET(RW): bits[2:0] 다음 DMA 스트림이 기록될 대상(0:input,1~6:weight)
//    0x0C RESULT_ARGMAX(R): bits[3:0]=예측 숫자(argmax), bit8=result_valid
//    0x10~0x34 RESULT0~9(R): Output 레이어 10개 클래스 최종점수(post-bias, signed 32bit)
//
//  [start] 원래 시뮬레이션 TB가 start 를 1-cycle 펄스로 준 것과 동일하게,
//          PS가 CONTROL bit0 에 1을 쓰면 여기서 1-cycle 펄스를 만들어 준다.
//  [done]  가속기 done 이 뜨면 STATUS에 래치, 다음 start 시 자동 클리어.
//  [결과]  done 시점에 상위(System_Top)가 포착한 10개 점수/argmax 를 읽기 전용 노출.
// =================================================================
module AXI_Lite_CtrlReg #(
    parameter ADDR_WIDTH = 6      // 64 byte 공간(레지스터 16개) - 결과 10개 포함
)(
    input  wire                   s_axi_aclk,
    input  wire                   s_axi_aresetn,   // active-low

    // ---- Write Address ----
    input  wire [ADDR_WIDTH-1:0]  s_axi_awaddr,
    input  wire                   s_axi_awvalid,
    output reg                    s_axi_awready,
    // ---- Write Data ----
    input  wire [31:0]            s_axi_wdata,
    input  wire [3:0]             s_axi_wstrb,
    input  wire                   s_axi_wvalid,
    output reg                    s_axi_wready,
    // ---- Write Response ----
    output reg  [1:0]             s_axi_bresp,
    output reg                    s_axi_bvalid,
    input  wire                   s_axi_bready,
    // ---- Read Address ----
    input  wire [ADDR_WIDTH-1:0]  s_axi_araddr,
    input  wire                   s_axi_arvalid,
    output reg                    s_axi_arready,
    // ---- Read Data ----
    output reg  [31:0]            s_axi_rdata,
    output reg  [1:0]             s_axi_rresp,
    output reg                    s_axi_rvalid,
    input  wire                   s_axi_rready,

    // ---- 가속기/Writer 연동 ----
    output reg                    start_pulse,     // 1-cycle
    output wire [2:0]             load_target,
    input  wire                   acc_done,        // 가속기 done
    input  wire                   acc_busy,        // 가속기 동작 중
    input  wire                   load_busy,       // Stream Writer 기록 중

    // ---- 결과 회수 (읽기 전용) ----
    input  wire                   result_valid,        // 결과 유효(포착 완료)
    input  wire [3:0]             result_argmax,       // 예측 숫자 0~9
    input  wire signed [31:0]     result0, result1, result2, result3, result4,
    input  wire signed [31:0]     result5, result6, result7, result8, result9
);

    // 내부 레지스터
    reg [2:0]  reg_load_target;
    reg        done_latched;

    assign load_target = reg_load_target;

    // -------------------------------------------------------------
    // Write 채널 핸드셰이크
    // -------------------------------------------------------------
    reg aw_hs, w_hs;   // 주소/데이터 수신 완료 플래그
    wire write_commit = aw_hs & w_hs;

    always @(posedge s_axi_aclk or negedge s_axi_aresetn) begin
        if (!s_axi_aresetn) begin
            s_axi_awready <= 1'b0;
            s_axi_wready  <= 1'b0;
            aw_hs         <= 1'b0;
            w_hs          <= 1'b0;
        end else begin
            // 주소 수락
            if (s_axi_awvalid && !aw_hs) begin
                s_axi_awready <= 1'b1;
                aw_hs         <= 1'b1;
            end else begin
                s_axi_awready <= 1'b0;
            end
            // 데이터 수락
            if (s_axi_wvalid && !w_hs) begin
                s_axi_wready <= 1'b1;
                w_hs         <= 1'b1;
            end else begin
                s_axi_wready <= 1'b0;
            end
            // 커밋 완료되면 플래그 클리어
            if (write_commit && s_axi_bvalid && s_axi_bready) begin
                aw_hs <= 1'b0;
                w_hs  <= 1'b0;
            end
        end
    end

    // 래치된 주소 (word offset)
    reg [ADDR_WIDTH-1:0] awaddr_q;
    always @(posedge s_axi_aclk) begin
        if (s_axi_awvalid && !aw_hs) awaddr_q <= s_axi_awaddr;
    end

    // -------------------------------------------------------------
    // 레지스터 쓰기 + start_pulse / done 래치
    // -------------------------------------------------------------
    always @(posedge s_axi_aclk or negedge s_axi_aresetn) begin
        if (!s_axi_aresetn) begin
            reg_load_target <= 3'd0;
            start_pulse     <= 1'b0;
            done_latched    <= 1'b0;
        end else begin
            // start_pulse 는 기본 0 (1-cycle 유지)
            start_pulse <= 1'b0;

            // 쓰기 커밋 시점에 주소별 처리
            if (write_commit && !s_axi_bvalid) begin
                case (awaddr_q[ADDR_WIDTH-1:2])   // word 단위
                    2'd0: begin // CONTROL
                        if (s_axi_wdata[0]) begin
                            start_pulse  <= 1'b1;   // 1-cycle start
                            done_latched <= 1'b0;   // 새 실행 시작 -> done 클리어
                        end
                    end
                    2'd2: begin // LOAD_TARGET
                        reg_load_target <= s_axi_wdata[2:0];
                    end
                    default: ; // STATUS(RO), SCRATCH 등은 무시/확장 여지
                endcase
            end

            // done 래치: 가속기 done 상승 시 유지
            if (acc_done) done_latched <= 1'b1;
        end
    end

    // Write Response
    always @(posedge s_axi_aclk or negedge s_axi_aresetn) begin
        if (!s_axi_aresetn) begin
            s_axi_bvalid <= 1'b0;
            s_axi_bresp  <= 2'b00;
        end else begin
            if (write_commit && !s_axi_bvalid) begin
                s_axi_bvalid <= 1'b1;
                s_axi_bresp  <= 2'b00; // OKAY
            end else if (s_axi_bvalid && s_axi_bready) begin
                s_axi_bvalid <= 1'b0;
            end
        end
    end

    // -------------------------------------------------------------
    // Read 채널
    // -------------------------------------------------------------
    reg [ADDR_WIDTH-1:0] araddr_q;
    always @(posedge s_axi_aclk or negedge s_axi_aresetn) begin
        if (!s_axi_aresetn) begin
            s_axi_arready <= 1'b0;
            s_axi_rvalid  <= 1'b0;
            s_axi_rresp   <= 2'b00;
            s_axi_rdata   <= 32'd0;
            araddr_q      <= {ADDR_WIDTH{1'b0}};
        end else begin
            // 주소 수락
            if (s_axi_arvalid && !s_axi_arready && !s_axi_rvalid) begin
                s_axi_arready <= 1'b1;
                araddr_q      <= s_axi_araddr;
            end else begin
                s_axi_arready <= 1'b0;
            end

            // 읽기 데이터 반환
            if (s_axi_arready) begin
                s_axi_rvalid <= 1'b1;
                s_axi_rresp  <= 2'b00; // OKAY
                case (araddr_q[ADDR_WIDTH-1:2])   // word index 0..15
                    4'd0:  s_axi_rdata <= 32'd0;                                   // CONTROL(읽으면 0)
                    4'd1:  s_axi_rdata <= {28'd0, result_valid, acc_busy, load_busy, done_latched}; // STATUS
                    4'd2:  s_axi_rdata <= {29'd0, reg_load_target};                // LOAD_TARGET
                    4'd3:  s_axi_rdata <= {23'd0, result_valid, 4'd0, result_argmax}; // ARGMAX(+valid at bit8)
                    4'd4:  s_axi_rdata <= result0;                                 // RESULT0
                    4'd5:  s_axi_rdata <= result1;
                    4'd6:  s_axi_rdata <= result2;
                    4'd7:  s_axi_rdata <= result3;
                    4'd8:  s_axi_rdata <= result4;
                    4'd9:  s_axi_rdata <= result5;
                    4'd10: s_axi_rdata <= result6;
                    4'd11: s_axi_rdata <= result7;
                    4'd12: s_axi_rdata <= result8;
                    4'd13: s_axi_rdata <= result9;                                 // RESULT9 (0x34)
                    default: s_axi_rdata <= 32'd0;
                endcase
            end else if (s_axi_rvalid && s_axi_rready) begin
                s_axi_rvalid <= 1'b0;
            end
        end
    end

endmodule