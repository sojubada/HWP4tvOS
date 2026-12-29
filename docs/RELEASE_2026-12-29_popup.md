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

- **문서를 열거나 저장할 때 드물게 앱이 꺼질 수 있던 것**: 엔진 스레드를 기다리는 자리에서 실행기가 앱을 끄는 경우가 있었다(시뮬레이터에서 문서를 수십 번 여는 중 한 번 재현, `Engine/RhwpEngineThread.swift` 의 sync)
- 한글을 조합하는 중에 클릭하면 캐럿이 옮겨지지 않고 오른쪽 클릭 메뉴도 뜨지 않던 것(`Engine/CaretSelectionController.swift`)
- 문단 모양 창에서 문단 위·아래 간격이 실제의 두 배로 보이던 것
- 캐럿이 있을 때 다른 곳에서 오른쪽 클릭해도 옛 자리에 적용되던 것, 고르지 않은 개체 위에서 글 메뉴가 뜨던 것
- 칸을 여럿 고르고(F5) 오른쪽 클릭으로 복사하면 칸이 아니라 글로 복사되던 것
- 화면 전체를 덮던 문자표를 아래쪽 작은 창으로

## 시험

시뮬레이터(tvOS 26.2)에서 오른쪽 클릭 시험 58묶음 576단계 통과, 크래시 0([실행 52442641073](https://github.com/sojubada/HWP4tvOS/actions/runs/52442641073)). hwpx·hwp 새 문서와 실제 보도자료 hwp 에서 항목마다 엔진에 물어 결과를 확인했다. tvOS 16.x 시뮬레이터에서는 돌리지 않았다.

**실제 애플TV 와 실제 마우스 중계기에서는 아직 확인하지 못했다.** 시뮬레이터에서 마우스 신호를 앱의 입구에 넣어 시험했다.

## 기기에서 볼 것

- [ ] 3m 거리에서 메뉴 글자 크기가 읽히는지(지금 24pt 굵게)
- [ ] 긴 메뉴(▼ 표시)를 휠로 넘기기
- [ ] 리모컨만으로 메뉴 고르기·닫기, 입력 창에서 시스템 입력 창 열기

## 문제가 생기면

- 설치 되돌리기: 이전 릴리즈의 tipa
- 시스템 알림창으로 되돌리기: `PopStyle.swift` 의 SmallWindow.swap 첫 줄을 `return vc` 로 바꾼다
- 로그: `menu | name= items= at= size=`(뜬 자리와 크기) · `menu pick | name= item=`(고른 줄) · `ask | name= fields= at=`(입력 창)
