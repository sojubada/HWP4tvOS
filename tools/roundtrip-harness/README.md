# 왕복 시험 하네스

파일마다 **열기 → 숫자 세기 → 글자 1개 넣기 → 저장 → 다시 열기 → 숫자 대조**를 돌린다.
hwpx 는 추가로 **무편집 보존**(`roundtrip_ir_diff`)도 본다.

## 쓰는 법

```sh
cargo build --release
RT_SUMMARY=/tmp/summary.txt ./target/release/rtharness <샘플폴더> [최대개수] > result.csv 2>/dev/null
```

- stdout = CSV 한 줄씩. stderr 는 rhwp 의 `LAYOUT_OVERFLOW` 진단으로 시끄러우니 버린다.
- 요약은 `RT_SUMMARY` 경로에 쓴다.

## 2026-12-05 측정 (300건, release, x86-64)

| 형식 | 건수 | 왕복 통과 | 불일치 | 열기 실패 |
|---|---|---|---|---|
| HWPX | 96 | 95 (99.0%) | **0** | 1 (암호) |
| HWP 5.0 | 185 | 184 (99.5%) | **0** | 1 (암호) |
| HWP 3.0 | 19 | 3 (15.8%) | **15** | 1 (암호) |

→ **HWP 3.0 은 저장하면 글자가 사라진다. 읽기 전용으로 둔다.**
형식은 확장자가 아니라 **파일 머리글**(`HWP Document File V3.00`)로 판정한다.

결과 원본: `docs/stage0/roundtrip-300.csv`, `docs/stage0/roundtrip-300-summary.txt`

## 알려진 한계

- 편집 지점을 본문 최상위 문단에서만 찾는다 → 글이 표·글상자 안에만 있는 문서 87건은 편집을 못 걸었다.
- 암호 문서에 암호를 주지 않는다 → 열기 실패로 잡힌다.
- 편집이 **글자 1개 삽입**뿐이다. 서식·표·개체 편집은 아직 안 본다.
