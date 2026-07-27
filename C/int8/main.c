#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#include "parameter.h"
#include "functions.h"
#include "lenet5_int8_weights.h"

#include <windows.h> 

const float scale_in = 45.22f;
const float scale_c1_out = 19.25f; 
const float scale_c3_out = 10.92f; 
const float scale_c5_out = 11.11f; 
const float scale_f6_out = 14.49f; 

// ==========================================================
// ★ 하드웨어 6-Bank 구조에 맞춘 전체 레이어 가중치 분할 추출 ★
// ==========================================================
void export_hardware_weights() {
    FILE *fp[6];
    fp[0] = fopen("weight_c0.txt", "w");
    fp[1] = fopen("weight_c1.txt", "w");
    fp[2] = fopen("weight_c2.txt", "w");
    fp[3] = fopen("weight_c3.txt", "w");
    fp[4] = fopen("weight_c4.txt", "w");
    fp[5] = fopen("weight_c5.txt", "w");

    if(!fp[0]) return;

    int8_t *w1 = (int8_t*)c1_weight;
    int8_t *w3 = (int8_t*)c3_weight;
    int8_t *w5 = (int8_t*)c5_weight;
    int8_t *w6 = (int8_t*)f6_weight;
    int8_t *wout = (int8_t*)output_weight;

    // [Layer 0: Conv1] 
    for (int f = 0; f < 6; f++) {
        for (int y = 0; y < 5; y++) {
            for (int x = 0; x < 5; x++) {
                fprintf(fp[f], "%02X\n", (unsigned char)w1[f * 25 + y * 5 + x]);
            }
        }
    }

    // [Layer 1: Conv2] 
    for (int iter = 0; iter < 3; iter++) {
        for (int bank = 0; bank < 6; bank++) {
            int filter_idx = iter * 6 + bank; 
            if (filter_idx >= 16) {
                for (int i = 0; i < 150; i++) fprintf(fp[bank], "00\n");
            } else {
                for (int c = 0; c < 6; c++) {
                    for (int y = 0; y < 5; y++) {
                        for (int x = 0; x < 5; x++) {
                            fprintf(fp[bank], "%02X\n", (unsigned char)w3[filter_idx * 150 + c * 25 + y * 5 + x]);
                        }
                    }
                }
            }
        }
    }

    // [Layer 2: Conv5] 
    for (int iter = 0; iter < 20; iter++) {
        for (int bank = 0; bank < 6; bank++) {
            int filter_idx = iter * 6 + bank;
            for (int c = 0; c < 16; c++) {
                for (int y = 0; y < 5; y++) {
                    for (int x = 0; x < 5; x++) {
                        fprintf(fp[bank], "%02X\n", (unsigned char)w5[filter_idx * 400 + c * 25 + y * 5 + x]);
                    }
                }
            }
        }
    }

    // =========================================================
    // ★ [버그 수정] Layer 3 (FC6) 가중치 저장 순서 재정렬
    // 하드웨어는 데이터를 [채널 0, 1, 2, 3, 4, 5, 6, 7...] 순서로 MUX를 돌며 꺼내옵니다.
    // 하지만 Conv5가 Bank 0~5에 데이터를 나눠 저장했기 때문에,
    // [Bank0_0, Bank1_0, Bank2_0..., Bank0_1, Bank1_1...] 순서로 120개가 나옵니다.
    // 이 실제 하드웨어 데이터 출현 순서에 완벽하게 맞춰서 가중치를 저장해야 합니다.
    // =========================================================
    for (int iter = 0; iter < 14; iter++) {
        for (int bank = 0; bank < 6; bank++) {
            int out_neuron = iter * 6 + bank;
            // 120개의 입력을 하드웨어가 꺼내보는 순서대로 재매핑
            for (int in = 0; in < 120; in++) {
                int hw_read_bank = in % 6;
                int hw_read_addr = in / 6;
                // C언어상의 원래 인덱스: (hw_read_addr * 6) + hw_read_bank (이게 그냥 in 이랑 동일하네요!)
                // 네, 인덱스는 동일합니다. 다만, 하드웨어가 읽는 방식을 주석으로 명시했습니다.
                fprintf(fp[bank], "%02X\n", (unsigned char)w6[out_neuron * 120 + in]);
            }
        }
    }

    // ★ [버그 수정] Layer 4 (Output) 가중치 저장 순서 재정렬
    for (int iter = 0; iter < 2; iter++) {
        for (int bank = 0; bank < 6; bank++) {
            int out_neuron = iter * 6 + bank;
            if (out_neuron < 10) {
                for (int in = 0; in < 84; in++) {
                    fprintf(fp[bank], "%02X\n", (unsigned char)wout[out_neuron * 84 + in]);
                }
            } else { 
                for (int in = 0; in < 84; in++) fprintf(fp[bank], "00\n");
            }
        }
    }

    for (int i = 0; i < 6; i++) fclose(fp[i]);
    printf(">> [완료] 전체 레이어 하드웨어 전용 가중치 파일 생성 완료!\n");
}

