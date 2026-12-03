# HWP4tvOS — 1단계 작업 지침 (제미나이에게 넘기는 묶음)

작성: 2026-12-04 · 상위 문서: `hwpedit-tvos-design.md`(설계 v2) 12절, `hwpedit-tvos-plan.md`(계획 v2) 1단계

## 0. 이 단계의 목적은 기능이 아닙니다

1단계는 **문서 기능을 하나도 만들지 않습니다.** 두 가지만 합니다.

1. **앞으로 "원인을 보려고 릴리즈하는 일"을 없앱니다** — 로그를 처음부터 전부 깔고, 설치 없이 꺼내 보고, 런타임에 켜고 끕니다.
2. **입력이 실제로 오는지 확인합니다** — 애플TV에서 블루투스 키보드의 어느 키가 어느 경로로 오는지, X1 중계기 마우스가 어떻게 오는지 **전수 기록**합니다.

이 두 가지가 없으면 2단계 이후 모든 버그가 "릴리즈 한 번"을 부릅니다.

### 금지 사항 (지키지 않으면 반려)

- `#if DEBUG`로 로그를 감싸지 않습니다. **릴리즈 빌드가 곧 실사용 빌드**이므로, 끄는 수단은 런타임 스위치뿐입니다.
- 로그 한 줄에 **숫자가 없으면** 안 됩니다(카운트·크기·ms·코드). 숫자 없는 로그는 다음 릴리즈를 부릅니다.
- `/var/mobile/Media/` 아래에 **쓰려고 시도하지 않습니다.** 권한에 막힙니다.
- `Documents`·`Application Support`를 쓰지 않습니다. 쓰기 거부·생성 불가입니다.
- 외부 라이브러리를 추가하지 않습니다. 1단계는 **표준 프레임워크만**(Foundation, UIKit, OSLog, Network, GameController, CoreBluetooth).
- 맥에서 빌드하지 않습니다. CI(`macos-15` + Xcode 16)에서만.

---

## 1. 저장소 구조 (1단계 범위)

```
HWP4tvOS/
├─ .github/workflows/build.yml
├─ HWP4tvOS.xcodeproj/
├─ HWP4tvOS/
│  ├─ App/
│  │  ├─ AppDelegate.swift
│  │  ├─ RootViewController.swift        빈 화면 + 메뉴(파일 고르기·진단·탐침)
│  │  └─ Info.plist
│  ├─ Diag/
│  │  ├─ DiagCategory.swift
│  │  ├─ DiagLevel.swift
│  │  ├─ DiagConfig.swift               런타임 스위치 + 환경설정 보관
│  │  ├─ DiagLog.swift                  기록 창구
│  │  ├─ DiagFileSink.swift             컨테이너 파일(주 경로)
│  │  ├─ DiagNetSink.swift              NAS UDP/HTTP
│  │  ├─ DiagExport.swift               AirDrop·WebDAV 내보내기
│  │  └─ DiagScreenViewController.swift 진단 화면(AP-01)
│  ├─ Input/
│  │  ├─ GCEventHostViewController.swift  raw 입력 전환 틀
│  │  ├─ KeyRouter.swift                  GCKeyboard ↔ UIPress, 하나만 활성
│  │  ├─ KeyProbeViewController.swift     입력 탐침 화면(AP-02)
│  │  ├─ GCMouseProbe.swift               10줄 확인
│  │  └─ X1MouseController.swift          CoreBluetooth 중계기(이식)
│  └─ Resources/
│     └─ icons/                           아이콘 설계서 산출물이 들어올 자리
└─ docs/
   ├─ RELEASE_TEMPLATE.md
   └─ KEYMAP_PROBE_RESULT.md              탐침 결과를 적는 표(1단계 산출물)
```

---

## 2. 묶음 A — 로그 인프라

### A-1 `DiagCategory.swift` · `DiagLevel.swift`

