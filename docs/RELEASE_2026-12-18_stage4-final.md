# 릴리즈 2026-12-18 — 4단계 마감(6·7차 + 제미나이 검증 반영)

## 커밋
| 커밋 | 내용 |
|---|---|
| `1feaf1d` | 4단계 6·7차: 첨자·음영·자간, 문단 위아래 간격, 쪽 나누기, 표 Tab 칸 이동·칸 주소, 찾기 대소문자, 찾아가기, 모양 복사·붙이기, 문서 정보·통계, 원본 덮어쓰기·.bak, 저장 검증 보고·ZIP 진단, PDF·txt 내보내기, 자동 저장·복구, 보기 기억, 캐시 비우기 |
| `75fcf43` | 제미나이 6·7차 검증 반영(FL-10 중복 갈래, .bak 안전 교체, NAS 실패 시 자동 저장본 보존, PDF 정리, 자동 저장 이름, range_text 오프셋, 캐럿 넘침 되살리기, 복구 조건, 저장 중 알림, ZipProbe, 번호 머리 글자 모양, 타이머 해제) |

## 기기에서 볼 것
- 테스트 시트 103~119번(앞 묶음 1~102번도 함께).
- 로그: `letterSpacing`, `edit intent=pageBreak`, `cellStep`, `find dialog matchCase=`, `goto page`, `format copied`,
  `format paste`, `doc stats`, `save … mode= zipEntries= zipOK=`, `save nas backup failed`, `save busy`,
  `export kind= pages= bytes=`, `export failed`, `autosave found ageSec=`, `autosave failed`, `selection fallback`, `cache cleared`.

## 끄는 스위치·되돌리기
- 앱 쪽: `git revert 75fcf43 1feaf1d`.
- 엔진 확장만: `rust/patch-rhwp.py` 요청 갈래 `Hwp4PageBreak`·`Hwp4DocStats`·`Hwp4RangeText`·`Hwp4PlainText`·`Hwp4ParaPropertiesAt` 와
  `para_adjust` 의 `spaceBefore/After` 갈래를 빼면 5차 상태(엔진 다시 빌드 약 40분).

## 알려진 한계·미룬 것
- 열 블록 선택(ED-05), 문단 세로 정렬(PA-23), 표 눈금 보기(TB-41), 쪽 설정 가져오기(FL-19), 사용자 정보(TL-08) → 5단계.
- 첨자 단축키 없음(⌘= 가 확대와 겹침) — 메뉴로만.
- 찾기 옵션은 대소문자만(온전한 낱말은 엔진에 없음).
- 원본 덮어쓰기는 hwpx 원본만(hwp 저장은 6단계).
- 병합한 표에서 Tab 칸 순서는 칸 목록 순서를 따름 — 시트 108번 결과로 판단.