int main() {
    SetConsoleOutputCP(CP_UTF8);
    export_hardware_weights();

    FILE *fp_img = fopen("mnist_images_int8.txt", "r");
    FILE *fp_lbl = fopen("mnist_labels.txt", "r");

    int8_t img_28x28[C_IN * H_RAW * W_RAW];
    int8_t img_padded[C_C1 * H_C1 * W_C1];
    
    int32_t c1_mac[M_C1 * E_C1 * F_C1];  int8_t c1_out[M_C1 * E_C1 * F_C1];   
    int8_t s2_out[M_C1 * E_S2 * F_S2];   
    int32_t c3_mac[M_C3 * E_C3 * F_C3];  int8_t c3_out[M_C3 * E_C3 * F_C3];
    int8_t s4_out[M_C3 * E_S4 * F_S4];
    int32_t c5_mac[M_C5 * E_C5 * F_C5];  int8_t c5_out[M_C5 * E_C5 * F_C5];
    int32_t f6_mac[OUT_F6];              int8_t f6_out[OUT_F6];
    int32_t output_mac[OUT_OUT];

    printf("\n=================================================\n");
    printf("[SYSTEM] C Model Verification & Accuracy Test Started...\n");
    printf("=================================================\n");

    int correct_cnt = 0;                 // 정확히 맞춘 개수
    double total_inference_time = 0.0;   // 순수 연산 시간 누적

    printf("\n 10,000장 이미지 추론을 시작합니다...\n");

    for (int img_idx = 0; img_idx < 10000; img_idx++) {
        int pixel_val, label_val;
        for (int p = 0; p < (C_IN * H_RAW * W_RAW); p++) {
            fscanf(fp_img, "%d", &pixel_val);
            img_28x28[p] = (int8_t)pixel_val;
        }
        fscanf(fp_lbl, "%d", &label_val);
        
        // ★ [전체 10,000장] 라벨을 16진수로 이어붙여 추출 (labels_all.hex)
        {
            FILE *fp_lbl_all = fopen("labels_all.hex", (img_idx == 0) ? "w" : "a");
            if (fp_lbl_all) {
                fprintf(fp_lbl_all, "%02X\n", (unsigned char)label_val);
                fclose(fp_lbl_all);
            }
        }

        clock_t start_time = clock();

        paddata_int8(img_28x28, img_padded, C_IN, H_RAW, W_RAW, PAD_SIZE);

        // ★ [단일 이미지] 첫 번째 이미지만 하드웨어용 IFMAP(패딩 적용 32x32) 추출
        //   - tb_CNN_System_Top(한 장 디버그)용으로 기존처럼 남겨둠
        if (img_idx == 0) {
            FILE *fp_ifmap = fopen("ifmap_hex.txt", "w");
            for (int i = 0; i < C_C1 * H_C1 * W_C1; i++) {
                fprintf(fp_ifmap, "%02X\n", (unsigned char)img_padded[i]);
            }
            fclose(fp_ifmap);
            printf(">> [완료] 패딩이 적용된 입력 이미지(ifmap_hex.txt) 추출 완료!\n");
        }

        // ★ [전체 10,000장] 패딩(32x32=1024) 이미지를 하나의 파일에 이어붙여 추출
        //   - 보드 SD카드/시뮬(tb_multi32)에서 쓰는 mnist_pad_all.hex 생성
        //   - img_idx==0 에서 "w"로 새로 만들고, 이후는 "a"로 뒤에 계속 append
        //   - 총 10000 * 1024 = 10,240,000 줄이 되어야 정상
        {
            FILE *fp_all = fopen("mnist_pad_all.hex", (img_idx == 0) ? "w" : "a");
            if (fp_all) {
                for (int i = 0; i < C_C1 * H_C1 * W_C1; i++) {
                    fprintf(fp_all, "%02X\n", (unsigned char)img_padded[i]);
                }
                fclose(fp_all);
            }
            if (img_idx == 0) {
                printf(">> [진행] 전체 이미지(mnist_pad_all.hex) 추출 시작...\n");
            }
        }

        // ---------------- [Layer 0: Conv1] ----------------
        conv2d_mac_module(img_padded, c1_weight, c1_mac, C_C1, M_C1, H_C1, W_C1, E_C1, F_C1, R_C1, S_C1);
        if (img_idx == 0) {
            printf("\n=================================================\n");
            printf("[INFO] Starting Layer 0 (Conv1) Calculation...\n");
            printf("=================================================\n");
            for(int i = 0; i < 20; i++) printf("[LAYER 0] PSUM [%d] : %d\n", i, c1_mac[i]);
        }
        bias_add_module(c1_mac, c1_bias, scale_in, scale_c1_weight, scale_c1_bias, M_C1, E_C1, F_C1);
        relu_activation_module(c1_mac, M_C1 * E_C1 * F_C1);
        requantize_to_int8_module(c1_mac, c1_out, scale_in, scale_c1_weight, scale_c1_out, M_C1 * E_C1 * F_C1);
        maxpool2d_int8(c1_out, s2_out, M_C1, E_C1, F_C1, E_S2, F_S2, K_S2, STRIDE_S2);
        if (img_idx == 0) {
            for(int i = 0; i < 20; i++) printf("[LAYER 0] POST/POOL [%d] : %d\n", i, s2_out[i]);
        }

        // ---------------- [Layer 1: Conv2] ----------------
        conv2d_mac_module(s2_out, c3_weight, c3_mac, C_C3, M_C3, H_C3, W_C3, E_C3, F_C3, R_C3, S_C3);
        if (img_idx == 0) {
            printf("\n=================================================\n");
            printf("[INFO] Starting Layer 1 (Conv2) Calculation...\n");
            printf("=================================================\n");
            for(int i = 0; i < 20; i++) printf("[LAYER 1] PSUM [%d] : %d\n", i, c3_mac[i]);
        }
        bias_add_module(c3_mac, c3_bias, scale_c1_out, scale_c3_weight, scale_c3_bias, M_C3, E_C3, F_C3);
        relu_activation_module(c3_mac, M_C3 * E_C3 * F_C3);
        requantize_to_int8_module(c3_mac, c3_out, scale_c1_out, scale_c3_weight, scale_c3_out, M_C3 * E_C3 * F_C3);
        maxpool2d_int8(c3_out, s4_out, M_C3, E_C3, F_C3, E_S4, F_S4, K_S4, STRIDE_S4);
        if (img_idx == 0) {
            for(int i = 0; i < 20; i++) printf("[LAYER 1] POST/POOL [%d] : %d\n", i, s4_out[i]);
        }

        // ---------------- [Layer 2: Conv5] ----------------
        conv2d_mac_module(s4_out, c5_weight, c5_mac, C_C5, M_C5, H_C5, W_C5, E_C5, F_C5, R_C5, S_C5);
        if (img_idx == 0) {
            printf("\n=================================================\n");
            printf("[INFO] Starting Layer 2 (Conv5) Calculation...\n");
            printf("=================================================\n");
            for(int i = 0; i < 20; i++) printf("[LAYER 2] PSUM [%d] : %d\n", i, c5_mac[i * 6]);
        }
        bias_add_module(c5_mac, c5_bias, scale_c3_out, scale_c5_weight, scale_c5_bias, M_C5, E_C5, F_C5);
        relu_activation_module(c5_mac, M_C5 * E_C5 * F_C5);
        requantize_to_int8_module(c5_mac, c5_out, scale_c3_out, scale_c5_weight, scale_c5_out, M_C5 * E_C5 * F_C5);
        if (img_idx == 0) {
            for(int i = 0; i < 20; i++) printf("[LAYER 2] POST/POOL [%d] : %d\n", i, c5_out[i * 6]);
        }

        // ---------------- [Layer 3: FC6] ----------------
        conv2d_mac_module(c5_out, f6_weight, f6_mac, IN_F6, OUT_F6, 1, 1, 1, 1, 1, 1);
        if (img_idx == 0) {
            printf("\n=================================================\n");
            printf("[INFO] Starting Layer 3 (FC6) Calculation...\n");
            printf("=================================================\n");
            for(int i = 0; i < 14; i++) printf("[LAYER 3] PSUM [%d] : %d\n", i, f6_mac[i * 6]);
        }
        bias_add_module(f6_mac, f6_bias, scale_c5_out, scale_f6_weight, scale_f6_bias, OUT_F6, 1, 1);
        relu_activation_module(f6_mac, OUT_F6);
        requantize_to_int8_module(f6_mac, f6_out, scale_c5_out, scale_f6_weight, scale_f6_out, OUT_F6);
        if (img_idx == 0) {
            for(int i = 0; i < 14; i++) printf("[LAYER 3] POST/POOL [%d] : %d\n", i, f6_out[i * 6]);
        }

        // ---------------- [Layer 4: Output] ----------------
        conv2d_mac_module(f6_out, output_weight, output_mac, IN_OUT, OUT_OUT, 1, 1, 1, 1, 1, 1);
        // ★ pre-bias(순수 MAC) 10개 출력 → Verilog TB의 Output_PreBias[0..9] 와 1:1 대응
        //   (iter0 bank0~5 = filter0~5 -> output_mac[0~5], iter1 bank0~3 = filter6~9 -> output_mac[6~9])
        if (img_idx == 0) {
            printf("\n=================================================\n");
            printf("[INFO] Starting Layer 4 (Output) Calculation...\n");
            printf("=================================================\n");
            for(int i = 0; i < OUT_OUT; i++) printf("[LAYER 4] Output_PreBias  [%d] : %d\n", i, output_mac[i]);
        }

        // Output 레이어는 bias만 더하고(ReLU/Requant 없음) 그 값으로 argmax 한다.
        bias_add_module(output_mac, output_bias, scale_f6_out, scale_output_weight, scale_output_bias, OUT_OUT, 1, 1);

        // ★ post-bias 최종 점수 10개 출력 → Verilog TB의 Output_PostBias[0..9] 와 1:1 대응
        //   (하드웨어의 biased_psum = psum_out + cur_bias 와 동일한 값)
        if (img_idx == 0) {
            for(int i = 0; i < OUT_OUT; i++) printf("[LAYER 4] Output_PostBias [%d] : %d\n", i, output_mac[i]);
        }

        clock_t end_time = clock();
        total_inference_time += (double)(end_time - start_time) / CLOCKS_PER_SEC;

        // argmax (post-bias 최종 점수 기준)
        int best_class = 0;
        int32_t max_score = output_mac[0];
        for (int i = 1; i < OUT_OUT; i++) {
            if (output_mac[i] > max_score) {
                max_score = output_mac[i];
                best_class = i;
            }
        }
        if (best_class == label_val) correct_cnt++;

        if (img_idx == 0) {
            printf("\n=================================================\n");
            printf("[SUCCESS] Layer-by-layer dump (image 0) Finished!\n");
            printf("=================================================\n");
        }
        if ((img_idx + 1) % 1000 == 0) {
            printf("  [%5d / 10000] 장 완료...\n", img_idx + 1);
        }
    }

    fclose(fp_img); fclose(fp_lbl);

    float accuracy = (float)correct_cnt / 10000.0f * 100.0f;
    printf("\n======================================================\n");
    printf(" 최종 정확도(Accuracy): %.2f%% (%d / 10000)\n", accuracy, correct_cnt);
    printf(" 순수 연산 시간 (10,000장): %.4f 초\n", total_inference_time);
    printf("======================================================\n");

    return 0;
}