```swift
import Foundation

/// 기능 단위. Console·NAS에서 거르는 기준이므로 늘릴 때는 설계서 12절도 같이 고친다.
enum DiagCategory: String, CaseIterable, Codable {
    case lifecycle = "Lifecycle"
    case storage   = "Storage"
    case parse     = "Parse"
    case layout    = "Layout"
    case render    = "Render"
    case input     = "Input"
    case edit      = "Edit"
    case save      = "Save"
    case ui        = "UI"
    case font      = "Font"
    case object    = "Object"
}

enum DiagLevel: Int, Comparable, Codable, CaseIterable {
    case debug = 0, info = 1, warn = 2, error = 3, off = 4
    static func < (a: DiagLevel, b: DiagLevel) -> Bool { a.rawValue < b.rawValue }
    var label: String {
        switch self {
        case .debug: return "debug"; case .info: return "info"
        case .warn:  return "warn";  case .error: return "error"; case .off: return "off"
        }
    }
}
```

### A-2 `DiagConfig.swift` — 런타임 스위치

- 카테고리별 레벨, NAS 주소, 기능 스위치를 **환경설정(UserDefaults)** 에 보관합니다. `Library/Caches`는 비워질 수 있으므로 설정을 거기 두지 않습니다.
- 기능 스위치는 1단계에 **자리만** 만들고(값은 보관·표시), 쓰는 곳은 2단계 이후에 붙입니다.

```swift
import Foundation

final class DiagConfig {
    static let shared = DiagConfig()
    private let d = UserDefaults.standard
    private let lock = NSLock()
    private var levels: [DiagCategory: DiagLevel] = [:]

    /// 2단계 이후 기능 스위치. 1단계는 보관·표시만.
    enum Switch: String, CaseIterable {
        case liveLayer        = "diag.sw.liveLayer"        // 전경 레이어
        case incrementalLayout = "diag.sw.incLayout"       // 증분 조판
        case fontWidthFix     = "diag.sw.fontWidthFix"     // 글자 폭 보정
        case keyPathGC        = "diag.sw.keyPathGC"        // 입력 경로 GCKeyboard 사용
        case saveModeForce    = "diag.sw.saveModeForce"    // 0=자동 1=mode0강제 2=mode1강제
        var defaultValue: Int {
            switch self {
            case .liveLayer, .incrementalLayout, .fontWidthFix, .keyPathGC: return 1
            case .saveModeForce: return 0
            }
        }
    }

    private init() {
        for c in DiagCategory.allCases {
            let key = "diag.level." + c.rawValue
            let raw = d.object(forKey: key) as? Int ?? DiagLevel.info.rawValue
            levels[c] = DiagLevel(rawValue: raw) ?? .info
        }
        for s in Switch.allCases where d.object(forKey: s.rawValue) == nil {
            d.set(s.defaultValue, forKey: s.rawValue)
        }
    }

    func level(_ c: DiagCategory) -> DiagLevel {
        lock.lock(); defer { lock.unlock() }
        return levels[c] ?? .info
    }

    func setLevel(_ l: DiagLevel, for c: DiagCategory) {
        lock.lock(); levels[c] = l; lock.unlock()
        d.set(l.rawValue, forKey: "diag.level." + c.rawValue)
        DiagLog.info(.lifecycle, "diag level changed",
                     detail: "cat=\(c.rawValue) level=\(l.label)")
    }

    func enabled(_ c: DiagCategory, _ l: DiagLevel) -> Bool { l >= level(c) }

    func intValue(_ s: Switch) -> Int { d.integer(forKey: s.rawValue) }
    func setInt(_ v: Int, for s: Switch) {
        d.set(v, forKey: s.rawValue)
        DiagLog.info(.lifecycle, "diag switch changed", detail: "\(s.rawValue)=\(v)")
    }
    func boolValue(_ s: Switch) -> Bool { intValue(s) != 0 }

    /// 수집 경로 C 대상. 예 "192.168.0.20:9999"
    var sinkHostPort: String? {
        get { d.string(forKey: "diag.sink.udp") }
        set { d.set(newValue, forKey: "diag.sink.udp") }
    }
    /// 마지막 실패 요약 — Caches가 비워져도 남아야 하는 값
    var lastFailure: String? {
        get { d.string(forKey: "diag.lastFailure") }
        set { d.set(newValue, forKey: "diag.lastFailure") }
    }
}
```

