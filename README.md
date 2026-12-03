# HWP4tvOS

애플TV(tvOS 16.6, TrollStore)용 한글문서(hwp/hwpx) 편집기.

- 목표: 한글 기능 **98%** (기능 원장 412항목 중 395항목)
- 기반: [`edwardkim/rhwp`](https://github.com/edwardkim/rhwp) (MIT) — 파싱·조판·렌더·저장·편집 커맨드
- 렌더 경로: rhwp Paint IR → 쪽 SVG → PDF → CoreGraphics (Argo에서 검증된 경로)
- 배포: GitHub Releases의 `.tipa`를 TrollStore로 설치

## 문서 (먼저 읽을 것)

| 문서 | 내용 |
|---|---|
| `docs/hwpedit-feature-matrix.md` | **기능 원장** — 기능 ID·단축키·단계. 설계·코드·시험의 유일한 출처 |
| `docs/hwpedit-tvos-design.md` | 상세 설계 |
| `docs/hwpedit-tvos-plan.md` | 단계별 실행계획 |
| `docs/hwpedit-icon-spec.md` | 기능키 아이콘 설계서 |
| `docs/hwpedit-stage1-guide.md` | **1단계 작업 지침** — 지금 작업 중인 단계 |

## 지금 상태

**1단계** — 로그 인프라(DiagLog)·진단 화면·입력 탐침. 문서 기능은 아직 없습니다.

## 규칙

- `#if DEBUG`로 로그를 감싸지 않습니다. 릴리즈 빌드가 곧 실사용 빌드이므로, 끄는 수단은 진단 화면의 런타임 스위치입니다.
- 로그 한 줄에는 **숫자**가 들어갑니다(카운트·크기·ms·코드).
- 쓰기는 **앱 컨테이너 안**에서만 합니다. `Documents`·`Application Support`·`/var/mobile/Media/` 아래는 쓰지 않습니다.
- 빌드는 **GitHub Actions에서만**(`macos-15` + Xcode 16). 맥에서 빌드하지 않습니다.
- 릴리즈는 **묶음이 끝날 때만**. "로그를 더 보려고"는 릴리즈 사유가 아닙니다.
