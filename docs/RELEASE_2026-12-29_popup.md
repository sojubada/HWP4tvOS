# HWP4tvOS (2026-12-29) — 문서를 가리지 않는 작은 창, 오른쪽 클릭 메뉴

애플TV 의 기본 알림창은 화면 전체를 덮는다. 고르기·입력·알림 창을 모두 앱이 그리는 작은 창으로 바꾸고, 누른 자리 옆에 띄운다.

## 쓰는 법

- 오른쪽 클릭 = 누른 자리 옆에 메뉴. ▸ 가 붙은 줄은 같은 자리에 하위 메뉴가 뜬다
- 메뉴 밖을 누르거나 Esc·리모컨 메뉴 단추 = 닫기. 밖에서 다시 오른쪽 클릭 = 그 자리에 새 메뉴
- 고른 것 위에서 누르면 고른 것을 그대로 두고, 다른 곳이면 그 자리로 옮긴 뒤 메뉴를 연다
- 입력 창은 키보드로 바로 친다(한/영, Tab 다음 칸, Enter 확인, Esc 취소). 칸 안에서도 오른쪽 클릭이 된다. 키보드가 없으면 칸에서 리모컨 가운데 단추 = 시스템 입력 창

## 들어간 것

| 기능 | 자리 |
|---|---|
| 작은 메뉴(다른 세 편집기와 같은 파일) | `HWP4tvOS/UI/PopMenu.swift` |
| 알림창을 작은 창으로 바꿔 띄우기 | `HWP4tvOS/UI/PopStyle.swift` 의 SmallWindow |
| 작은 입력 창 | `HWP4tvOS/UI/AskBox.swift` |
| 오른쪽 클릭 메뉴(글·표·넣기·문서) | `HWP4tvOS/UI/DocumentViewerViewController.swift` 의 presentContextMenu |
| 오른쪽 클릭 메뉴(개체) | `HWP4tvOS/UI/Features/FeatureKeys.swift` 의 presentObjectMenu |
| 글자 크기 고르기(8~48pt·직접 적기) | presentFontSizeMenu |
| 시뮬레이터 시험 | `HWP4tvOS/App/Autopilot.swift`, `tests/sim/right-click.txt`, `.github/workflows/sim.yml` |

## 고친 것

@F@
## 시험

@H@

**실제 애플TV 와 실제 마우스 중계기에서는 아직 확인하지 못했다.** 시뮬레이터에서 마우스 신호를 앱의 입구에 넣어 시험했다.

## 기기에서 볼 것

- [ ] 3m 거리에서 메뉴 글자 크기가 읽히는지(지금 24pt 굵게)
- [ ] 긴 메뉴(▼ 표시)를 휠로 넘기기
- [ ] 리모컨만으로 메뉴 고르기·닫기, 입력 창에서 시스템 입력 창 열기

## 문제가 생기면

- 설치 되돌리기: 이전 릴리즈의 tipa
- 시스템 알림창으로 되돌리기: `PopStyle.swift` 의 SmallWindow.swap 첫 줄을 `return vc` 로 바꾼다
- 로그: `menu | name= items= at= size=`(뜬 자리와 크기) · `menu pick | name= item=`(고른 줄) · `ask | name= fields= at=`(입력 창)