### A-3 `DiagLog.swift` — 기록 창구

- `os.Logger`로 보내고(경로 A), 같은 줄을 파일(경로 B)과 NAS(경로 C)에도 흘립니다.
- 한 줄에 네 요소: **동작 / traceId / 상태 요약 숫자 / 원인**.

```swift
import Foundation
import OSLog

struct DiagLog {
    private static let subsystem = Bundle.main.bundleIdentifier ?? "com.sojubada.hwp4tvos"
    private static var loggers: [DiagCategory: Logger] = [:]
    private static let lock = NSLock()

    private static func logger(_ c: DiagCategory) -> Logger {
        lock.lock(); defer { lock.unlock() }
        if let e = loggers[c] { return e }
        let l = Logger(subsystem: subsystem, category: c.rawValue)
        loggers[c] = l
        return l
    }

    /// 한 사용자 동작마다 발급해 시작~실패 지점을 묶는다.
    static func newTrace() -> String {
        let s = "abcdefghijkmnpqrstuvwxyz23456789"
        return String((0..<7).map { _ in s.randomElement()! })
    }

    static func debug(_ c: DiagCategory, _ action: String, traceId: String = "-", detail: String = "") {
        guard DiagConfig.shared.enabled(c, .debug) else { return }
        emit(c, .debug, "[\(traceId)] \(action) | \(detail)")
    }
    static func info(_ c: DiagCategory, _ action: String, traceId: String = "-", detail: String = "") {
        guard DiagConfig.shared.enabled(c, .info) else { return }
        emit(c, .info, "[\(traceId)] \(action) | \(detail)")
    }
    static func warn(_ c: DiagCategory, _ action: String, traceId: String = "-", detail: String = "") {
        guard DiagConfig.shared.enabled(c, .warn) else { return }
        emit(c, .warn, "[\(traceId)] WARN \(action) | \(detail)")
    }
    /// error·fault는 레벨 스위치로 끄지 않는다. 원인을 잃으면 안 된다.
    static func error(_ c: DiagCategory, _ action: String, traceId: String = "-",
                      error: Error? = nil, detail: String = "") {
        var cause = ""
        if let e = error as NSError? {
            cause = " | domain=\(e.domain) code=\(e.code) msg=\(e.localizedDescription)"
        }
        let line = "[\(traceId)] ERR \(action) | \(detail)\(cause)"
        emit(c, .error, line)
        DiagConfig.shared.lastFailure = "\(Date()) \(c.rawValue) \(action) \(detail)\(cause)"
    }

    private static func emit(_ c: DiagCategory, _ l: DiagLevel, _ line: String) {
        let lg = logger(c)
        switch l {
        case .debug: lg.debug("\(line, privacy: .public)")
        case .info:  lg.info("\(line, privacy: .public)")
        case .warn:  lg.warning("\(line, privacy: .public)")
        default:     lg.error("\(line, privacy: .public)")
        }
        DiagFileSink.shared.write(category: c, level: l, line: line)
        DiagNetSink.shared.send(category: c, level: l, line: line)
    }
}
```

> **개인정보·보안**: 경로·파일명은 **마지막 구성요소만** 남깁니다. URL은 scheme·host·path만, 쿼리는 버립니다. 큰 본문·바이너리는 **길이·해시·앞뒤 일부**만. 7일 지난 로그는 자동 삭제.

### A-4 `DiagFileSink.swift` — 컨테이너 파일 (주 경로)

- 위치: **앱 컨테이너** `Library/Caches/Diag/<yyyy-MM-dd>.log`.
- 폴더 생성 성공 여부를 확인하고, **실패하면 그 사실 자체를 `error`로** 남깁니다(조용히 넘어가면 로그가 없는 이유를 모릅니다).
- 전용 직렬 큐에서 append. 쓰기 실패는 **한 번만** 기록하고 그 뒤로는 세어 둡니다(로그 폭주 방지).
- 보관 상한: **7일 또는 32MB**. 넘으면 오래된 파일부터 삭제하고 그 사실을 기록합니다.

요구 동작

