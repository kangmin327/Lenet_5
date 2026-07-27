`timescale 1ns / 1ps

// =================================================================
// Module: Stream_To_BRAM_Writer  (32-bit stream version)
// Function: PS -> AXI DMA(MM2S) -> AXI4-Stream(32bit) 로 들어온 데이터를
//           load_target 이 가리키는 BRAM Port A 에 주소를 0부터 증가시키며 써 넣음.
//
//  [8bit -> 32bit standard change]
//   - DMA MM2S Stream Data Width 를 32bit(표준)로 사용.
//   - 1 beat = 4 byte 이므로, 한 beat 를 4개의 연속 주소(byte 단위)로 풀어서 기록.
//   - BRAM 은 기존과 동일하게 8bit x N 유지(가속기 읽기 로직 무변경)라서
//     여기서 4개 사이클에 나눠 1바이트씩 쓴다. 쓰는 동안 tready 를 내려 backpressure.
//   - 리틀엔디언: tdata[7:0] 이 가장 낮은 주소.
//
//  [target mapping]
//     0        -> input_bram        (1024 x 8,  addr 10bit)
//     1 ~ 6    -> weight_bram_c0~c5 (16384 x 8, addr 14bit)
// =================================================================
module Stream_To_BRAM_Writer (
    input  wire        aclk,
    input  wire        aresetn,      // active-low reset (AXI 관례)

    // [AXI4-Stream Slave] AXI DMA MM2S 출력에 연결 (32bit)
    input  wire [31:0] s_axis_tdata,
    input  wire        s_axis_tvalid,
    output wire        s_axis_tready,
    input  wire        s_axis_tlast,

    // [제어] AXI-Lite 레지스터에서 오는 대상 선택
    input  wire [2:0]  load_target,  // 0:input, 1~6:weight bank
    output wire        load_busy,    // 1이면 현재 스트림 수신(기록) 중

    // [Write Bus -> input BRAM Port A]
    output wire        in_we,
    output wire [9:0]  in_waddr,
    output wire [7:0]  in_wdata,

    // [Write Bus -> weight BRAM Port A] (뱅크별 we, 주소/데이터는 공유)
    output wire [5:0]  w_we,         // w_we[b] = 뱅크 b에 기록
    output wire [13:0] w_waddr,
    output wire [7:0]  w_wdata
);

    // 한 beat(4byte) 를 4사이클에 나눠 쓰기 위한 상태
    reg [13:0] wr_addr;          // 바이트 단위 기록 주소 (weight 14bit 기준)
    reg [1:0]  byte_idx;         // 현재 beat 내에서 몇 번째 바이트인지
    reg [31:0] beat_data;        // 래치한 현재 beat 4바이트
    reg [2:0]  latched_target;   // burst 동안 고정된 대상
    reg        busy;             // 스트림 수신(기록) 중
    reg        have_beat;        // 래치된 beat 처리 중
    reg        last_beat;        // 래치된 beat 가 tlast 였는지

    // 처리 중인 beat 가 없을 때만 새 beat 수신
    assign s_axis_tready = ~have_beat;

    wire take_beat = s_axis_tvalid & s_axis_tready;
    wire do_write  = have_beat;   // 래치된 beat 의 바이트를 매 사이클 기록

    // 현재 기록할 1바이트 (리틀엔디언)
    reg [7:0] cur_byte;
    always @(*) begin
        case (byte_idx)
            2'd0: cur_byte = beat_data[7:0];
            2'd1: cur_byte = beat_data[15:8];
            2'd2: cur_byte = beat_data[23:16];
            default: cur_byte = beat_data[31:24];
        endcase
    end

    always @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            wr_addr        <= 14'd0;
            byte_idx       <= 2'd0;
            beat_data      <= 32'd0;
            latched_target <= 3'd0;
            busy           <= 1'b0;
            have_beat      <= 1'b0;
            last_beat      <= 1'b0;
        end else begin
            // 1) 새 beat 래치
            if (take_beat) begin
                beat_data <= s_axis_tdata;
                have_beat <= 1'b1;
                byte_idx  <= 2'd0;
                last_beat <= s_axis_tlast;
                if (!busy) begin
                    latched_target <= load_target;   // burst 첫 beat 대상 래치
                    busy           <= 1'b1;
                end
            end
            // 2) 래치된 beat 를 매 사이클 1바이트씩 기록
            else if (have_beat) begin
                if (byte_idx == 2'd3) begin
                    have_beat <= 1'b0;               // 이 beat 4바이트 완료
                    byte_idx  <= 2'd0;
                    if (last_beat) begin
                        wr_addr   <= 14'd0;          // 마지막 beat -> 상태 초기화
                        busy      <= 1'b0;
                        last_beat <= 1'b0;
                    end else begin
                        wr_addr <= wr_addr + 14'd1;
                    end
                end else begin
                    byte_idx <= byte_idx + 2'd1;
                    wr_addr  <= wr_addr + 14'd1;
                end
            end
        end
    end

    assign load_busy = busy | have_beat;

    // burst 첫 beat 은 latched_target 갱신 전이므로 load_target 사용, 이후는 latched_target
    wire [2:0] cur_target = busy ? latched_target : load_target;

    // -------- input BRAM 쓰기 디코드 --------
    assign in_we    = do_write & (cur_target == 3'd0);
    assign in_waddr = wr_addr[9:0];
    assign in_wdata = cur_byte;

    // -------- weight BRAM 쓰기 디코드 (cur_target 1~6 -> 뱅크 0~5) --------
    assign w_we[0] = do_write & (cur_target == 3'd1);
    assign w_we[1] = do_write & (cur_target == 3'd2);
    assign w_we[2] = do_write & (cur_target == 3'd3);
    assign w_we[3] = do_write & (cur_target == 3'd4);
    assign w_we[4] = do_write & (cur_target == 3'd5);
    assign w_we[5] = do_write & (cur_target == 3'd6);
    assign w_waddr = wr_addr;
    assign w_wdata = cur_byte;

endmodule