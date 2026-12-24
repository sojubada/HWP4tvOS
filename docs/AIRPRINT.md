# 인쇄(FL-29) — AirPrint

2026-12-24. tvOS 에는 `UIPrintInteractionController` 가 없어, 앱이 프린터를 직접 찾아(Bonjour) IPP 로 보냅니다.

## 쓰는 법
- `Ctrl+P` 또는 `Alt+P`, 리본 파일 탭의 **인쇄**. 내보내기 메뉴는 `Ctrl+Shift+P` 로 옮겼습니다.
- 처음 열 때 tvOS 가 로컬 네트워크 허용을 물으면 **허용**해야 프린터가 보입니다.
- 목록에 없으면 "주소로 추가" 에 `192.168.0.20` 이나 `ipp://…` 를 넣습니다.
- 인쇄하는 동안 `Ctrl+P` 를 다시 누르면 취소 창이 나옵니다.

## 보내는 형식
| 프린터가 받는 것 | 보내는 것 |
|---|---|
| `image/urf`(AirPrint 프린터 모두) | URF, 300dpi(곱게 = 600dpi 까지) |
| `image/pwg-raster` | PWG 래스터 |
| `application/pdf` 만 | PDF |

쪽은 512줄씩 그려 파일로 쓰면서 보내므로 쪽 수가 많아도 메모리가 늘지 않습니다. 임시 파일은 앱의 `Caches/Print` 에만 두고 끝나면 지웁니다.

연결은 암호화(ipps)부터 해 보고 안 되면 ipp 로 합니다. 프린터 인증서는 스스로 서명한 것이 보통이라, 고른 그 프린터에 한해 확인 없이 받아들입니다.

## 아직 안 되는 것
- **실제 프린터로는 아직 찍어 보지 못했습니다**(시험은 모두 CUPS 가상 프린터)
- 비밀번호(PIN·계정)를 요구하는 프린터, JPEG 만 받는 프린터
- 용지함·용지 종류 고르기, 한 장에 여러 쪽

## 문제를 볼 때 로그 단서
`printer found` 찾은 수 · `printer info` 형식·해상도·양면 · `print send` 바이트·쪽 · `print job` 프린터가 준 상태 · `print done` · `print fail` 까닭

## 시험
- `tests/print/run.sh`(`print-smoke.yml`): CUPS 의 가상 프린터로 보낸 URF·PWG 를 CUPS 풀개로 다시 풀어 화소 합을 맞춥니다.
- tvdev 시험표 901~912: 시뮬레이터에서 인쇄 창부터 끝까지.
- 되돌리기: `DocumentViewerViewController` 의 `FL-29` 경우와 단축키 두 줄, `HWP4tvOS/Print`, `PrintFeatures.swift`.