| 항목 | 값 |
|---|---|
| 큐 | `DispatchQueue(label:"diag.file", qos:.utility)` |
| 줄 형식 | `2026-12-04T22:31:05.123+0900 [Render] info [a7kq2m9] page p=3 ... ` |
| 파일 열기 | `FileHandle`을 열어 두고 `seekToEnd` + `write` (매번 열지 않음) |
| 하루 넘김 | 날짜가 바뀌면 새 파일로 교체 |
| 실패 처리 | `writeFailCount`를 세고 30초마다 `warn` 한 줄 |
| 시작 시 | `diag start` 한 줄에 **앱 버전·기기 모델·tvOS 버전·컨테이너 경로 마지막 구성요소·남은 디스크 MB** |

### A-5 `DiagNetSink.swift` — NAS 전송 (경로 C)

- `Network` 프레임워크 `NWConnection`(UDP). 주소는 진단 화면에서 바꿉니다.
- **전송 실패는 무시**하고(앱이 죽지 않게) 경로 B로 흘립니다. 실패를 셈해 30초마다 한 줄.
- 한 줄 JSON: `{"t":"...","c":"Render","l":"info","m":"..."}`. 1,200바이트 넘으면 자릅니다.
- 레벨 `info` 이상만 보냅니다(`debug`는 파일로만). 네트워크에 로그를 쏟아붓지 않기 위해서입니다.

### A-6 `DiagExport.swift` — 꺼내기

- 오늘·어제 로그를 ZIP으로 묶어 **AirDrop 전송** 또는 **WebDAV 업로드**.
- AirDrop은 프로젝트에서 이미 동작이 확인된 기능이므로 그 경로를 씁니다.
- 꺼낸 뒤에도 원본은 지우지 않습니다(지우기는 별도 단추).

### A-7 `DiagScreenViewController.swift` — 진단 화면 (AP-01)

리모컨만으로 조작되게 만듭니다. 3m·55인치 기준 글자 **24pt 이상 굵게**.

| 행 | 조작 |
|---|---|
| 카테고리 11개 | 좌우로 `debug / info / warn / error / off` 바꿈 |
| NAS 주소 | 선택 → 숫자 입력창(시스템 입력창 허용) |
| 전체 레벨 일괄 | `전부 info` / `전부 debug` / `전부 off` 단추 |
| 로그 내보내기 | AirDrop / WebDAV |
| 로그 비우기 | 확인 후 삭제 |
| 기능 스위치 5개 | 켬/끔 (1단계는 값 보관만) |
| 마지막 실패 요약 | 환경설정에 보관된 한 줄 표시 |
| 지금 상태 | 오늘 로그 바이트, 줄 수, 전송 성공/실패 수, footprint MB |

---

## 3. 묶음 B — 입력 탐침

### B-1 `GCEventHostViewController.swift`

```swift
import UIKit
import GameController

/// raw 입력을 받는 틀. 편집 모드에서만 controllerUserInteraction = false 로 바꾼다.
class GCEventHostViewController: GCEventViewController {
    private var rawMode = false

    func setRawInput(_ on: Bool) {
        guard rawMode != on else { return }
        rawMode = on
        controllerUserInteraction = !on
        DiagLog.info(.input, "raw mode", detail: "on=\(on)")
    }

    /// 경로 2: UIPress. KeyRouter 가 활성 경로일 때만 처리한다.
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var handled = false
        for p in presses {
            if KeyRouter.shared.handleUIPress(p, phase: .began) { handled = true }
        }
        if !handled { super.pressesBegan(presses, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var handled = false
        for p in presses {
            if KeyRouter.shared.handleUIPress(p, phase: .ended) { handled = true }
        }
        if !handled { super.pressesEnded(presses, with: event) }
    }
}
```

### B-2 `KeyRouter.swift` — 하나만 활성

**중요**: 두 경로를 동시에 켜면 글자가 두 번 들어갑니다. `activePath`가 유일한 입력원입니다.

