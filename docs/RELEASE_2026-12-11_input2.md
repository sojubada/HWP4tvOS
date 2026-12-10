# 릴리즈 2026-12-11 (2) — 입력 검증 반영 · 기기 안 문서 열기

## 커밋
`bfb7945` 한 개. 근거: Gemini 검증 13건을 원문과 대조해 11건 반영, 2건 기각. 2026-12-11 기기 로그 2건.

| 반영 | 내용 |
|---|---|
| X1 백그라운드 | releaseLink 뒤 끊김 콜백이 연결을 다시 걸던 것 → linkHeld 로 막음. 복귀 때 이중 연결(로그: connect·services 두 번) 방지, 전원 확인 |
| X1 경합 | 통계 숫자를 블루투스 큐에서 읽음, isConnected 는 메인 값 |
| 끊김·전환 중 끌기 | 대상에 뗌(pointerUp)을 보내고 버튼 상태를 비움 |
| 클릭 | 포커스 이동이 거부되면 실행하지 않음(다른 단추 눌림 방지) |
| 단추 이중 실행 | UIControl 에 사건 하나만 보냄(로그: 진단·입력 탐침 화면이 두 번 열림) |
| 문서 모드 리모컨 | AppApplication 에서 포커스 엔진보다 먼저 가로챔(포커스된 리본 단추가 선택을 먹던 문제) |
| 잘린 단추 | 스크롤로 가려진 단추는 클릭 대상에서 제외 |
| 키보드 | 쪽 키는 수식키 없을 때만, 시스템 입력 화면이면 키를 시스템에 넘김 |
| 알림창 handler | 블록 형 확인 후 호출 |
| 오른쪽 클릭(Rob) | 문서 위 = 기능 메뉴 자리(3단계, 지금은 무동작), 리본 = 클릭, 그 밖 = 뒤로 |
| 기기 안 문서(Rob) | 첫 화면 "문서 열기 (기기 안)" — Caches/NasDocs·tmp·Documents 의 hwp·hwpx |
| 느린 요청 | 쪽 그리기 기준 500ms |

기각: 쪽 번호 0/1 (이미 RhwpRequest.wirePage 에서 변환, 로그상 1쪽부터 정상), setNeedsFocusUpdate 대상(로그 misses=0, 증거 없음 — 보류).

## 되돌리기
`git revert bfb7945`

## 기기에서 볼 것
- 문서 모드에서 리모컨 가운데 누름 → `viewer mode mode=ribbon` 만, 리본 단추는 눌리지 않아야 함
- 진단·입력 탐침 한 번 클릭에 `screen enter` 한 줄, `activate ... event=primary`
- 홈으로 나갔다 오기: `x1 release` → `x1 disconnected` 뒤 재연결은 `x1 reconnect` 한 번, connect 한 줄
- 첫 화면 "문서 열기 (기기 안)" → `local list docs=N`
- 문서 위 오른쪽 클릭 → `context menu pending=stage3`(문서가 닫히지 않음), 리본 위 오른쪽 클릭 → `activate`
