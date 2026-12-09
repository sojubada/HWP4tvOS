# 릴리즈 기록 — v20261210-0706 (2단계 첫 릴리즈)

단계: 2단계(뷰어) 확인용 첫 릴리즈 · 기능 원장 기준: `docs/hwpedit-feature-matrix.md`
빌드: CI run 48404477293(workflow_dispatch) · 대상 커밋 `6c1083c`(앱 코드는 `0962200` 과 같음, 그 뒤는 문서·워크플로만) · tipa 18,596,813바이트
설치: https://github.com/sojubada/HWP4tvOS/releases/download/v20261210-0706/HWP4tvOS.tipa

이번 릴리즈의 목적: **쪽이 기기에서 실제로 그려지는가**를 처음 확인한다.
(애플TV 빌드에서는 엔진의 `render` 가 native-skia 전용이라 featureDisabled → 포크 확장 `renderPagePdf` 로 우회)

## 1. 이번에 들어간 기능

| 기능 | 커밋 | 되돌리는 법 |
|---|---|---|
| 1단계 뼈대·DiagLog·진단 화면 (첫 기기 투입) | `3fb1125` 이전 | — (기반) |
| 엔진 확장 `renderPagePdf` — 쪽 SVG(글꼴 경로 직접) → usvg → svg2pdf → PDF 바이트 | `28445f3`, `2cfbef4` | `rust/patch-rhwp.py` 에서 ext 패치 3종 제거 |
| Swift 쪽 그리기: `renderPagePdf` → CGPDFDocument → 비트맵, engineMs·rasterMs 분리 로그 | `0962200` | `git revert 0962200` |
| 번들 글꼴: Pretendard 보통·굵게, 나눔명조 보통·굵게 (OFL, CI 가 받음) | `0962200` | `scripts/fetch-fonts.sh`·project.yml `Fonts` 제거 |

## 2. 끄는 스위치

| 기능 | 어디서 끄는가 |
|---|---|
| 쪽 그리기 경로 | **런타임 스위치 없음** — 애플TV 빌드에는 대체 경로(`render`)가 없어 끌 대상이 없다. 다시 짓기로만 되돌린다 |
| 로그 레벨·카테고리 | 진단 화면 → 카테고리별 레벨 (Render 를 debug 로) |

## 3. 되돌리는 순서

1. `git revert 0962200` (Swift 경로·글꼴)
2. `rust/patch-rhwp.py` 의 `patch_native_cargo_deps`·`install_ext_module`·`patch_session_request` 를 steps 에서 빼고 CI

## 4. 기기에서 볼 것 (로그 단서)

| 확인할 것 | 볼 로그 줄 | 정상 값 |
|---|---|---|
| 번들 글꼴이 읽혔는가 | `[Render] 번들 글꼴 n=… 이름=…` | `n=4` (경고 `번들 글꼴 없음` 이 나오면 실패) |
| 쪽이 그려지는가 | `[Render] page p=0 … pt=…x… px=…x… pdfBytes=…` | `pdfBytes` > 0, 화면에 쪽 표시 |
| 엔진·래스터 시간 | 같은 줄 `engineMs=… rasterMs=…` | 기록만 한다(30ms 기준은 3단계). `engineMs` 가 수백 ms 이상이면 알려진 문제 ① |
| 한글이 찍히는가 | 화면 | 원 글꼴이 아니어도 고딕·명조 중 하나로 글자가 보이면 통과 |
| 실패 원인 | `[Render] page 실패 … error=` | `PDF 디코딩 실패` / `잘못된 래스터 크기` / 엔진 `code` 를 그대로 적어 주실 것 |
| 메모리 | 진단 화면 footprint | 1,400MB 미만 |

로그 회수: 진단 화면 → 로그 내보내기(AirDrop) 또는 NAS 전송.

## 5. 알려진 문제

| 증상 | 원인 | 다음 묶음에서 처리 |
|---|---|---|
| 쪽마다 엔진 시간이 길 수 있음 | ext 가 쪽마다 글꼴 4개(약 9MB)를 다시 읽어 usvg 글꼴 DB 를 만든다 | 글꼴 DB 를 세션당 한 번만 만들기 |
| 원 글꼴과 모양이 다름 | 문서 글꼴명(함초롬바탕 등)이 번들에 없어 usvg 대체 글꼴로 그림 | 글꼴명 별칭 표 |
| 요청 인코딩 단위 시험이 실제로 돈 적 없음 | 시뮬레이터 빌드가 기기용 Rust 라이브러리를 링크하다 실패, `continue-on-error` 로 가려짐 | 시뮬레이터에서는 라이브러리 제외 |
| CI Rust 빌드 37분(캐시 무효) | cargo 캐시 키 문제로 추정 | 캐시 키 점검 |