```swift
import UIKit
import GameController

final class KeyRouter {
    static let shared = KeyRouter()
    enum Path { case gcKeyboard, uiPress, none }
    enum Phase { case began, ended }

    private(set) var activePath: Path = .none
    /// 탐침 화면이 꽂아 두는 관찰자. 전수 기록용.
    var probe: ((Path, Int, String, Bool) -> Void)?   // (경로, keyCode, 수식키설명, 눌림)
    /// 편집기가 꽂는 처리기. 1단계에서는 nil.
    var sink: ((Path, Int, UIKeyModifierFlags, Bool) -> Bool)?

    private var observers: [NSObjectProtocol] = []
    private var gcSeen = 0, uiSeen = 0

    func start() {
        // 경로 1 우선: 키보드가 붙으면 GCKeyboard 로 고정한다.
        let n = NotificationCenter.default
        observers.append(n.addObserver(forName: .GCKeyboardDidConnect, object: nil, queue: .main) { [weak self] note in
            guard let kb = note.object as? GCKeyboard else { return }
            self?.attach(kb)
        })
        observers.append(n.addObserver(forName: .GCKeyboardDidDisconnect, object: nil, queue: .main) { [weak self] _ in
            DiagLog.warn(.input, "gc keyboard disconnect", detail: "fallback=uiPress")
            self?.activePath = .uiPress
        })
        if let kb = GCKeyboard.coalesced { attach(kb) } else { activePath = .uiPress }

        DiagLog.info(.input, "key router start",
                     detail: "path=\(activePath) gcAvailable=\(GCKeyboard.coalesced != nil) swGC=\(DiagConfig.shared.boolValue(.keyPathGC))")
    }

    private func attach(_ kb: GCKeyboard) {
        guard DiagConfig.shared.boolValue(.keyPathGC) else {
            activePath = .uiPress
            DiagLog.info(.input, "gc keyboard ignored by switch", detail: "path=uiPress")
            return
        }
        activePath = .gcKeyboard
        kb.keyboardInput?.keyChangedHandler = { [weak self] _, _, keyCode, pressed in
            self?.onGC(keyCode: keyCode, pressed: pressed)
        }
        DiagLog.info(.input, "gc keyboard attach",
                     detail: "name=\(kb.vendorName ?? "-") path=gcKeyboard")
    }

    private func onGC(keyCode: GCKeyCode, pressed: Bool) {
        gcSeen += 1
        let code = Int(keyCode.rawValue)
        probe?(.gcKeyboard, code, modifierText(fromGC: true), pressed)
        _ = sink?(.gcKeyboard, code, currentGCModifiers(), pressed)
        if gcSeen % 200 == 0 {
            DiagLog.info(.input, "key stats", detail: "path=gc seen=\(gcSeen) uiSeen=\(uiSeen)")
        }
    }

    /// 반환 true = 우리가 처리했으므로 UIKit 으로 넘기지 않는다.
    func handleUIPress(_ press: UIPress, phase: Phase) -> Bool {
        guard let key = press.key else { return false }
        uiSeen += 1
        let code = key.keyCode.rawValue
        probe?(.uiPress, code, key.modifierFlags.diagText, phase == .began)
        guard activePath == .uiPress else { return false }   // 중복 입력 방지
        return sink?(.uiPress, code, key.modifierFlags, phase == .began) ?? false
    }

    // GCKeyboard 는 수식키를 별도 키로 준다. 눌린 상태를 모아 둔다.
    private func currentGCModifiers() -> UIKeyModifierFlags { /* 구현: 좌우 ⇧⌃⌥⌘ 버튼 상태를 읽어 합성 */ .init() }
    private func modifierText(fromGC: Bool) -> String { /* 구현: "⌘⇧" 형태 */ "" }
}

extension UIKeyModifierFlags {
    var diagText: String {
        var s = ""
        if contains(.command)   { s += "⌘" }
        if contains(.shift)     { s += "⇧" }
        if contains(.alternate) { s += "⌥" }
        if contains(.control)   { s += "⌃" }
        return s.isEmpty ? "-" : s
    }
}
```

### B-3 `KeyProbeViewController.swift` — 입력 탐침 화면 (AP-02)

이 화면이 1단계의 **핵심 산출물**입니다. 결과를 `docs/KEYMAP_PROBE_RESULT.md`에 적습니다.

