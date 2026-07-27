// =================================================================
// main_board.c
//   Zybo-Z7-20 베어메탈(Standalone) LeNet-5 가속기 10,000장 검증.
//
//   [흐름] (C 골든레퍼런스 main.c 의 10,000장 루프를 그대로 하드웨어로 매핑)
//     1) SD카드 마운트 -> weight/images/labels .bin 을 DDR 로 읽기
//     2) 가중치 6뱅크를 DMA(MM2S)로 1회 로드
//     3) 10,000장 루프: 이미지1장 DMA -> start -> done 폴링 -> argmax 읽기 -> 라벨비교
//     4) UART 로 정확도 출력
//
//   [주소] (xparameters.h 에서 확인)
//     AXI DMA        BASE = 0x40400000
//     CNN AXI-Lite   BASE = 0x40000000
//
//   [CNN 레지스터 맵] (word offset)
//     0x00 CONTROL    (W) : bit0=1 쓰면 start 펄스
//     0x04 STATUS     (R) : bit0=done, bit1=load_busy, bit2=acc_busy, bit3=result_valid
//     0x08 LOAD_TARGET(RW): bits[2:0] 다음 DMA 스트림 대상 (0:input, 1~6:weight bank)
//     0x0C ARGMAX     (R) : bits[3:0]=예측숫자, bit8=valid
//     0x10~0x34 RESULT0~9 (R): 10개 클래스 최종점수(signed 32bit) - 디버그용
//
//   [주의] 베어메탈에서 DMA 전송 전에는 반드시 Xil_DCacheFlushRange 로
//          해당 DDR 버퍼를 flush 해야 DMA 가 최신 데이터를 읽는다.
//
//   [SD카드 (6) 에러 대응]
//     - 마운트 후 루트 디렉토리를 실제로 열어(f_opendir) 초기화를 확정.
//     - 파일명에 드라이브 번호 "0:/" 를 명시.
//     - xilffs 의 use_lfn = 1 이어야 함(BSP 설정).
//
//   [DMA 진단 로그]
//     - 초기화 후 DMA/CNN 베이스 주소를 찍는다.
//     - DMA timeout 시 MM2S_DMASR(DMA 상태)와 CNN STATUS(load_busy)를 찍는다.
//
//   NOTE: printf/xil_printf logs are English only.
// =================================================================

#include <stdio.h>
#include "xparameters.h"
#include "xil_printf.h"
#include "xil_io.h"
#include "xil_cache.h"
#include "xaxidma.h"
#include "ff.h"          // FatFs (xilffs)

// -------------------- 하드웨어 주소 --------------------
#define DMA_BASE        XPAR_AXI_DMA_0_BASEADDR       // 0x40400000
#define CNN_BASE        XPAR_CNN_SYSTEM_TOP_0_BASEADDR // 0x40000000

// CNN 레지스터 오프셋(바이트)
#define REG_CONTROL     0x00
#define REG_STATUS      0x04
#define REG_LOAD_TARGET 0x08
#define REG_ARGMAX      0x0C

// -------------------- 데이터 크기 --------------------
#define N_IMG           10000
#define IMG_BYTES       1024        // 32x32 padded, int8
#define WEIGHT_BYTES    10323       // 뱅크당 가중치 바이트 수
#define N_WEIGHT_BANK   6

// -------------------- DDR 버퍼 (전역: 스택 넘침 방지) --------------------
static u8 img_buf   [N_IMG * IMG_BYTES];            // 10,240,000 bytes
static u8 weight_buf[N_WEIGHT_BANK * WEIGHT_BYTES]; // 6 * 10323
static u8 label_buf [N_IMG];                        // 10000

// DMA 인스턴스
static XAxiDma AxiDma;

// FatFs 객체
static FATFS fatfs;

// -------------------- CNN 레지스터 접근 매크로 --------------------
static inline void  cnn_write(u32 off, u32 val) { Xil_Out32(CNN_BASE + off, val); }
static inline u32   cnn_read (u32 off)           { return Xil_In32(CNN_BASE + off); }

