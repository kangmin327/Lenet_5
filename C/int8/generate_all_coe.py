import os

def convert_txt_to_coe(txt_filename, coe_filename):
    if not os.path.exists(txt_filename):
        print(f"❌ 에러: {txt_filename} 파일이 없습니다!")
        return

    with open(txt_filename, 'r') as f:
        lines = [line.strip() for line in f if line.strip()]

    with open(coe_filename, 'w') as f:
        f.write("memory_initialization_radix=16;\n")
        f.write("memory_initialization_vector=\n")
        
        for idx, val in enumerate(lines):
            if idx == len(lines) - 1:
                f.write(f"{val};\n")
            else:
                f.write(f"{val},\n")
                
    print(f"✅ {coe_filename} 생성 완료! (데이터 {len(lines)}개)")

if __name__ == "__main__":
    print("="*50)
    print("🚀 Vivado BRAM용 COE 일괄 생성 스크립트 🚀")
    print("="*50)

    # 1. 입력 이미지 변환
    convert_txt_to_coe("ifmap_hex.txt", "ifmap.coe")

    # 2. 가중치 6개 뱅크 변환
    for i in range(6):
        convert_txt_to_coe(f"weight_c{i}.txt", f"weight_c{i}.coe")

    print("="*50)
    print("🎉 모든 변환 완료! Vivado BRAM IP에 업데이트해 주세요.")
    print("="*50)