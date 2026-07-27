# -*- coding: utf-8 -*-
# =================================================================
# convert_to_bin.py
#   Lenet 데이터(16진수 텍스트) -> 바이너리(.bin) 변환기.
#   보드(SD카드)에서 DMA로 바로 쏘기 위해, 한 줄에 1바이트(2자리 16진수)로
#   저장된 텍스트 파일을 raw 바이트 파일로 바꾼다.
#
#   [사용법]
#     1) 이 파일을 원본 txt/hex 파일들이 있는 폴더(예: C:/A/Lenet_Data)에 둔다.
#     2) 그 폴더에서 실행:  python convert_to_bin.py
#     3) 같은 폴더에 .bin 파일들이 생성된다.
#
#   [변환 목록]
#     weight_c0~c5.txt -> weight_c0~c5.bin  (각 10323 바이트)
#     mnist_pad_all.hex -> images.bin       (10000장 x 1024 = 10,240,000 바이트)
#     labels_all.hex    -> labels.bin       (10000 바이트)
#
#   CRLF/LF, 빈 줄, 공백 모두 자동 처리한다.
# =================================================================

import os
import sys

# (입력 파일, 출력 파일, 기대 바이트 수(검증용, 모르면 None))
JOBS = [
    ("weight_c0.txt",   "weight_c0.bin", 10323),
    ("weight_c1.txt",   "weight_c1.bin", 10323),
    ("weight_c2.txt",   "weight_c2.bin", 10323),
    ("weight_c3.txt",   "weight_c3.bin", 10323),
    ("weight_c4.txt",   "weight_c4.bin", 10323),
    ("weight_c5.txt",   "weight_c5.bin", 10323),
    ("mnist_pad_all.hex", "images.bin",  10000 * 1024),  # 10,240,000
    ("labels_all.hex",    "labels.bin",  10000),
]

def convert_one(src, dst, expect):
    if not os.path.exists(src):
        print("  [SKIP] not found: %s" % src)
        return
    n = 0
    with open(src, "r") as fin, open(dst, "wb") as fout:
        buf = bytearray()
        for line in fin:
            tok = line.strip()          # CRLF/LF/공백 제거
            if tok == "":
                continue                # 빈 줄 무시
            val = int(tok, 16) & 0xFF   # 16진수 1바이트
            buf.append(val)
            n += 1
            if len(buf) >= 65536:       # 64KB씩 나눠 기록(대용량 대비)
                fout.write(buf)
                buf = bytearray()
        if buf:
            fout.write(buf)
    tag = "OK"
    if expect is not None and n != expect:
        tag = "WARNING (expected %d)" % expect
    print("  [%s] %s -> %s : %d bytes" % (tag, src, dst, n))

def main():
    print("=== Lenet txt/hex -> bin converter ===")
    for src, dst, expect in JOBS:
        convert_one(src, dst, expect)
    print("=== done ===")
    print("SD card files needed: weight_c0.bin ~ weight_c5.bin, images.bin, labels.bin")

if __name__ == "__main__":
    main()