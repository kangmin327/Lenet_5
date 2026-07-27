`timescale 1ns / 1ps
// =================================================================
// Module: tb_multi32
// Function: 32-bit AXI-Stream 버전 연속추론 검증.
//   - Writer 가 32bit(4byte/beat) 스트림을 받아 8bit BRAM 에 푸는지 확인.
//   - 4바이트 리틀엔디언 패킹으로 전송.
//   NOTE: $display logs must be English only.
// =================================================================
module tb_multi32_10k();
    parameter DATA_WIDTH = 8;
    parameter PSUM_WIDTH = 32;
    parameter N_IMG      = 10000;

    reg aclk, aresetn;
    reg  [5:0]  awaddr;  reg awvalid;  wire awready;
    reg  [31:0] wdata;   reg wvalid;   wire wready;   reg [3:0] wstrb;
    wire [1:0]  bresp;   wire bvalid;  reg bready;
    reg  [5:0]  araddr;  reg arvalid;  wire arready;
    wire [31:0] rdata;   wire [1:0] rresp; wire rvalid; reg rready;
    reg  [31:0] tdata;   reg tvalid;   wire tready;   reg tlast;   // ★ 32bit

    CNN_System_Top #(.DATA_WIDTH(DATA_WIDTH), .PSUM_WIDTH(PSUM_WIDTH)) uut (
        .aclk(aclk), .aresetn(aresetn),
        .s_axi_awaddr(awaddr), .s_axi_awvalid(awvalid), .s_axi_awready(awready),
        .s_axi_wdata(wdata), .s_axi_wstrb(wstrb), .s_axi_wvalid(wvalid), .s_axi_wready(wready),
        .s_axi_bresp(bresp), .s_axi_bvalid(bvalid), .s_axi_bready(bready),
        .s_axi_araddr(araddr), .s_axi_arvalid(arvalid), .s_axi_arready(arready),
        .s_axi_rdata(rdata), .s_axi_rresp(rresp), .s_axi_rvalid(rvalid), .s_axi_rready(rready),
        .s_axis_tdata(tdata), .s_axis_tvalid(tvalid), .s_axis_tready(tready), .s_axis_tlast(tlast)
    );

    initial begin aclk = 0; forever #5 aclk = ~aclk; end

    reg [7:0] wmem0 [0:16383]; reg [7:0] wmem1 [0:16383]; reg [7:0] wmem2 [0:16383];
    reg [7:0] wmem3 [0:16383]; reg [7:0] wmem4 [0:16383]; reg [7:0] wmem5 [0:16383];
    reg [7:0] all_img [0:N_IMG*1024-1];
    reg [7:0] labels  [0:N_IMG-1];

    task axil_write(input [5:0] addr, input [31:0] data);
        begin
            @(posedge aclk);
            awaddr <= addr; awvalid <= 1'b1; wdata <= data; wvalid <= 1'b1; wstrb <= 4'hF; bready <= 1'b1;
            wait (awready); wait (wready);
            @(posedge aclk); awvalid <= 1'b0; wvalid <= 1'b0;
            wait (bvalid); @(posedge aclk); bready <= 1'b0;
        end
    endtask
    task axil_read(input [5:0] addr, output [31:0] data);
        begin
            @(posedge aclk); araddr <= addr; arvalid <= 1'b1; rready <= 1'b1;
            wait (arready); @(posedge aclk); arvalid <= 1'b0;
            wait (rvalid); data = rdata; @(posedge aclk); rready <= 1'b0;
        end
    endtask

    // 32bit 스트림 전송: length(바이트)를 4바이트씩 패킹. length는 4의 배수 가정.
    //  get_byte(sel,k) 로 소스 바이트 취득.
    function [7:0] get_wbyte(input integer sel, input integer k);
        begin
            case (sel)
                1: get_wbyte = wmem0[k]; 2: get_wbyte = wmem1[k]; 3: get_wbyte = wmem2[k];
                4: get_wbyte = wmem3[k]; 5: get_wbyte = wmem4[k]; 6: get_wbyte = wmem5[k];
                default: get_wbyte = 8'd0;
            endcase
        end
    endfunction

    task load_weight(input [2:0] target, input integer sel, input integer length);
        integer k; integer nbeat; integer bi; reg [31:0] w;
        begin
            axil_write(6'h8, {29'd0, target});
            @(posedge aclk);
            // 4바이트 정렬(올림): 남는 바이트는 0으로 패딩
            nbeat = (length + 3) / 4;
            for (bi = 0; bi < nbeat; bi = bi + 1) begin
                w[7:0]   = (bi*4+0 < length) ? get_wbyte(sel, bi*4+0) : 8'd0;
                w[15:8]  = (bi*4+1 < length) ? get_wbyte(sel, bi*4+1) : 8'd0;
                w[23:16] = (bi*4+2 < length) ? get_wbyte(sel, bi*4+2) : 8'd0;
                w[31:24] = (bi*4+3 < length) ? get_wbyte(sel, bi*4+3) : 8'd0;
                tdata <= w; tvalid <= 1'b1; tlast <= (bi == nbeat-1);
                @(posedge aclk);
                while (!tready) @(posedge aclk);
            end
            tvalid <= 1'b0; tlast <= 1'b0;
            @(posedge aclk);
        end
    endtask

    task load_image(input integer img_idx);
        integer bi; integer nbeat; reg [31:0] w;
        begin
            axil_write(6'h8, {29'd0, 3'd0});
            @(posedge aclk);
            nbeat = 1024/4;   // 256 beats
            for (bi = 0; bi < nbeat; bi = bi + 1) begin
                w[7:0]   = all_img[img_idx*1024 + bi*4+0];
                w[15:8]  = all_img[img_idx*1024 + bi*4+1];
                w[23:16] = all_img[img_idx*1024 + bi*4+2];
                w[31:24] = all_img[img_idx*1024 + bi*4+3];
                tdata <= w; tvalid <= 1'b1; tlast <= (bi == nbeat-1);
                @(posedge aclk);
                while (!tready) @(posedge aclk);
            end
            tvalid <= 1'b0; tlast <= 1'b0;
            @(posedge aclk);
        end
    endtask

    integer i, correct, pred, poll;
    reg [31:0] status, rd;

    initial begin
        $readmemh("D:/Lenet_Data/weight_c0.txt", wmem0); $readmemh("D:/Lenet_Data/weight_c1.txt", wmem1);
        $readmemh("D:/Lenet_Data/weight_c2.txt", wmem2); $readmemh("D:/Lenet_Data/weight_c3.txt", wmem3);
        $readmemh("D:/Lenet_Data/weight_c4.txt", wmem4); $readmemh("D:/Lenet_Data/weight_c5.txt", wmem5);
        $readmemh("D:/Lenet_Data/mnist_pad_all.hex", all_img);
        $readmemh("D:/Lenet_Data/labels_all.hex", labels);

        awaddr=0; awvalid=0; wdata=0; wvalid=0; wstrb=0; bready=0;
        araddr=0; arvalid=0; rready=0; tdata=0; tvalid=0; tlast=0;
        aresetn = 0; #50; aresetn = 1; #20;

        $display("=== [MULTI32] 32-bit stream continuous test, N_IMG=%0d ===", N_IMG);
        load_weight(3'd1, 1, 10323); load_weight(3'd2, 2, 10323); load_weight(3'd3, 3, 10323);
        load_weight(3'd4, 4, 10323); load_weight(3'd5, 5, 10323); load_weight(3'd6, 6, 10323);
        $display("[LOAD] weights loaded (32bit stream).");

        correct = 0;
        for (i = 0; i < N_IMG; i = i + 1) begin
            load_image(i);
            axil_write(6'h0, 32'h0000_0001);
            status = 0; poll = 0;
            while (status[0] == 1'b0) begin
                #1000; axil_read(6'h04, status); poll = poll + 1;
                if (poll > 20000) begin $display("[ERROR] img %0d timeout", i); $finish; end
            end
            axil_read(6'h0C, rd); pred = rd[3:0];
            if (pred == labels[i]) correct = correct + 1;
            // 100장마다 중간 진행/정확도 출력 (Vivado 콘솔에서 진행 확인용)
            if ((i % 100) == 99)
                $display("[PROGRESS] %0d done, running acc = %0d / %0d", i+1, correct, i+1);
            // 10000장 검증: 전체 IMG 로그는 과도하므로 MISS(오답)만 출력
            if (pred != labels[i])
                $display("[MISS] img %0d pred=%0d label=%0d valid=%0d", i, pred, labels[i], rd[8]);
        end
        $display("=== [MULTI32] Done. correct=%0d / %0d ===", correct, N_IMG);
        #100; $finish;
    end

    // ★ [수정] 10,000장 완주용 글로벌 타임아웃 확대
    //   Verilog # 지연은 32비트라 큰 값을 한 번에 못 쓰므로 반복으로 누적.
    //   1초(1e9 ns) x 20회 = 20초(시뮬 시간)까지 허용 (10,000장 완주에 충분).
    initial begin
        integer t;
        for (t = 0; t < 20; t = t + 1) begin
            #1000000000;  // 1초씩 (1,000,000,000 ns)
        end
        $display("[ERROR] Global timeout!");
        $finish;
    end
endmodule
