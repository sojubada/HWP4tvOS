# 릴리즈 2026-12-11 (3) — 3단계 편집 코어 + 4단계 1차 + 키보드 설정

## 커밋
| 커밋 | 내용 |
|---|---|
| `da3deaa` | 3단계: 글자 넣기·지우기, 두벌식 한글 조합, 되돌리기, 복사·오려두기·붙이기, 오른쪽 클릭 편집 메뉴 |
| `91071c2` | 키보드 설정(자판 특성 기억), 4단계 1차: 사본 저장(.hwpx)·검증·NAS 올리기, 찾기·바꾸기, 글자 모양, 정렬. 포크 확장 요청 5종 |
| `dbff62c`·`99dba86` | Gemini 검증 1·2차 반영(조합·재시도·캐럿 경쟁·키 되풀이·닫기 순서·찾기 엄격 비교·설정 화면 먹통 등) |

## 기기에서 볼 것
- 테스트 시트(Claude Sheet "HWP4tvOS 3·4단계 기능 테스트 시트") 1~61번.
- 로그: `keyboard profile saved`, `edit intent=… ms=`, `edit refused`, `stale retry`, `save … bytes= pages=`, `save upload`, `context menu action=`.

## 끄는 스위치·되돌리기
- 편집이 문제면: `git revert` 로 `da3deaa` 이후 되돌림. 엔진 포크 확장만 문제면 `rust/patch-rhwp.py` 의 `patch_session_edit_requests`·`patch_editor_hook` 를 목록에서 뺀다(엔진 다시 빌드).

## 알려진 한계
- 표 칸 안·조판 부호 문단 편집 불가(상태줄 '편집 불가'), hwp 원형식 저장은 6단계, 시스템 클립보드 없음(앱 안).
- 글자 모양 뒤 쪽 다시 나누기는 엔진 지연 조판에 맡김 — 시트 60번으로 확인.