화면 구성

| 영역 | 내용 |
|---|---|
| 위 | `활성 경로: gcKeyboard` / `GCKeyboard 붙음: 예` / `GCMouse: 없음` / `X1: 연결` |
| 가운데 | 최근 20개 입력 — `경로 / keyCode / 수식키 / 눌림·떼임 / 시각` |
| 아래 | 누적 표 — **처음 본 keyCode마다 한 줄** 추가(코드, 추정 이름, 경로, 횟수) |
| 단추 | `표 내보내기`(마크다운) · `지우기` |

확인할 키 목록(이 순서로 눌러 표를 채웁니다)

1. 글자: `ㄱ~ㅎ` 자리 전부(두벌식 2행·3행·4행), `a~z`
2. 숫자 `0~9`, 상단 기호 `- = [ ] \ ; ' , . /`
3. 수식키 조합: `⌘A` `⌘S` `⌘Z` `⌘⇧Z` `⌘B` `⌘I` `⌘U` `⌘F` `⌘H` `⌘G` `⌘O` `⌘W` `⌘E` `⌘K`
4. 편집키: `⌫` `⌦` `↩` `⇥` `⇧⇥` `Esc` `Space`
5. 이동키: `← → ↑ ↓` `Home` `End` `Page Up` `Page Down`
6. 기능키: `F1~F12` (한글의 F4·F5·F6·F7 확인이 중요)
7. 한/영 키, `Caps Lock`
8. 각 조합을 **GCKeyboard 경로와 UIPress 경로 양쪽에서** — 진단 화면의 `keyPathGC` 스위치를 끄고 다시 한 바퀴

### B-4 `GCMouseProbe.swift` — 10줄 확인

```swift
import GameController

/// tvOS 에서 GCMouse 는 문서상 지원이지만 이벤트가 오지 않을 가능성이 크다.
/// 사실만 기록한다. 오면 중계기 없는 길이 생기므로 중요하다.
final class GCMouseProbe {
    static let shared = GCMouseProbe()
    private var moves = 0, clicks = 0

    func start() {
        let n = NotificationCenter.default
        n.addObserver(forName: .GCMouseDidConnect, object: nil, queue: .main) { [weak self] note in
            guard let m = note.object as? GCMouse else { return }
            DiagLog.info(.input, "gcmouse connect", detail: "name=\(m.vendorName ?? "-")")
            m.mouseInput?.mouseMovedHandler = { [weak self] _, dx, dy in
                self?.moves += 1
                if (self?.moves ?? 0) % 100 == 1 {
                    DiagLog.info(.input, "gcmouse move", detail: "n=\(self?.moves ?? 0) dx=\(dx) dy=\(dy)")
                }
            }
            m.mouseInput?.leftButton.pressedChangedHandler = { [weak self] _, _, pressed in
                if pressed { self?.clicks += 1 }
                DiagLog.info(.input, "gcmouse left", detail: "pressed=\(pressed) clicks=\(self?.clicks ?? 0)")
            }
        }
        n.addObserver(forName: .GCMouseDidDisconnect, object: nil, queue: .main) { _ in
            DiagLog.warn(.input, "gcmouse disconnect", detail: "")
        }
        DiagLog.info(.input, "gcmouse probe start",
                     detail: "present=\(GCMouse.mice().count)")
    }
}
```

### B-5 `X1MouseController.swift` — 중계기 (이식)

`sojubada/TV-safari`의 `BrowserX1MouseController.m`을 **그대로 옮깁니다.** `claude/rd4tvos-pointer-guide.md` 1절의 규칙을 하나도 빼지 않습니다.

반드시 지킬 것

