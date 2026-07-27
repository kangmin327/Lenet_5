`timescale 1ns / 1ps

// =================================================================
// Module: Controller
// Update: Conv5의 Systolic Array 동작 파라미터 (width=5, max_pixel_cnt=4) 완벽 복구
// =================================================================

module Controller (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        start,
    
    output wire [9:0]  ifmap_base_addr,
    
    output wire [13:0] weight_read_addr,  
    output wire        weight_read_en,
    output wire        weight_en, 
    
    output wire        calc_valid,
    output reg         done,

    output wire [5:0]  pop_en,
    output wire [5:0]  token_vld,
    output wire [5:0]  token_last,

    output wire [2:0]  layer_cnt_out,     
    output wire [2:0]  in_ch_cnt_out,

    // ★ [버그 수정] 현재 iteration 번호를 상위 모듈로 전달 (필터별 bias 선택에 사용)
    output wire [4:0]  iter_cnt_out,

    output wire        fc_mac_en,
    output wire        fc_mac_clear,
    output wire        fc_out_valid
);
    localparam IDLE        = 3'd0;
    localparam LOAD_WEIGHT = 3'd1;
    localparam CALC        = 3'd2;
    localparam FLUSH       = 3'd3; 
    localparam DONE_STATE  = 3'd4;

    reg [2:0] current_state, next_state;
    reg [2:0] layer_cnt;
    assign layer_cnt_out = layer_cnt;

    // Layer 3(FC6)부터 FC 모듈 사용
    wire is_fc_layer = (layer_cnt >= 3'd3);

    // ★ 수정 Conv5(Layer 2)의 width를 5로 설정 (1x1 출력을 위해 5번 Sliding)
    wire [5:0] cfg_ifmap_width = 
        (layer_cnt == 0) ? 6'd32 : 
        (layer_cnt == 1) ? 6'd14 : 
        (layer_cnt == 2) ? 6'd5  : 6'd0; 

    wire [6:0] cfg_max_phase = (layer_cnt == 0) ? 7'd4  : (layer_cnt == 1) ? 7'd29 : (layer_cnt == 2) ? 7'd79 : 7'd0;
    wire [4:0] cfg_max_iter = (layer_cnt == 0) ? 5'd0  : (layer_cnt == 1) ? 5'd2  : (layer_cnt == 2) ? 5'd19 : (layer_cnt == 3) ? 5'd13 : (layer_cnt == 4) ? 5'd1  : 5'd0;

    //  Conv5는 5번 Sliding 하므로 max_pixel_cnt는 4
    wire [9:0] cfg_max_pixel_cnt = 
        (layer_cnt == 0) ? 10'd895 :   
        (layer_cnt == 1) ? 10'd139 :   
        (layer_cnt == 2) ? 10'd4   :   
        (layer_cnt == 3) ? 10'd119 :   
        (layer_cnt == 4) ? 10'd83  : 10'd0;

    // max_x, max_y는 Default인 0 (출력이 1x1이므로 pixel_x == 0 일때만 Valid)
    wire [4:0] max_x = (layer_cnt == 0) ? 5'd27 : (layer_cnt == 1) ? 5'd9  : 5'd0;
    wire [4:0] max_y = (layer_cnt == 0) ? 5'd27 : (layer_cnt == 1) ? 5'd9  : 5'd0;

    reg [6:0] phase_cnt;      
    reg [4:0] iter_cnt;       

    // ★ [버그 수정] iter_cnt를 상위로 노출. out_valid가 뜨는 시점에는 아직 해당
    // iteration의 값이 유지되므로(FLUSH의 iter 증가 시점보다 앞섬), 지연 없이 그대로 전달.
    // (iter_cnt 선언 이후에 위치해야 xvlog의 use-before-declaration 오류가 안 남)
    assign iter_cnt_out = iter_cnt;

    reg [3:0] flush_cnt;      
    reg [9:0] pixel_cnt;      
    reg [4:0] pixel_x;
    reg [4:0] pixel_y;        
    reg [2:0] weight_load_cnt;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) current_state <= IDLE;
        else        current_state <= next_state;
    end

    always @(*) begin
        next_state = current_state;
        case (current_state)
            IDLE: if (start) begin
                if (is_fc_layer) next_state = CALC;
                else             next_state = LOAD_WEIGHT;
            end
            LOAD_WEIGHT: if (weight_load_cnt == 3'd5) next_state = CALC;
            CALC: if (pixel_cnt == cfg_max_pixel_cnt) next_state = FLUSH;
            FLUSH: begin
                if (is_fc_layer) begin
                    if (flush_cnt == 4'd1) begin
                        if (iter_cnt == cfg_max_iter) next_state = DONE_STATE;
                        else                          next_state = CALC; 
                    end
                end else begin
                    if (flush_cnt == 4'd10) begin
                        if (phase_cnt == cfg_max_phase) begin
                            if (iter_cnt == cfg_max_iter) next_state = DONE_STATE;
                            else                          next_state = LOAD_WEIGHT;
                        end else begin
                            next_state = LOAD_WEIGHT;
                        end
                    end
                end
            end
            DONE_STATE: begin
                if (layer_cnt == 3'd4) next_state = IDLE;
                else begin
                    if ((layer_cnt + 1) >= 3) next_state = CALC;
                    else                      next_state = LOAD_WEIGHT;
                end
            end
        endcase
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) layer_cnt <= 3'd0;
        else if (current_state == DONE_STATE && next_state != DONE_STATE) begin
            if (layer_cnt == 3'd4) layer_cnt <= 3'd0;
            else                   layer_cnt <= layer_cnt + 1'b1;
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            phase_cnt <= 0; iter_cnt <= 0; flush_cnt <= 0;
            pixel_cnt <= 0; pixel_x <= 0; pixel_y <= 0;
            weight_load_cnt <= 0; done <= 0;
        end else begin
            done <= (current_state == DONE_STATE && layer_cnt == 3'd4);
            case (current_state)
                IDLE: begin
                    phase_cnt <= 0; iter_cnt <= 0; flush_cnt <= 0;
                    pixel_cnt <= 0; pixel_x <= 0; pixel_y <= 0;
                    weight_load_cnt <= 0;
                end
                LOAD_WEIGHT: begin
                    if (weight_load_cnt == 3'd5) weight_load_cnt <= 0; 
                    else                         weight_load_cnt <= weight_load_cnt + 1'b1;
                end
                CALC: begin
                    if (pixel_cnt == cfg_max_pixel_cnt) begin
                        pixel_cnt <= 0; pixel_x <= 0; pixel_y <= 0;
                    end else begin
                        pixel_cnt <= pixel_cnt + 1'b1;
                        if (!is_fc_layer) begin
                            if (pixel_x == cfg_ifmap_width - 1'b1) begin
                                pixel_x <= 0; pixel_y <= pixel_y + 1'b1;
                            end else begin
                                pixel_x <= pixel_x + 1'b1;
                            end
                        end
                    end
                end
                FLUSH: begin
                    flush_cnt <= flush_cnt + 1'b1;
                    if (is_fc_layer) begin
                        if (flush_cnt == 4'd1) begin
                            flush_cnt <= 0;
                            if (iter_cnt != cfg_max_iter) iter_cnt <= iter_cnt + 1'b1;
                        end
                    end else begin
                        if (flush_cnt == 4'd10) begin
                            flush_cnt <= 0;
                            if (phase_cnt == cfg_max_phase) begin
                                if (iter_cnt != cfg_max_iter) begin
                                    iter_cnt <= iter_cnt + 1'b1;
                                    phase_cnt <= 0;
                                end
                            end else begin
                                phase_cnt <= phase_cnt + 1'b1;
                            end
                        end
                    end
                end
                DONE_STATE: begin
                    phase_cnt <= 0; iter_cnt <= 0; flush_cnt <= 0;
                    pixel_cnt <= 0; pixel_x <= 0; pixel_y <= 0;
                end
            endcase
        end
    end

    wire [4:0] conv5_ch = (phase_cnt / 5); 
    
    assign in_ch_cnt_out = 
        (layer_cnt == 0) ? 3'd0 :
        (layer_cnt == 1) ? ((phase_cnt / 5) % 6) :
        (layer_cnt == 2) ? (conv5_ch % 6) :   
        (pixel_cnt % 6);                      

    wire [2:0] filter_y = phase_cnt % 5;
    wire [9:0] conv5_offset = (conv5_ch / 6) * 25; 
    
    assign ifmap_base_addr = 
        (layer_cnt == 0) ? (pixel_cnt + filter_y * 32) :
        (layer_cnt == 1) ? (pixel_cnt + filter_y * 14) :
        (layer_cnt == 2) ? (10'd196 + pixel_cnt + filter_y * 5 + conv5_offset) : 
        (layer_cnt == 3) ? (10'd271 + pixel_cnt / 6) : 
        (10'd291 + pixel_cnt / 6); 

    wire [13:0] weight_base_addr = 
        (layer_cnt == 0) ? (phase_cnt * 5) :
        (layer_cnt == 1) ? (14'd25 + iter_cnt * 150 + phase_cnt * 5) :
        (layer_cnt == 2) ? (14'd475 + iter_cnt * 400 + phase_cnt * 5) :
        (layer_cnt == 3) ? (14'd8475 + iter_cnt * 120 + pixel_cnt) :
        (14'd10155 + iter_cnt * 84 + pixel_cnt);

    assign weight_read_addr = is_fc_layer ? weight_base_addr :
        ((current_state == LOAD_WEIGHT && weight_load_cnt <= 4) ? (weight_base_addr + (3'd4 - weight_load_cnt)) : weight_base_addr);
    
    assign weight_read_en   = is_fc_layer ? (current_state == CALC) : (current_state == LOAD_WEIGHT && weight_load_cnt <= 4);
    assign weight_en        = !is_fc_layer && (current_state == LOAD_WEIGHT && weight_load_cnt >= 1 && weight_load_cnt <= 5);

    reg calc_valid_q;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) calc_valid_q <= 1'b0;
        else        calc_valid_q <= (current_state == CALC);
    end
    assign calc_valid = calc_valid_q;

    wire base_valid = !is_fc_layer && (pixel_x <= max_x) && (pixel_y <= max_y) && (current_state == CALC);

    wire base_pop   = base_valid && (phase_cnt != 0);
    wire base_last  = base_valid && (phase_cnt == cfg_max_phase);

    assign pop_en = {6{base_pop}};

    reg vld_q1, last_q1;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin vld_q1 <= 0; last_q1 <= 0; end 
        else        begin vld_q1 <= base_valid; last_q1 <= base_last; end
    end
    assign token_vld  = {6{vld_q1}};
    assign token_last = {6{last_q1}};

    // FC 파이프라인 제어 (안전한 Clear 유지)
    reg fc_active_q1;
    reg fc_valid_q1, fc_valid_q2;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            fc_active_q1 <= 0; 
            fc_valid_q1  <= 0; fc_valid_q2  <= 0;
        end else begin
            fc_active_q1 <= (current_state == CALC && is_fc_layer);
            fc_valid_q1  <= (current_state == CALC && is_fc_layer && pixel_cnt == cfg_max_pixel_cnt);
            fc_valid_q2  <= fc_valid_q1;
        end
    end

    assign fc_mac_en    = fc_active_q1; 
    assign fc_mac_clear = (current_state == CALC && is_fc_layer && pixel_cnt == 0);
    assign fc_out_valid = fc_valid_q2;

endmodule