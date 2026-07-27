`timescale 1ns / 1ps

// =================================================================
// Module: tb_CNN_System_Top
// Function: 옵션2(AXI-DMA 스트림 + AXI-Lite 제어) 전체 경로 검증 (단일 이미지).
//   1) 6개 가중치 뱅크를 스트림으로 로드
//   2) 입력 이미지(32x32 padded)를 스트림으로 로드
//   3) AXI-Lite CONTROL 에 start 기록
//   4) STATUS 의 done 폴링
//   5) 레이어별 PSUM/POOL 로그를 찍어 C 골든레퍼런스와 대조 + 최종 결과 회수
//
//  ★ [IP 버전 대응 수정]
//    - 기존 8bit 스트림(reg [7:0] tdata)은 현재 32bit Writer 와 안 맞으므로,
//      tb_multi32 와 동일하게 32bit(4byte/beat, 리틀엔디언) 패킹 전송으로 교체.
//    - 이제 메모리는 실제 IP(input_bram / weight_bram_cX / gbuf_bram / psum_fifo)로
//      동작하므로, 예전에 같이 컴파일하던 bram_sim_models.v 는 사용하지 않는다.
//      (behavioral 스텁을 함께 넣으면 IP 모듈명과 충돌하니 sim 소스에서 제외할 것)
//    - Behavioral Simulation 을 돌리면 IP 시뮬 모델이 자동으로 함께 컴파일된다.
//    NOTE: $display logs must be English only.
// =================================================================
module tb_CNN_System_Top();

    parameter DATA_WIDTH = 8;
    parameter PSUM_WIDTH = 32;
    parameter LOG_LIMIT  = 20;

    reg aclk;
    reg aresetn;

    // AXI-Lite
    reg  [5:0]  awaddr;  reg awvalid;  wire awready;
    reg  [31:0] wdata;   reg wvalid;   wire wready;   reg [3:0] wstrb;
    wire [1:0]  bresp;   wire bvalid;  reg bready;
    reg  [5:0]  araddr;  reg arvalid;  wire arready;
    wire [31:0] rdata;   wire [1:0] rresp; wire rvalid; reg rready;

    // AXI-Stream (★ 32bit 로 변경)
    reg  [31:0] tdata;   reg tvalid;   wire tready;   reg tlast;

    // DUT
    CNN_System_Top #(.DATA_WIDTH(DATA_WIDTH), .PSUM_WIDTH(PSUM_WIDTH)) uut (
        .aclk(aclk), .aresetn(aresetn),
        .s_axi_awaddr(awaddr), .s_axi_awvalid(awvalid), .s_axi_awready(awready),
        .s_axi_wdata(wdata), .s_axi_wstrb(wstrb), .s_axi_wvalid(wvalid), .s_axi_wready(wready),
        .s_axi_bresp(bresp), .s_axi_bvalid(bvalid), .s_axi_bready(bready),
        .s_axi_araddr(araddr), .s_axi_arvalid(arvalid), .s_axi_arready(arready),
        .s_axi_rdata(rdata), .s_axi_rresp(rresp), .s_axi_rvalid(rvalid), .s_axi_rready(rready),
        .s_axis_tdata(tdata), .s_axis_tvalid(tvalid), .s_axis_tready(tready), .s_axis_tlast(tlast)
    );

    // 클럭
    initial begin aclk = 0; forever #5 aclk = ~aclk; end

    // 로드용 데이터 메모리 (파일에서 읽음)
    reg [7:0] wmem0 [0:16383]; reg [7:0] wmem1 [0:16383]; reg [7:0] wmem2 [0:16383];
    reg [7:0] wmem3 [0:16383]; reg [7:0] wmem4 [0:16383]; reg [7:0] wmem5 [0:16383];
    reg [7:0] imem  [0:1023];

    // -------------------------------------------------------------
    // AXI-Lite Write 1회 (32bit)
    // -------------------------------------------------------------
    task axil_write(input [5:0] addr, input [31:0] data);
        begin
            @(posedge aclk);
            awaddr <= addr; awvalid <= 1'b1;
            wdata  <= data; wvalid  <= 1'b1; wstrb <= 4'hF;
            bready <= 1'b1;
            // awready/wready 수락 대기
            wait (awready); wait (wready);
            @(posedge aclk);
            awvalid <= 1'b0; wvalid <= 1'b0;
            // 응답 대기
            wait (bvalid);
            @(posedge aclk);
            bready <= 1'b0;
        end
    endtask

    // -------------------------------------------------------------
    // AXI-Lite Read 1회 -> data
    // -------------------------------------------------------------
    task axil_read(input [5:0] addr, output [31:0] data);
        begin
            @(posedge aclk);
            araddr <= addr; arvalid <= 1'b1; rready <= 1'b1;
            wait (arready);
            @(posedge aclk);
            arvalid <= 1'b0;
            wait (rvalid);
            data = rdata;
            @(posedge aclk);
            rready <= 1'b0;
        end
    endtask

    // -------------------------------------------------------------
    // 소스 바이트 취득 (sel: 0=imem, 1..6=wmem0..5)
    // -------------------------------------------------------------
    function [7:0] get_byte(input integer sel, input integer k);
        begin
            case (sel)
                0: get_byte = imem[k];
                1: get_byte = wmem0[k]; 2: get_byte = wmem1[k]; 3: get_byte = wmem2[k];
                4: get_byte = wmem3[k]; 5: get_byte = wmem4[k]; 6: get_byte = wmem5[k];
                default: get_byte = 8'd0;
            endcase
        end
    endfunction

    // -------------------------------------------------------------
    // 32bit 스트림 전송: length(바이트)를 4바이트씩 리틀엔디언 패킹.
    //  4의 배수가 아니면 마지막 beat 남는 바이트는 0으로 패딩.
    //  target: 0=input, 1~6=weight bank / sel: 0=imem,1..6=wmem0..5
    // -------------------------------------------------------------
    task load_stream32(input [2:0] target, input integer sel, input integer length);
        integer bi; integer nbeat; reg [31:0] w;
        begin
            // 대상 레지스터 설정 (LOAD_TARGET = 0x8)
            axil_write(6'h8, {29'd0, target});
            @(posedge aclk);
            nbeat = (length + 3) / 4;   // 4바이트 정렬(올림)
            for (bi = 0; bi < nbeat; bi = bi + 1) begin
                w[7:0]   = (bi*4+0 < length) ? get_byte(sel, bi*4+0) : 8'd0;
                w[15:8]  = (bi*4+1 < length) ? get_byte(sel, bi*4+1) : 8'd0;
                w[23:16] = (bi*4+2 < length) ? get_byte(sel, bi*4+2) : 8'd0;
                w[31:24] = (bi*4+3 < length) ? get_byte(sel, bi*4+3) : 8'd0;
                tdata  <= w;
                tvalid <= 1'b1;
                tlast  <= (bi == nbeat-1);
                @(posedge aclk);
                while (!tready) @(posedge aclk); // backpressure 대비
            end
            tvalid <= 1'b0; tlast <= 1'b0;
            @(posedge aclk);
            // [진단] 이 뱅크에 실제로 스트리밍한 데이터의 처음/마지막 값 출력
            $display("[LOAD] target=%0d done: %0d bytes, first=%02x last=%02x",
                     target, length, get_byte(sel, 0), get_byte(sel, length-1));
        end
    endtask

    // -------------------------------------------------------------
    // 메인 시퀀스
    // -------------------------------------------------------------
    reg [31:0] status;
    reg [31:0] rd;
    initial begin
        // 파일 로드 (경로는 사용자 환경에 맞게)
        $readmemh("C:/A/Lenet_Data/ifmap_hex.txt", imem);
        $readmemh("C:/A/Lenet_Data/weight_c0.txt", wmem0);
        $readmemh("C:/A/Lenet_Data/weight_c1.txt", wmem1);
        $readmemh("C:/A/Lenet_Data/weight_c2.txt", wmem2);
        $readmemh("C:/A/Lenet_Data/weight_c3.txt", wmem3);
        $readmemh("C:/A/Lenet_Data/weight_c4.txt", wmem4);
        $readmemh("C:/A/Lenet_Data/weight_c5.txt", wmem5);

        // [진단] 파일이 실제로 로드됐는지 확인 (X면 파일 경로/존재 문제)
        $display("[CHK] imem[0]=%02x imem[1]=%02x", imem[0], imem[1]);
        $display("[CHK] wmem0[0]=%02x wmem0[1]=%02x wmem0[2]=%02x", wmem0[0], wmem0[1], wmem0[2]);
        $display("[CHK] wmem5[0]=%02x wmem5[10322]=%02x", wmem5[0], wmem5[10322]);

        // 초기값
        awaddr=0; awvalid=0; wdata=0; wvalid=0; wstrb=0; bready=0;
        araddr=0; arvalid=0; rready=0;
        tdata=0; tvalid=0; tlast=0;
        aresetn = 0;
        #50; aresetn = 1; #20;

        $display("=================================================");
        $display("[SYSTEM] Option2 (DMA-Stream + AXI-Lite) Verification");
        $display("=================================================");

        // 1) 가중치 6뱅크 로드 (target 1~6) - 32bit 스트림
        $display("[LOAD] Streaming 6 weight banks (10323 bytes each)...");
        load_stream32(3'd1, 1, 10323);
        load_stream32(3'd2, 2, 10323);
        load_stream32(3'd3, 3, 10323);
        load_stream32(3'd4, 4, 10323);
        load_stream32(3'd5, 5, 10323);
        load_stream32(3'd6, 6, 10323);

        // 2) 입력 이미지 로드 (target 0) - 32bit 스트림
        $display("[LOAD] Streaming input image (1024 bytes)...");
        load_stream32(3'd0, 0, 1024);

        $display("[LOAD] All memories streamed. Running accelerator to verify...");

        // 3) start (CONTROL=0x0, bit0=1)
        $display("[CTRL] Writing START...");
        axil_write(6'h0, 32'h0000_0001);
        tb_running = 1'b1;   // 파형 ASCII 상태표시용: 연산 시작

        // 4) done 폴링 (STATUS=0x4, bit0)
        status = 0;
        while (status[0] == 1'b0) begin
            #1000;
            axil_read(6'h04, status);
        end

        $display("\n=================================================");
        $display("[SUCCESS] STATUS.done asserted. Inference finished!");
        $display("=================================================");

        // 5) 결과 회수: RESULT0~9 (0x10~0x34), ARGMAX (0x0C)
        $display("[RESULT] Output scores (post-bias, PS reads via AXI-Lite):");
        axil_read(6'h10, rd); $display("[RESULT] class 0 : %0d", $signed(rd));
        axil_read(6'h14, rd); $display("[RESULT] class 1 : %0d", $signed(rd));
        axil_read(6'h18, rd); $display("[RESULT] class 2 : %0d", $signed(rd));
        axil_read(6'h1C, rd); $display("[RESULT] class 3 : %0d", $signed(rd));
        axil_read(6'h20, rd); $display("[RESULT] class 4 : %0d", $signed(rd));
        axil_read(6'h24, rd); $display("[RESULT] class 5 : %0d", $signed(rd));
        axil_read(6'h28, rd); $display("[RESULT] class 6 : %0d", $signed(rd));
        axil_read(6'h2C, rd); $display("[RESULT] class 7 : %0d", $signed(rd));
        axil_read(6'h30, rd); $display("[RESULT] class 8 : %0d", $signed(rd));
        axil_read(6'h34, rd); $display("[RESULT] class 9 : %0d", $signed(rd));
        axil_read(6'h0C, rd);
        $display("[RESULT] >>> Predicted digit (HW argmax) = %0d (valid=%0d)", rd[3:0], rd[8]);
        $display("=================================================\n");
        #100;
        $finish;
    end

    // 타임아웃
    initial begin
        #20000000;
        $display("[ERROR] Timeout!");
        $finish;
    end

    // -------------------------------------------------------------
    // 기존과 동일한 PSUM/POOL 로그 (C 골든레퍼런스 대조용)
    //  경로: uut.u_acc.*  (System_Top 안의 가속기 인스턴스명 u_acc)
    // -------------------------------------------------------------
    wire [2:0] layer_sniff      = uut.u_acc.u_ctrl.layer_cnt;
    wire [5:0] out_valid_sniff  = uut.u_acc.out_valid;
    wire signed [PSUM_WIDTH-1:0] psum0_sniff = uut.u_acc.psum_out_c0;
    wire gb_valid_sniff         = uut.u_acc.gb_i_vld[0];
    wire signed [7:0] gb_data_sniff = uut.u_acc.gb_in_c0;

    // -------------------------------------------------------------
    // ★ 파형창용 ASCII 상태 표시
    //   파형에서 이 신호(state_ascii)를 우클릭 -> Radix -> ASCII 로 보면
    //   지금이 어떤 단계인지(로드/연산 몇 레이어) 글자로 보인다.
    //   - RESET / LOAD_INPUT / LOAD_W0~W5 / CONV1 / CONV2 / CONV5 / FC6 / OUTPUT / DONE / IDLE
    // -------------------------------------------------------------
    reg tb_running = 1'b0;                 // START 이후 1 (연산 단계)
    reg        sim_done = 0;               // done이 한 번 뜨면 계속 1로 유지(래치)
    wire        load_busy_s = uut.load_busy;
    wire [2:0]  load_tgt_s  = uut.load_target;
    reg [8*10:1] state_ascii;              // 10글자 문자열

    always @(*) begin
        if (!aresetn)              state_ascii = "RESET     ";
        else if (load_busy_s) begin
            case (load_tgt_s)
                3'd0:    state_ascii = "LOAD_INPUT";
                3'd1:    state_ascii = "LOAD_W0   ";
                3'd2:    state_ascii = "LOAD_W1   ";
                3'd3:    state_ascii = "LOAD_W2   ";
                3'd4:    state_ascii = "LOAD_W3   ";
                3'd5:    state_ascii = "LOAD_W4   ";
                3'd6:    state_ascii = "LOAD_W5   ";
                default: state_ascii = "LOAD_?    ";
            endcase
        end
        // ★ done은 펄스라 곧 사라지고 layer_cnt가 0으로 리셋되므로, 래치된 sim_done을
        //   써야 OUTPUT 다음에 DONE으로 남고 CONV1로 되돌아가 보이지 않는다.
        //   sim_done은 레지스터라 한 클럭 늦으므로, done 펄스가 뜨는 그 순간도 함께 봐서
        //   1클럭 CONV1 잔상까지 없앤다.
        else if (sim_done || uut.u_acc.done) state_ascii = "DONE      ";
        else if (tb_running) begin
            case (layer_sniff)
                3'd0:    state_ascii = "CONV1     ";
                3'd1:    state_ascii = "CONV2     ";
                3'd2:    state_ascii = "CONV5     ";
                3'd3:    state_ascii = "FC6       ";
                3'd4:    state_ascii = "OUTPUT    ";
                default: state_ascii = "COMPUTE   ";
            endcase
        end
        else                       state_ascii = "IDLE      ";
    end

    reg [2:0]  prev_layer = 3'd7;
    reg [31:0] psum_cnt = 0;
    reg [31:0] post_cnt = 0;

    always @(posedge aclk) begin
        if (aresetn && !sim_done) begin
            if (uut.u_acc.done) sim_done <= 1;

            if (layer_sniff != prev_layer && !uut.u_acc.done) begin
                $display("\n=================================================");
                if (layer_sniff == 0) $display("[INFO] Starting Layer 0 (Conv1) Calculation...");
                if (layer_sniff == 1) $display("[INFO] Starting Layer 1 (Conv2) Calculation...");
                if (layer_sniff == 2) $display("[INFO] Starting Layer 2 (Conv5) Calculation...");
                if (layer_sniff == 3) $display("[INFO] Starting Layer 3 (FC6) Calculation...");
                if (layer_sniff == 4) $display("[INFO] Starting Layer 4 (Output) Calculation...");
                $display("=================================================\n");
                prev_layer <= layer_sniff;
                psum_cnt <= 0;
                post_cnt <= 0;
            end

            if (out_valid_sniff[0]) begin
                if (psum_cnt < LOG_LIMIT) begin
                    if (layer_sniff != 4 || (layer_sniff == 4 && psum_cnt < 2))
                        $display("[LAYER %0d] PSUM [%0d] : %d", layer_sniff, psum_cnt, psum0_sniff);
                end
                psum_cnt <= psum_cnt + 1;
            end

            if (gb_valid_sniff) begin
                if (post_cnt < LOG_LIMIT) begin
                    if (layer_sniff != 4)
                        $display("[LAYER %0d] POST/POOL [%0d] : %d", layer_sniff, post_cnt, gb_data_sniff);
                end
                post_cnt <= post_cnt + 1;
            end
        end
    end

endmodule
