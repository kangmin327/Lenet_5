#ifndef FUNCTIONS_H
#define FUNCTIONS_H

#include <stdint.h>
#include <math.h>

// =====================================================================
// [모듈 1] 패딩 (Padding Buffer)
// 역할: 원본 피처맵(예: 28x28)을 받아 모서리에 0을 채운 새 배열(32x32)을 만듭니다.
// Verilog 매핑: 메모리 컨트롤러 & 라인 버퍼 (Line Buffer)
// =====================================================================
void paddata_int8(const int8_t *ifmap, int8_t *ofmap_padded, 
                  int C, int H, int W, int padding) {
    int H_out = H + 2 * padding;
    int W_out = W + 2 * padding;

    for (int c = 0; c < C; c++) {
        for (int h = 0; h < H_out; h++) {
            for (int w = 0; w < W_out; w++) {
                // 테두리 부분은 0으로 채움 (MUX에서 0 선택)
                if (h < padding || h >= H + padding || w < padding || w >= W + padding) {
                    ofmap_padded[(c * H_out + h) * W_out + w] = -19;
                } 
                // 알맹이 부분은 원본 데이터 복사 (MUX에서 데이터 선택)
                else {
                    ofmap_padded[(c * H_out + h) * W_out + w] = 
                        ifmap[(c * H + (h - padding)) * W + (w - padding)];
                }
            }
        }
    }
}

// =====================================================================
// [모듈 2] 순수 MAC 연산 (Convolution)
// 역할: 패딩 조건문 같은 불순물 없이, 오직 곱하고 더하는 연산만 무식하게 수행합니다.
// Verilog 매핑: 곱셈 누적기 배열 (MAC Array / DSP Slices)
// =====================================================================
void conv2d_mac_module(const int8_t *ifmap, const int8_t *weight, int32_t *ofmap_mac,
                       int C, int M, int H, int W, int E, int F, int R, int S) {
    for (int m = 0; m < M; m++) {
        for (int e = 0; e < E; e++) {
            for (int f = 0; f < F; f++) {
                int32_t mac = 0;
                for (int c = 0; c < C; c++) {
                    for (int r = 0; r < R; r++) {
                        for (int s = 0; s < S; s++) {
                            int ifmap_idx = c * H * W + (e + r) * W + (f + s);
                            int w_idx = m * C * R * S + c * R * S + r * S + s;
                            mac += ifmap[ifmap_idx] * weight[w_idx];
                        }
                    }
                }
                ofmap_mac[m * E * F + e * F + f] = mac;
            }
        }
    }
}

// =====================================================================
// [모듈 3] 가산기 (Bias Addition) - ★ 순수 32비트 하드웨어 로직 ★
// =====================================================================
void bias_add_module(int32_t *mac_map, const int8_t *bias_int8, 
                     float scale_in, float scale_w, float scale_b,
                     int M, int E, int F) {
    
    // --- [소프트웨어 컴파일러 영역] ---
    float real_multiplier = (scale_in * scale_w) / scale_b;
    int SHIFT = 15; // 32비트 오버플로우를 절대 방지하기 위해 15비트 시프트 사용
    int32_t M_BIAS = (int32_t)(real_multiplier * (1 << SHIFT)); 
    int32_t ROUND_OFFSET = 1 << (SHIFT - 1); // SHIFT - 1은 14이므로, 실수로 따지면 0.5를 의미(반올림)

    // --- [순수 하드웨어(Verilog RTL) 영역] ---
    for (int m = 0; m < M; m++) {
        // 1. 32비트 정수 곱셈 (int64_t 제거 완료!)
        int32_t scaled_bias = (int32_t)bias_int8[m] * M_BIAS; 
        
        // 2. 비트 덧셈 및 시프트
        int32_t b_int32 = (scaled_bias + ROUND_OFFSET) >> SHIFT;
        
        // 3. 누적 가산
        for (int e = 0; e < E; e++) {
            for (int f = 0; f < F; f++) {
                mac_map[m * E * F + e * F + f] += b_int32;
            }
        }
    }
}

// =====================================================================
// [모듈 4] 활성화 함수 (ReLU)
// 역할: 0보다 작은 음수를 전부 0으로 만듭니다.
// Verilog 매핑: 단순 비교기 및 MUX (Comparator & Multiplexer)
// =====================================================================
void relu_activation_module(int32_t *mac_map, int total_size) {
    for (int i = 0; i < total_size; i++) {
        if (mac_map[i] < 0) {
            mac_map[i] = 0;
        }
    }
}

// =====================================================================
// [모듈 5] 재양자화 및 클리핑 - ★ 순수 32비트 하드웨어 로직 ★
// =====================================================================
void requantize_to_int8_module(const int32_t *mac_map, int8_t *ofmap, 
                               float scale_in, float scale_w, float scale_out, int total_size) {
    
    // --- [소프트웨어 컴파일러 영역] ---
    float real_scale = scale_out / (scale_in * scale_w);
    int SHIFT = 15; // 32비트 레지스터(Wire) 안에 안전하게 가두기 위해 15 사용
    int32_t M_SCALE = (int32_t)(real_scale * (1 << SHIFT)); 
    int32_t ROUND_OFFSET = 1 << (SHIFT - 1); 

    // --- [순수 하드웨어(Verilog RTL) 영역] ---
    for (int i = 0; i < total_size; i++) {
        // 1. 32비트 정수 곱셈 (int64_t 제거 완료!)
        int32_t scaled_mac = mac_map[i] * M_SCALE;
        
        // 2. 비트 시프트 반올림
        int32_t q = (scaled_mac + ROUND_OFFSET) >> SHIFT;

        // 3. 8비트 클리핑
        if (q > 127) q = 127;
        if (q < -128) q = -128;

        ofmap[i] = (int8_t)q;
    }
}

// =====================================================================
// [모듈 6] Max Pooling (INT8 -> INT8)
// 역할: K x K 영역 안에서 가장 큰 값을 찾아냅니다. (스케일 보정 불필요)
// Verilog 매핑: 비교기 트리 (Comparator Tree)
// =====================================================================
void maxpool2d_int8(const int8_t *ifmap, int8_t *ofmap,
                    int C, int H, int W, int E, int F, int K, int STRIDE) {
    for (int c = 0; c < C; c++) {
        for (int e = 0; e < E; e++) {
            for (int f = 0; f < F; f++) {
                int8_t max_val = -128; // 8비트 최소값으로 초기화
                for (int r = 0; r < K; r++) {
                    for (int s = 0; s < K; s++) {
                        int ifmap_idx = c * H * W + (e * STRIDE + r) * W + (f * STRIDE + s);
                        if (ifmap[ifmap_idx] > max_val) {
                            max_val = ifmap[ifmap_idx];
                        }
                    }
                }
                ofmap[c * E * F + e * F + f] = max_val;
            }
        }
    }
}

#endif