1. `CBCentralManager`는 **전용 직렬 큐**(`DispatchQueue(label:"x1.ble")`). 메인 큐에서 돌리면 메인이 바쁠 때 리포트가 수백 개 쌓였다가 몰립니다(브라우저 1.4.1 실측 14초·34초 멈춤).
2. 이동은 블루투스 큐에서 **합산**하고, 메인 큐에는 **대기 중인 전달이 없을 때만** 넘깁니다. 합산값 보호는 `os_unfair_lock`. **`dispatch_sync` 금지.**
3. **버튼·휠 이벤트 전에 대기 중인 이동을 먼저 비웁니다.**
4. 기본 속도 **0.4**, 가속 `gain = speed × min(3.0, 1 + 0.06 × max(0, |d| − 3))` — 합산 **전에** 리포트 단위로 적용.
5. 백그라운드 전환 시 `cancelPeripheralConnection`, 활성 복귀 시 재연결. 끊기면 같은 장치에 `connectPeripheral`을 **걸어 둡니다**(타임아웃 없음). 연결 실패에만 2초 후 재스캔. `willResignActive`만으로는 놓지 않습니다.
6. 화면 끝 자동 스크롤 **없음**.

1단계 로그(그대로 넣습니다)

| 줄 | 내용 |
|---|---|
| `x1 state/scan/connect/reconnect` | 블루투스 상태, 찾음, 연결, 끊김 후 대기 연결 |
| `x1 report ref` | 리포트 구분값(첫 연결 때 한 번) |
| `x1 first report` | 첫 원본 바이트 |
| `x1 stats` (30초) | xy 리포트 수, **merged**, 버튼 리포트, 클릭, 이동 거리, 속도, 상태 |

`merged`가 0이면 메인이 여유 있고, 크면 밀리는 것입니다 — **숫자로 판정합니다.**

---

## 4. 묶음 C — 뼈대와 CI

### C-1 앱 뼈대

- `RootViewController`: 큰 글자 메뉴 4개 — `문서 열기(1단계는 목록만)` · `진단` · `입력 탐침` · `마우스 설정`.
- `AppDelegate`에서 순서대로: `DiagFileSink.shared.start()` → `DiagNetSink.shared.start()` → `DiagLog.info(.lifecycle, "app start", ...)` → `KeyRouter.shared.start()` → `GCMouseProbe.shared.start()` → `X1MouseController.shared.start()`.
- **앱 시작 첫 줄**에 버전·기기·tvOS·컨테이너·디스크를 남깁니다. 이 줄이 없으면 어느 빌드의 로그인지 알 수 없습니다.

### C-2 `Info.plist`

- `UIRequiredDeviceCapabilities`: `arm64`
- `NSBluetoothAlwaysUsageDescription`: "마우스 중계기와 연결합니다"
- `GCSupportsControllerUserInteraction`: `true`
- 최소 배포 타깃 **tvOS 16.0**

### C-3 `.github/workflows/build.yml`

```yaml
name: build
on:
  workflow_dispatch:
    inputs:
      make_release:
        description: "릴리즈 생성"
        type: boolean
        default: false
      release_note:
        description: "릴리즈 노트"
        type: string
        default: ""
  push:
    branches: [main]

concurrency:
  group: build-${{ github.ref }}
  cancel-in-progress: true          # push 로 생긴 중복 실행을 취소

jobs:
  ipa:
    runs-on: macos-15
    steps:
      - uses: actions/checkout@v4
      - name: Xcode 16 고정
        run: sudo xcode-select -s /Applications/Xcode_16.app
      - name: 빌드 (서명 없음)
        run: |
          set -o pipefail
          xcodebuild -project HWP4tvOS.xcodeproj -scheme HWP4tvOS \
            -configuration Release -sdk appletvos \
            -derivedDataPath build \
            CODE_SIGN_IDENTITY="" CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO \
            ONLY_ACTIVE_ARCH=NO clean build | xcpretty
      - name: IPA 묶기
        run: |
          mkdir -p Payload
          cp -R build/Build/Products/Release-appletvos/HWP4tvOS.app Payload/
          zip -qry HWP4tvOS.tipa Payload
          ls -lh HWP4tvOS.tipa
      - name: skia 유입 검사
        run: |
          if otool -L Payload/HWP4tvOS.app/HWP4tvOS | grep -i skia; then
            echo "skia 가 링크되었습니다 — 중단"; exit 1
          fi
      - uses: actions/upload-artifact@v4
        with: { name: tipa, path: HWP4tvOS.tipa }
      - name: 릴리즈
        if: ${{ inputs.make_release == true }}
        env: { GH_TOKEN: "${{ github.token }}" }
        run: |
          TAG="v$(date +%Y%m%d-%H%M)"
          gh release create "$TAG" HWP4tvOS.tipa \
            --title "$TAG" --notes "${{ inputs.release_note }}"
```