// =================================================================
// SD카드에서 파일 하나를 DDR 버퍼로 읽기
// =================================================================
static int sd_read_file(const char *fname, u8 *dst, u32 expect_bytes)
{
    FIL fil;
    FRESULT fr;
    UINT br;

    // 카드가 아직 준비 안 됐으면(fr=6 등) 몇 번 재시도
    {
        int op_try;
        fr = FR_NOT_READY;
        for (op_try = 0; op_try < 5; op_try++) {
            fr = f_open(&fil, fname, FA_READ);
            if (fr == FR_OK) break;
            for (volatile u32 d = 0; d < 10000000u; d++) { }
        }
    }
    if (fr != FR_OK) {
        xil_printf("  [ERR] f_open %s failed (%d)\r\n", fname, fr);
        return -1;
    }
    fr = f_read(&fil, dst, expect_bytes, &br);
    f_close(&fil);
    if (fr != FR_OK) {
        xil_printf("  [ERR] f_read %s failed (%d)\r\n", fname, fr);
        return -1;
    }
    if (br != expect_bytes) {
        xil_printf("  [ERR] %s size mismatch: got %u, expect %u\r\n", fname, br, expect_bytes);
        return -1;
    }
    xil_printf("  [OK] loaded %s : %u bytes\r\n", fname, br);
    return 0;
}

// =================================================================

static int dma_send(u8 *src, u32 length)
{
    int status;

    Xil_DCacheFlushRange((UINTPTR)src, length);

    status = XAxiDma_SimpleTransfer(&AxiDma, (UINTPTR)src, length, XAXIDMA_DMA_TO_DEVICE);
    if (status != XST_SUCCESS) {
        xil_printf("  [ERR] DMA start failed (status=%d) DMASR=0x%08x\r\n",
                   status, Xil_In32(DMA_BASE + 0x04));
        return -1;
    }

    u32 guard = 0;
    while (XAxiDma_Busy(&AxiDma, XAXIDMA_DMA_TO_DEVICE)) {
        if (++guard > 100000000u) {
            xil_printf("  [ERR] DMA timeout DMASR=0x%08x CNN_STATUS=0x%08x\r\n",
                       Xil_In32(DMA_BASE + 0x04), cnn_read(REG_STATUS));
            return -1;
        }
    }
    return 0;
}

// =================================================================
// 가중치 6뱅크 로드 (최초 1회)
// =================================================================
static int load_weights(void)
{
    // AXI-Lite 동작 확인 (진단)
    cnn_write(REG_LOAD_TARGET, 3);
    xil_printf("[TEST] LOAD_TARGET write=3 read=%u\r\n", cnn_read(REG_LOAD_TARGET));
    xil_printf("[TEST] STATUS = 0x%08x\r\n", cnn_read(REG_STATUS));

    int b;
    for (b = 0; b < N_WEIGHT_BANK; b++) {
        xil_printf("[LOAD] weight bank %d start (target=%d)...\r\n", b, b + 1);
        cnn_write(REG_LOAD_TARGET, (u32)(b + 1));

        u8 *src = weight_buf + (u32)b * WEIGHT_BYTES;
        if (dma_send(src, WEIGHT_BYTES) != 0) {
            xil_printf("[ERR] weight bank %d DMA failed\r\n", b);
            return -1;
        }
        xil_printf("[LOAD] weight bank %d done.\r\n", b);
    }
    xil_printf("[LOAD] 6 weight banks loaded.\r\n");
    return 0;
}

// =================================================================
// 이미지 1장 추론
// =================================================================
static int infer_one(int img_idx)
{
    u8 *src = img_buf + (u32)img_idx * IMG_BYTES;

    // 1) 입력 BRAM 으로 이미지 스트리밍
    cnn_write(REG_LOAD_TARGET, 0);
    if (dma_send(src, IMG_BYTES) != 0) return -1;

    // 2) start (CONTROL bit0=1, self-clear)
    cnn_write(REG_CONTROL, 0x1);

    // 3) done 폴링 (STATUS bit0)
    u32 guard = 0;
    while ((cnn_read(REG_STATUS) & 0x1) == 0) {
        guard++;
        if (guard > 200000000u) {
            xil_printf("[ERR] img %d done timeout\r\n", img_idx);
            return -1;
        }
    }

    // 4) argmax 읽기 (bits[3:0])
    u32 rd = cnn_read(REG_ARGMAX);
    return (int)(rd & 0xF);
}

