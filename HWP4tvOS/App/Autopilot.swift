import UIKit

/// 시험 운전. 실행 인자 `-autopilot` 이 있고 `Library/Caches/autopilot/steps.txt` 가 있을 때만 돈다(평소에는 아무 일도 하지 않는다).
///
/// 시뮬레이터에는 블루투스 키보드·마우스가 없다. 그래서 진짜 입력이 들어오는 바로 그 문(KeyRouter·PointerController)에
/// 같은 신호를 넣고, 결과는 화면이 아니라 엔진에 물어(문단 글·글자 모양·표 크기·개체) 확인한다.
/// `case 이름` 으로 묶음을 나누고, 한 줄이 틀리면 그 묶음의 나머지는 건너뛴다.
enum Autopilot {
    private static var steps: [String] = [], results: [String] = [], failed = false, name = ""
    private static let dir: URL = {
        let u = (FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory).appendingPathComponent("autopilot")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()

    static func startIfAsked() {
        guard ProcessInfo.processInfo.arguments.contains("-autopilot"), let t = try? String(contentsOf: dir.appendingPathComponent("steps.txt"), encoding: .utf8) else { return }
        steps = t.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        DiagLog.info(.lifecycle, "autopilot", detail: "steps=\(steps.count)")
        after(2) { next(0) }
    }

    private static var viewer: DocumentViewerViewController? {
        FocusDriver.shared.keyWindow?.rootViewController?.presentedViewController as? DocumentViewerViewController
    }
    private static func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }
    private static func note(_ ok: Bool, _ s: String) {
        if !ok { failed = true }
        results.append((ok ? "PASS " : "FAIL ") + "\(name) › \(s)".replacingOccurrences(of: "\n", with: " / "))
        try? results.joined(separator: "\n").write(to: dir.appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)
    }
    private static func next(_ i: Int) {
        guard i < steps.count else { try? Data().write(to: dir.appendingPathComponent("done")); return }
        if steps[i].hasPrefix("case ") { failed = false; name = String(steps[i].dropFirst(5)); return next(i + 1) }
        if failed { return next(i + 1) }
        let s = steps[i], cut = s.firstIndex(of: " ")
        let cmd = cut.map { String(s[..<$0]) } ?? s, arg = cut.map { String(s[s.index(after: $0)...]) } ?? ""
        /// 틀렸으면 그 화면을 남기고 다음 묶음으로.
        let go = { (d: Double) in after(d) { failed ? shoot("FAIL-" + name.replacingOccurrences(of: "/", with: "·").replacingOccurrences(of: " ", with: "_")) { next(i + 1) } : next(i + 1) } }
        let nums = arg.split(separator: " ").compactMap { Double($0) }.map { CGFloat($0) }
        switch cmd {
        case "wait": go(Double(arg) ?? 1)
        case "key": for k in arg.split(separator: " ") { press(String(k)) }; go(0.4)
        // remote menu — 리모컨 메뉴 단추. 진짜 누름이 들어오는 문(AppApplication.sendEvent)에 같은 모양의 사건을 넣는다.
        case "remote": for ph in [UIPress.Phase.began, .ended] { FakePress.send(ph) }; note(arg == "menu", s); go(0.7)
        case "type": for c in arg { type(c) }; go(0.4)
        case "click" where nums.count >= 2: click(CGPoint(x: nums[0], y: nums[1]), .left); go(0.6)
        case "rclick" where nums.count >= 2: click(CGPoint(x: nums[0], y: nums[1]), .right); go(0.6)
        case "run-table" where nums.count == 2: viewer?.editor?.table("create", rows: UInt16(nums[0]), cols: UInt16(nums[1])); check(s, go, "table") { a in (a["rows"].int == Int(nums[0]), "\(a["rows"].int ?? 0)줄") }
        case "cells":      // cells 개수 — 표 전체를 골라 칸 자리를 센다(합친 칸은 하나)
            viewer?.editor?.selectWholeTable()
            after(0.6) { check(s, go, "cellRects") { a in (a.array.count == Int(arg), "\(a.array.count)칸") } }
        case "cell": let (k, w) = pair(arg); check(s, go, "table") { a in (show(a["cell"][k]) == w, JSONValue.text(a["cell"].object)) }
        // robj — 고르지 않은 채 이 쪽 첫 개체의 한가운데에서 오른쪽 단추.
        case "robj":
            poll({ viewer?.fx.objects.isEmpty == false }) { _ in
                guard let v = viewer, let o = v.fx.objects.first(where: { $0.kind != "table" }), let r = v.objectViewRect(o.rect) else { note(false, s + " — 개체 없음"); return go(0.1) }
                click(v.canvas.convert(CGPoint(x: r.midX, y: r.midY), to: nil), .right); go(0.5)
            }
        case "run": viewer?.runAction(arg); note(viewer != nil, s); go(0.8)       // 원장의 기능 번호로 바로(시험 준비용)
        case "shot": shoot(arg) { next(i + 1) }
        // new hwpx|hwp — 줄 넷짜리 새 문서를 만들어 연다. open 이름 — 표본을 연다.
        case "new": make(arg.isEmpty ? "hwpx" : arg) { u in guard let u else { note(false, s); return go(0) }; open(u, s, go) }
        case "open":
            let u = (FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? dir).appendingPathComponent("NasDocs/" + arg)
            open(u, s, go)
        // at 글 — 문서에서 그 글을 찾아 고른다. caret 글 — 그 글 앞에 캐럿만.
        case "at", "caret":
            poll({ viewer != nil && viewer?.presentedViewController == nil }) { _ in
                guard let e = viewer?.editor else { note(false, s + " — 편집기 없음"); return go(0.1) }
                e.ask("paragraphs") { a in
                    for p in a?.array ?? [] {
                        guard let r = p["text"].text.range(of: arg), var at = p["at"].position else { continue }
                        at.scalarOffset = UInt32(p["text"].text[..<r.lowerBound].unicodeScalars.count)
                        e.go(to: at, length: cmd == "at" ? UInt32(arg.unicodeScalars.count) : 0)
                        note(true, s); return go(0.7)
                    }
                    note(false, s + " — 없는 글"); go(0.1)
                }
            }
        // rmenu — 고른 글·개체·캐럿 자리에서 오른쪽 단추. 앞 창이 닫힌 뒤에.
        case "rmenu":
            poll({ viewer != nil && viewer?.presentedViewController == nil && viewer?.popAnchor != nil }) { _ in
                guard let r = viewer?.popAnchor else { note(false, s + " — 자리를 모름"); return go(0.1) }
                click(CGPoint(x: r.midX, y: r.midY), .right)
                poll({ FocusDriver.shared.topController is PopMenu }) { ok in note(ok, "\(s) → \(Int(r.midX)),\(Int(r.midY))"); go(0.25) }
            }
        // menu 이름/이름/-이름 — 떠 있는 작은 메뉴의 줄이 꼭 이것뿐이고(- = 흐림) 화면의 절반을 넘게 가리지 않는다.
        case "menu":
            guard let m = FocusDriver.shared.topController as? PopMenu else { note(false, s + " — 메뉴 없음"); go(0.1); break }
            let have = m.rows.map { ($0.isEnabled ? "" : "-") + $0.item.title }, want = arg.isEmpty ? have : arg.split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }
            note(have == want && m.cover < 0.5, "menu \(have.count)줄, 화면의 \(Int(m.cover * 100))%" + (have == want ? "" : " — 실제 " + have.joined(separator: "/"))); go(0.1)
        case "ask":
            poll({ FocusDriver.shared.topController is AskBox }) { ok in note(ok && ((FocusDriver.shared.topController as? AskBox)?.cover ?? 1) < 0.5, s + " 화면의 \(Int(((FocusDriver.shared.topController as? AskBox)?.cover ?? 1) * 100))%"); go(0.1) }
        case "field":
            let p = arg.split(separator: " ", maxSplits: 1).map(String.init)
            poll({ FocusDriver.shared.topController is AskBox }) { _ in note((FocusDriver.shared.topController as? AskBox)?.fill(Int(p.first ?? "") ?? 0, p.count > 1 ? p[1] : "") == true, s); go(0.2) }
        case "value":
            let p = arg.split(separator: " ", maxSplits: 1).map(String.init), v = (FocusDriver.shared.topController as? AskBox)?.value(Int(p.first ?? "") ?? 0)
            note(v == (p.count > 1 ? p[1] : ""), s + " — 실제 \(v ?? "없음")"); go(0.1)
        case "rfield":
            guard let p = (FocusDriver.shared.topController as? AskBox)?.point(Int(arg) ?? 0) else { note(false, s + " — 입력 칸 없음"); go(0.1); break }
            click(p, .right); go(0.4)
        // tap 이름 — 이름이 그렇게 시작하는 보이는 단추·줄을 마우스로 누른다(줄이 창 밖이면 바로 실행).
        case "tap":
            poll({ named(arg) != nil }) { ok in
                guard ok, let v = named(arg), let w = v.window else { note(false, s + " — 없음. 화면: " + String(texts().joined(separator: " | ").prefix(300))); return go(0.1) }
                let r = FocusDriver.shared.visibleFrame(of: v, in: w)
                if !r.isNull, r.height > 20 { click(CGPoint(x: r.midX, y: r.midY), .left) } else { (v as? UIControl)?.sendActions(for: .primaryActionTriggered) }
                note(true, s); go(0.7)
            }
        case "expect": poll({ texts().contains { $0.contains(arg) } }) { ok in note(ok, s + (ok ? "" : " — 화면: " + String(texts().joined(separator: " | ").prefix(300)))); go(0.1) }
        case "absent": poll({ !texts().contains { $0.contains(arg) } }) { ok in note(ok, s); go(0.1) }
        // 아래는 엔진에 물어 확인한다.
        case "is": check(s, go, "paragraphs") { a in (a.array.contains { $0["text"].text == arg }, a.array.map { $0["text"].text }.joined(separator: "/")) }
        case "no": check(s, go, "paragraphs") { a in (!a.array.contains { $0["text"].text.contains(arg) }, a.array.map { $0["text"].text }.joined(separator: "/")) }
        case "count":      // count 개수 글
            let p = arg.split(separator: " ", maxSplits: 1).map(String.init)
            check(s, go, "paragraphs") { a in
                let n = a.array.reduce(0) { $0 + $1["text"].text.components(separatedBy: p.last ?? "").count - 1 }
                return (n == Int(p[0]), "\(n)번, " + a.array.map { $0["text"].text }.joined(separator: "/"))
            }
        case "objs":       // objs 개수 종류
            let p = arg.split(separator: " ").map(String.init)
            check(s, go, "objects") { a in let l = a.array.filter { p.count < 2 || $0["kind"].string == p[1] }; return (l.count == Int(p[0]), a.array.map { $0["kind"].text }.joined(separator: ",")) }
        case "table":      // table 줄 칸
            check(s, go, "table") { a in (nums.count == 2 && a["rows"].int == Int(nums[0]) && a["cols"].int == Int(nums[1]), "\(a["rows"].int ?? 0)×\(a["cols"].int ?? 0)") }
        case "memos", "links", "notes": check(s, go, cmd) { a in (a.array.count == Int(arg), "\(a.array.count)개") }
        case "obj":        // obj 열쇠 = 값 — 고른 개체의 속성
            guard let o = viewer?.fx.selected.last else { note(false, s + " — 고른 개체 없음"); go(0.1); break }
            let (k, w) = pair(arg)
            check(s, go, "object", ["obj": o.ref]) { a in (show(a["props"][k]) == w || show(a[k]) == w, "\(show(a["props"][k])) \(w.isEmpty ? JSONValue.text(a["props"].object) : "")") }
        case "char", "para":     // char bold = true — 고른 글의 모양
            let (k, w) = pair(arg)
            func look(_ left: Int) {
                let f: (JSONValue?) -> Void = { a in
                    let v = show(a?[k] ?? JSONValue(nil))
                    if v == w { note(true, s); go(0.1) } else if left > 0 { after(0.4) { look(left - 1) } } else { note(false, s + " — 실제 \(v) " + (v.isEmpty ? (a?.object.keys.sorted().joined(separator: ",") ?? "") : "")); go(0.1) }
                }
                guard let e = viewer?.editor else { note(false, s); return go(0.1) }
                cmd == "char" ? e.loadCharProperties { f($1) } : e.loadParaProperties(f)
            }
            look(8)
        case "pages": poll({ viewer.map { Int($0.totalPages) } == Int(arg) }) { ok in note(ok, s + " — 실제 \(viewer?.totalPages ?? 0)"); go(0.1) }
        default: note(false, "모르는 명령 \(s)"); go(0)
        }
    }

    private static func pair(_ arg: String) -> (String, String) {
        guard let r = arg.range(of: " = ") else { return (arg.trimmingCharacters(in: .whitespaces), "") }
        return (String(arg[..<r.lowerBound]), String(arg[r.upperBound...]))
    }
    private static func show(_ v: JSONValue) -> String {
        if let b = v.raw as? Bool, CFGetTypeID(v.raw as CFTypeRef) == CFBooleanGetTypeID() { return b ? "true" : "false" }
        return v.text
    }
    private static func check(_ s: String, _ go: @escaping (Double) -> Void, _ query: String, _ args: [String: Any] = [:], _ test: @escaping (JSONValue) -> (Bool, String)) {
        func look(_ left: Int) {
            guard let e = viewer?.editor else { note(false, s + " — 편집기 없음"); return go(0.1) }
            e.ask(query, args) { a in
                let r = a.map(test) ?? (false, "대답 없음")
                if r.0 { note(true, s); go(0.1) } else if left > 0 { after(0.4) { look(left - 1) } } else { note(false, s + " — 실제 " + r.1.prefix(1600)); go(0.1) }
            }
        }
        look(8)
    }
    private static func shoot(_ n: String, _ then: @escaping () -> Void) {
        let req = dir.appendingPathComponent(n + ".req")
        try? Data().write(to: req)
        func seen(_ k: Int) { if !FileManager.default.fileExists(atPath: req.path) || k > 80 { then() } else { after(0.25) { seen(k + 1) } } }
        after(0.4) { seen(0) }
    }
    /// 4초까지 되풀이해 본다.
    private static func poll(_ ok: @escaping () -> Bool, _ done: @escaping (Bool) -> Void) {
        let end = Date().addingTimeInterval(4)
        func look() { if ok() { done(true) } else if Date() > end { done(false) } else { after(0.25) { look() } } }
        look()
    }
    private static func make(_ format: String, _ done: @escaping (URL?) -> Void) {
        guard let seed = Bundle.main.url(forResource: "blank", withExtension: "hwp") else { return done(nil) }
        let url = dir.appendingPathComponent("new-\(Int(Date().timeIntervalSince1970 * 1000)).\(format)")
        let args = JSONValue.text(["file": url.path, "format": format, "text": "가나다 첫째 문단입니다 Hello World\n둘째 문단 banana\n셋째 문단 apple\n끝 문단"])
        DispatchQueue.global().async {
            let made = Result { () throws -> String in
                let s = try RhwpSession(data: Data(contentsOf: seed))
                defer { s.close() }
                return try s.request(.hwp4Query(name: "blank", position: nil, end: nil, args: args), as: String.self)
            }
            DispatchQueue.main.async { if case .success = made { done(url) } else { done(nil) } }
        }
    }
    private static func open(_ u: URL, _ s: String, _ go: @escaping (Double) -> Void) {
        guard let root = FocusDriver.shared.keyWindow?.rootViewController else { return go(0) }
        root.dismiss(animated: false) {
            let v = DocumentViewerViewController(fileURL: u)
            root.present(v, animated: false)
            let end = Date().addingTimeInterval(40)
            func look() {
                if v.editor != nil, v.shownPage == v.page { note(true, s); go(0.6) } else if Date() > end { note(false, s + " — 열리지 않음"); go(0.1) } else { after(0.25) { look() } }
            }
            look()
        }
    }

    // MARK: 가짜 입력

    private static let names: [String: Int] = ["up": HIDKey.up, "down": HIDKey.down, "left": HIDKey.left, "right": HIDKey.right, "enter": HIDKey.returnKey, "esc": HIDKey.escape,
        "back": HIDKey.backspace, "del": HIDKey.deleteForward, "tab": HIDKey.tab, "home": HIDKey.home, "end": HIDKey.end, "f1": HIDKey.f1, "f2": HIDKey.f2, "f5": HIDKey.f5, "f11": HIDKey.f11, "han": HIDKey.lang1, "space": HIDKey.space,
        "hanja": HIDKey.lang2, "caps": HIDKey.capsLock, "lctrl": 224, "lshift": 225, "ralt": HIDKey.rightAlt, "rctrl": 228]
    private static func press(_ spec: String) {
        var m: UIKeyModifierFlags = [], parts = spec.components(separatedBy: "+")
        let last = parts.removeLast()
        for p in parts { m.formUnion(p == "ctrl" ? .control : p == "cmd" ? .command : p == "shift" ? .shift : .alternate) }
        guard let code = names[last] ?? (last.count == 1 ? last.first.flatMap({ code(for: $0)?.0 }) : nil) else { return note(false, "모르는 키 \(spec)") }
        send(code, m)
    }
    private static func send(_ code: Int, _ m: UIKeyModifierFlags) {
        _ = KeyRouter.shared.sink?(.gcKeyboard, code, m, true); _ = KeyRouter.shared.sink?(.gcKeyboard, code, m, false)
    }
    private static func code(for c: Character) -> (Int, Bool)? {
        for shift in [false, true] { for k in 0x04...0x38 where LatinKeyMap.latin(code: k, shift: shift) == String(c) { return (k, shift) } }
        return nil
    }
    private static func type(_ c: Character) {
        guard let (k, s) = code(for: c) else { return note(false, "칠 수 없는 글자 \(c)") }
        send(k, s ? .shift : [])
    }
    private static func click(_ p: CGPoint, _ b: X1Buttons) {
        PointerController.shared.simulate(move: p); PointerController.shared.simulate(buttons: b); PointerController.shared.simulate(buttons: [])
    }
    private static func named(_ n: String) -> UIView? {
        guard let top = FocusDriver.shared.topController else { return nil }
        func has(_ v: UIView) -> Bool { (v.accessibilityLabel ?? "").hasPrefix(n) || ((v as? UITableViewCell)?.textLabel?.text ?? "").hasPrefix(n) }
        func find(_ v: UIView) -> UIView? {
            if v.isHidden || v.alpha < 0.01 { return nil }
            if v.canBecomeFocused, has(v) { return v }
            for s in v.subviews { if let r = find(s) { return r } }
            return nil
        }
        return find(top.view)
    }
    private static func texts() -> [String] {
        var out: [String] = []
        func walk(_ v: UIView) {
            if v.isHidden || v.alpha < 0.01 { return }
            if let l = v as? UILabel, let t = l.text { out.append(t) }
            v.subviews.forEach(walk)
        }
        FocusDriver.shared.keyWindow.map(walk)
        return out
    }
}

/// 시험 운전용 가짜 메뉴 단추.
private enum FakePress {
    private final class Press: UIPress {
        var now = UIPress.Phase.began
        override var type: UIPress.PressType { .menu }
        override var phase: UIPress.Phase { now }
        override var key: UIKey? { nil }
    }
    private final class Presses: UIPressesEvent {
        var all: Set<UIPress> = []
        override var type: UIEvent.EventType { .presses }
        override var allPresses: Set<UIPress> { all }
    }
    private static var held = Press()
    static func send(_ p: UIPress.Phase) {
        if p == .began { held = Press() }
        held.now = p
        let e = Presses(); e.all = [held]
        UIApplication.shared.sendEvent(e)
    }
}