- 디스패치는 `gh workflow run`이 막혀 있으므로 **REST**로:
  `gh api -X POST repos/sojubada/HWP4tvOS/actions/workflows/build.yml/dispatches -f ref=main -f "inputs[make_release]=true" -f "inputs[release_note]=1단계 로그·탐침"`
- 브리징 헤더를 쓸 때는 `<stdint.h>`·`<sys/types.h>`를 포함합니다(Xcode 16은 암시적 int를 에러로 봅니다).

### C-4 `docs/RELEASE_TEMPLATE.md`

| 항목 | 적을 것 |
|---|---|
| 기능 ID별 커밋 | `AP-01 → a1b2c3d` 형태 |
| 되돌리는 순서 | 어느 커밋을 어떤 순서로 되돌리면 전 상태가 되는지 |
| 끄는 스위치 | 진단 화면의 어느 스위치로 이 기능을 끄는지 |
| 기기에서 볼 단서 | 어떤 로그 줄의 어떤 숫자를 보면 동작 여부를 아는지 |

---

## 5. 수용 기준 (이걸 못 넘기면 1단계 미완)

| # | 기준 | 판정 방법 |
|---|---|---|
| 1 | 앱 시작 로그 한 줄에 버전·기기·tvOS·디스크가 있다 | 로그 첫 줄 |
| 2 | 진단 화면에서 `Render`를 `debug`로 바꾸면 로그 양이 늘고, `off`로 바꾸면 끊긴다 | 실기기 |
| 3 | NAS에 JSON 한 줄씩 들어온다. 꺼져 있으면 앱이 멈추지 않는다 | NAS 수신 + 전원 끄고 재시험 |
| 4 | 로그 내보내기로 ZIP을 꺼낼 수 있다 | AirDrop 수신 확인 |
| 5 | 진단 폴더 생성 실패 시 그 사실이 `error`로 남는다 | 폴더 권한을 일부러 막아 시험 |
| 6 | **키 전수표가 채워졌다** — 8개 묶음 전부, 두 경로 각각 | `docs/KEYMAP_PROBE_RESULT.md` |
| 7 | 활성 경로가 하나뿐이고, 글자가 두 번 들어가지 않는다 | 탐침 화면 누적 표 |
| 8 | `GCMouse` 유무가 기록되었다 | 로그 `gcmouse probe start present=N` |
| 9 | X1 중계기 연결되고 `x1 stats`의 merged가 30초 동안 **10 미만** | 로그 |
| 10 | CI가 skia 유입 검사를 통과하고 tipa가 나온다 | CI 로그 |
| 11 | `#if DEBUG`가 저장소 전체에 **0건** | `grep -r "#if DEBUG" .` |
| 12 | 숫자 없는 로그 줄이 없다 | 검수 |

---

## 6. 넘기는 순서

| 순서 | 묶음 | 분량 | 비고 |
|---|---|---|---|
| 1 | **C-1·C-2·C-3** 뼈대·Info.plist·CI | 작음 | 먼저 빌드가 되는 상태를 만듭니다 |
| 2 | **A-1~A-6** 로그 인프라 | 중간 | 위 코드를 그대로 쓰고, 파일·NAS Sink만 채웁니다 |
| 3 | **A-7** 진단 화면 | 중간 | 리모컨 조작, 큰 글자 |
| 4 | **B-1·B-2·B-3** 입력 탐침 | 중간 | 중복 입력 방지가 핵심 |
| 5 | **B-4·B-5** 마우스 | 중간 | 중계기 코드는 **이식**이지 재작성이 아닙니다 |

- 1~5가 모두 끝난 뒤 **한 번** 빌드·릴리즈합니다. 중간 릴리즈는 하지 않습니다.
- 각 묶음이 끝날 때마다 클로드가 검수하고, 지적 사항은 다음 묶음과 함께 고칩니다.