int main(void)
{
    int status;
    FRESULT fr;

    xil_printf("\r\n=================================================\r\n");
    xil_printf("[SYSTEM] LeNet-5 Accelerator - 10000 image test\r\n");
    xil_printf("=================================================\r\n");

    // -------------------- DMA 초기화 --------------------
    XAxiDma_Config *cfg = XAxiDma_LookupConfig(DMA_BASE);
    if (!cfg) {
        xil_printf("[ERR] DMA config lookup failed\r\n");
        return -1;
    }
    status = XAxiDma_CfgInitialize(&AxiDma, cfg);
    if (status != XST_SUCCESS) {
        xil_printf("[ERR] DMA init failed\r\n");
        return -1;
    }
    XAxiDma_IntrDisable(&AxiDma, XAXIDMA_IRQ_ALL_MASK, XAXIDMA_DEVICE_TO_DMA);
    XAxiDma_IntrDisable(&AxiDma, XAXIDMA_IRQ_ALL_MASK, XAXIDMA_DMA_TO_DEVICE);
    xil_printf("[INIT] DMA ready.\r\n");

    // 진단: 실제 사용 중인 주소 확인
    xil_printf("[DBG] DMA_BASE = 0x%08x\r\n", (u32)DMA_BASE);
    xil_printf("[DBG] CNN_BASE = 0x%08x\r\n", (u32)CNN_BASE);

    // DMA 상태 확인 (매핑된 주소만!)
    xil_printf("[SCAN] DMACR(0x00) = 0x%08x\r\n", Xil_In32(DMA_BASE + 0x00));
    xil_printf("[SCAN] DMASR(0x04) = 0x%08x\r\n", Xil_In32(DMA_BASE + 0x04));

    // -------------------- SD카드 마운트 & 준비 확정 --------------------
    {
        int mnt_try;
        fr = FR_NOT_READY;
        for (mnt_try = 0; mnt_try < 10; mnt_try++) {
            fr = f_mount(&fatfs, "0:/", 1);
            if (fr == FR_OK) {
                DIR dir;
                FRESULT fr2 = f_opendir(&dir, "0:/");
                if (fr2 == FR_OK) {
                    f_closedir(&dir);
                    break;
                }
                fr = fr2;
            }
            xil_printf("[WARN] SD not ready, retry %d (fr=%d)\r\n", mnt_try, fr);
            for (volatile u32 d = 0; d < 30000000u; d++) { }
        }
        if (fr != FR_OK) {
            xil_printf("[ERR] SD mount/ready failed (%d)\r\n", fr);
            return -1;
        }
    }
    xil_printf("[INIT] SD card mounted & ready.\r\n");

    // -------------------- 파일 로드 (DDR로) --------------------
    xil_printf("[LOAD] Reading files from SD...\r\n");

    static const char *wnames[N_WEIGHT_BANK] = {
        "0:/weight_c0.bin", "0:/weight_c1.bin", "0:/weight_c2.bin",
        "0:/weight_c3.bin", "0:/weight_c4.bin", "0:/weight_c5.bin"
    };
    int b;
    for (b = 0; b < N_WEIGHT_BANK; b++) {
        if (sd_read_file(wnames[b], weight_buf + (u32)b * WEIGHT_BYTES, WEIGHT_BYTES) != 0)
            return -1;
    }
    if (sd_read_file("0:/images.bin", img_buf,  N_IMG * IMG_BYTES) != 0) return -1;
    if (sd_read_file("0:/labels.bin", label_buf, N_IMG)            != 0) return -1;

    // -------------------- 가중치 로드 (PL BRAM 으로) --------------------
    if (load_weights() != 0) return -1;

    // -------------------- 10,000장 추론 루프 --------------------
    xil_printf("\r\n[RUN] Inferring %d images...\r\n", N_IMG);

    int correct = 0;
    int i;
    for (i = 0; i < N_IMG; i++) {
        int pred = infer_one(i);
        if (pred < 0) {
            xil_printf("[ERR] inference failed at img %d\r\n", i);
            return -1;
        }
        if (pred == (int)label_buf[i]) {
            correct++;
        }
        if (((i + 1) % 1000) == 0) {
            xil_printf("  [%5d / %d] done, running correct = %d\r\n",
                       i + 1, N_IMG, correct);
        }
    }

    // -------------------- 최종 정확도 --------------------
    int acc_x100 = (correct * 10000) / N_IMG;  // 9900 -> 99.00%
    xil_printf("\r\n======================================================\r\n");
    xil_printf(" Final Accuracy : %d.%02d %% (%d / %d)\r\n",
               acc_x100 / 100, acc_x100 % 100, correct, N_IMG);
    xil_printf("======================================================\r\n");

    return 0;
}