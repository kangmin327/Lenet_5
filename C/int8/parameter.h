#ifndef PARAMETER_H
#define PARAMETER_H

// ==========================================
// 0. Raw Input Image (순정 입력 데이터)
// ==========================================
#define C_IN 1
#define H_RAW 28       // 텍스트 파일에서 읽어올 실제 가로 길이
#define W_RAW 28       // 텍스트 파일에서 읽어올 실제 세로 길이
#define PAD_SIZE 2     // 양옆에 덧댈 0의 개수 (28 + 2*2 = 32)

// ==========================================
// 1. Conv1 (C1) - 패딩된 32x32 이미지를 입력받음
// ==========================================
#define C_C1 1
#define M_C1 6
#define R_C1 5
#define S_C1 5
#define H_C1 32        // 패딩된 후의 가로 (H_RAW + 2*PAD_SIZE)
#define W_C1 32        // 패딩된 후의 세로 (W_RAW + 2*PAD_SIZE)
#define E_C1 28
#define F_C1 28

// ==========================================
// 2. Pool2 (S2)
// ==========================================
#define K_S2 2
#define STRIDE_S2 2
#define E_S2 14
#define F_S2 14

// ==========================================
// 3. Conv3 (C3)
// ==========================================
#define C_C3 6
#define M_C3 16
#define R_C3 5
#define S_C3 5
#define H_C3 14
#define W_C3 14
#define E_C3 10
#define F_C3 10

// ==========================================
// 4. Pool4 (S4)
// ==========================================
#define K_S4 2
#define STRIDE_S4 2
#define E_S4 5
#define F_S4 5

// ==========================================
// 5. Conv5 (C5) 
// ==========================================
#define C_C5 16
#define M_C5 120
#define R_C5 5
#define S_C5 5
#define H_C5 5
#define W_C5 5
#define E_C5 1
#define F_C5 1

// ==========================================
// 6. FC6 (F6)
// ==========================================
#define IN_F6 120
#define OUT_F6 84

// ==========================================
// 7. Output
// ==========================================
#define IN_OUT 84
#define OUT_OUT 10

#endif