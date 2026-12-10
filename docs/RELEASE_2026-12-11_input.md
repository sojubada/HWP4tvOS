# 릴리즈 2026-12-11 — 마우스·키보드·리모컨 입력 묶음

## 커밋
| 커밋 | 내용 |
|---|---|
| `a47a49d` | X1 중계기 연결(Mouse4tvOS 지침 §6 클라이언트), 커서·클릭(FocusDriver·PointerController), 키보드 탐색(AppApplication.sendEvent → KeyRouter), 문서 화면 문서/리본 모드 |
| `541d613` | 문서 화면: 시스템에 넘긴 누름만 ended를 넘김 — 모드를 바꾼 선택 누름이 리본 단추를 누르지 않게 |

## 조작
| | 문서 모드(기본) | 리본 모드 |
|---|---|---|
| 리모컨 | 좌우 쪽 넘김, 상하 스크롤, 가운데·▶︎ 리본으로, Menu 닫기 | 방향 이동, 누름 실행, Menu·▶︎ 문서로 |
| 키보드 | ←→·PgUp/PgDn·Space 쪽, ↑↓ 스크롤, Home/End, Tab 리본, Esc 닫기, ⌘= ⌘- ⌘0 ⌘9 ⌘D ⌘W | 방향 이동, Return 실행, Esc·Tab 문서로 |
| 마우스 | 문서 클릭 = 캐럿 위치, 휠 스크롤 | 올리면 포커스, 클릭 실행, 오른쪽 클릭 뒤로 |

그 밖의 화면: 방향키 포커스 이동, Return/Space 실행, Esc 뒤로, Tab 다음 항목. 마우스 클릭 = 그 자리 항목 실행. 글 입력 칸이 열려 있으면 키보드는 시스템에 넘긴다.

## 되돌리기
1. `git revert 541d613`
2. `git revert a47a49d` — main.swift 삭제·AppDelegate `@main` 복원이 같이 되돌아간다.

## 기기에서 볼 것(진단 로그)
- 마우스: `x1 found` → `x1 report ref id=02` / `id=01` → `x1 first report`, 60초마다 `x1 stats`, `pointer stats`
- 포커스: `focus moved` / `focus not moved`
- 문서 화면: `viewer mode document|ribbon`, 리모컨 좌우 한 번에 쪽만 넘어가는지
- 키보드: 첫 화면·NAS 목록에서 방향키·Return

## 알려진 한계
- 캐럿 표시와 글자 입력은 3단계.
- 렌더 요청 느림 경고(50ms 기준)가 쪽마다 뜬다 — 다음 묶음에서 renderPagePdf 기준 상향.
