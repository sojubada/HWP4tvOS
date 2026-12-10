# HWP4tvOS

애플TV(tvOS 16.6, TrollStore)용 한글문서(hwp/hwpx) 편집기.

- 목표: 기능 원장 **381항목 중 343항목** — 커버리지 **91.2%** (`tools/count-matrix.py` 가 계산)
- 기반: [`edwardkim/rhwp`](https://github.com/edwardkim/rhwp) (MIT) — 파싱·조판·렌더·저장·편집 커맨드
- 렌더 경로: rhwp Paint IR → 쪽 SVG → PDF → CoreGraphics (Argo에서 검증된 경로)
- 배포: GitHub Releases의 `.tipa`를 TrollStore로 설치

## 문서 (먼저 읽을 것)

| 문서 | 내용 |
|---|---|
| `docs/hwpedit-feature-matrix.md` | **기능 원장** — 기능 ID·단축키·단계. 설계·코드·시험의 유일한 출처 |
| `docs/hwpedit-tvos-design.md` | 상세 설계 |
| `docs/hwpedit-tvos-plan.md` | 단계별 실행계획 |
| `docs/hwpedit-icon-spec.md` | 기능키 아이콘 규격 + 매핑표 **212개** — Tabler Icons(MIT) 채택 |
| `docs/hwpedit-stage1-guide.md` | 1단계 작업 지침 |
| `docs/hwpedit-engine-coverage.md` | **엔진 기능 대조** — rhwp 가 덮는 범위와 공백 33건. 커버리지 **91.2%** |
| `docs/hwpedit-session-abi-contract.md` | **세션 ABI 실제 계약** — 요청·응답의 글자 그대로의 모양. 상류 소스에서 읽어 적었다. 코드는 여기에 맞춘다 |
| `docs/hwpedit-stage0-findings.md` | **0단계 조사 결과** — rhwp에 편집기 세션 ABI가 이미 있다. **개정 12건 반영 완료** |
| `tools/count-matrix.py` | 원장을 읽어 커버리지·단계 분포를 **계산**하고 검산한다. 원장을 고치면 반드시 돌린다 |

## 지금 상태

**0·1단계 완료 · 2단계(문서 보기) 실기기 확인 중** — 릴리즈 `v20261210-0706`·`v20261210-2200`·2단계 세 번째.

- 0단계: 엔진 세션 ABI 확인, 왕복 300건 실측(hwpx·hwp5 불일치 0, **HWP 3.0 전멸 → 읽기 전용**),
  `ring` 소거(의존성 227→210), 설계·계획 개정 12건 반영.
- 1단계: 로그 인프라(DiagLog)·진단 화면·입력 탐침. 로그는 하루 20MB 상한·같은 줄 묶기, NAS WebDAV 로 60초마다 업로드.
- 2단계: 쪽 그리기는 포크 확장 `renderPagePdf`(SVG→svg2pdf→PDF) → CGPDFDocument(tvOS 는 native-skia 가 꺼져 `render` 불가).
  번들 글꼴 Pretendard·나눔명조(OFL, CI 에서 받음). 첫 화면 "문서 열기 (NAS)" 로 hwp·hwpx 를 연다.
- 쪽 번호: Swift 는 1부터, 엔진 요청은 0부터 — `RhwpRequest.wirePage` 한 곳에서 바꾼다.
- 다음(`next` 브랜치): 글꼴 DB 재사용·한글 글꼴명 → 번들 글꼴 연결.

## 아이콘

`HWP4tvOS/Resources/icons/` 에 **212개**가 들어 있습니다. 205개는 **Tabler Icons 3.55.0(MIT)**,
7개는 한글 고유 기능(한자 변환·덧말·강조점·외곽선·첫줄 들여쓰기·각주·미주)이라 같은 규격으로 그렸습니다.
`Resources/icons/LICENSE-tabler.txt` 는 MIT 표시 의무이므로 지우지 않습니다.
그룹별 대조표는 `docs/icons/*.png`.

## 규칙

- `#if DEBUG`로 로그를 감싸지 않습니다. 릴리즈 빌드가 곧 실사용 빌드이므로, 끄는 수단은 진단 화면의 런타임 스위치입니다.
- 로그 한 줄에는 **숫자**가 들어갑니다(카운트·크기·ms·코드).
- 쓰기는 **앱 컨테이너 안**에서만 합니다. `Documents`·`Application Support`·`/var/mobile/Media/` 아래는 쓰지 않습니다.
- 빌드는 **GitHub Actions에서만**(`macos-15` + Xcode 16). 맥에서 빌드하지 않습니다.
- 릴리즈는 **묶음이 끝날 때만**. "로그를 더 보려고"는 릴리즈 사유가 아닙니다.
- 원장을 고치면 `python3 tools/count-matrix.py docs/hwpedit-feature-matrix.md` 를 돌립니다. 숫자를 손으로 적지 않습니다.
- **HWP 3.0은 읽기 전용**입니다. 형식은 확장자가 아니라 **파일 머리글**로 판정합니다.
