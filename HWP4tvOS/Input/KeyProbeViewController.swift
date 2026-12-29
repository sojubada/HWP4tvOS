import UIKit
import GameController

/// AP-02 입력 탐침 화면 — **1단계의 핵심 산출물**.
///
/// 애플TV에서 어느 키가 어느 경로로 오는지 전수 기록한다. 애플 개발자 포럼에는
/// "텍스트 필드 밖에서는 숫자 키를 받을 수 없다"는 보고가 있고, GCKeyboard 는 문서상
/// tvOS 14+ 지원이다. 문서를 실측 없이 믿지 않는다(PDFKit 선례).
/// 결과는 `표 내보내기`로 뽑아 docs/KEYMAP_PROBE_RESULT.md 에 붙인다.
final class KeyProbeViewController: GCEventHostViewController {
    /// 알림창은 작은 창으로 바꿔 띄운다(문서를 가리지 않게).
    override func present(_ vc: UIViewController, animated flag: Bool, completion: (() -> Void)? = nil) {
        let small = SmallWindow.swap(vc, from: self)
        super.present(small, animated: flag && small === vc, completion: completion)
    }


    private struct Seen { var code: Int; var path: String; var mods: Set<String>; var count: Int }

    private let headerLabel = UILabel()
    private let recentLabel = UILabel()
    private let tableLabel = UILabel()
    private var recent: [String] = []
    private var seen: [Int: Seen] = [:]

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "입력 탐침"
        view.backgroundColor = UIColor(red: 0.078, green: 0.078, blue: 0.094, alpha: 1)
        buildUI()
        setRawInput(true)                       // 탐침 화면은 처음부터 raw
        KeyRouter.shared.probe = { [weak self] path, code, mods, pressed in
            self?.record(path: path, code: code, mods: mods, pressed: pressed)
        }
        DiagLog.info(.ui, "screen enter", detail: "screen=keyProbe")
        refreshHeader()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        KeyRouter.shared.probe = nil
        setRawInput(false)
        DiagLog.info(.ui, "screen leave",
                     detail: "screen=keyProbe distinctKeys=\(seen.count) gc=\(KeyRouter.shared.counters.gc) ui=\(KeyRouter.shared.counters.ui)")
    }

    // MARK: 기록

    private func record(path: KeyRouter.Path, code: Int, mods: String, pressed: Bool) {
        let line = "\(DiagLog.stamp()) \(path.rawValue) code=\(code) mods=\(mods) \(pressed ? "down" : "up")"
        recent.insert(line, at: 0)
        if recent.count > 20 { recent.removeLast() }

        if pressed {
            if var s = seen[code] {
                s.count += 1
                s.mods.insert(mods)
                if !s.path.contains(path.rawValue) { s.path += "+" + path.rawValue }
                seen[code] = s
            } else {
                seen[code] = Seen(code: code, path: path.rawValue, mods: [mods], count: 1)
                // 처음 본 키는 로그에도 한 줄 남긴다. 기기에서 표를 못 뽑아도 로그로 복원된다.
                DiagLog.info(.input, "key first seen",
                             detail: "path=\(path.rawValue) code=\(code) name=\(Self.name(for: code)) mods=\(mods) distinct=\(seen.count)")
            }
        }
        recentLabel.text = recent.joined(separator: "\n")
        tableLabel.text = tableText()
    }

    private func tableText() -> String {
        let rows = seen.values.sorted { $0.code < $1.code }
        let head = "코드  이름                경로        수식키        횟수\n"
        let body = rows.map {
            let name = Self.name(for: $0.code).padding(toLength: 18, withPad: " ", startingAt: 0)
            let path = $0.path.padding(toLength: 11, withPad: " ", startingAt: 0)
            let mods = $0.mods.sorted().joined(separator: ",").padding(toLength: 12, withPad: " ", startingAt: 0)
            return String(format: "%4d  %@ %@ %@ %d", $0.code, name, path, mods, $0.count)
        }.joined(separator: "\n")
        return head + body + "\n\n서로 다른 키: \(rows.count)개"
    }

    // MARK: 화면

    private func buildUI() {
        headerLabel.numberOfLines = 0
        headerLabel.font = .monospacedSystemFont(ofSize: 26, weight: .bold)
        headerLabel.textColor = .white

        recentLabel.numberOfLines = 0
        recentLabel.font = .monospacedSystemFont(ofSize: 20, weight: .regular)
        recentLabel.textColor = UIColor(white: 0.88, alpha: 1)

        tableLabel.numberOfLines = 0
        tableLabel.font = .monospacedSystemFont(ofSize: 20, weight: .regular)
        tableLabel.textColor = UIColor(red: 0.18, green: 0.44, blue: 0.93, alpha: 1)

        let buttons = UIStackView()
        buttons.axis = .horizontal
        buttons.spacing = 24
        for (t, a) in [("표 내보내기", { self.exportTable() }), ("지우기", { self.clear() })] {
            let b = UIButton(type: .system)
            b.setTitle(t, for: .normal)
            b.titleLabel?.font = .systemFont(ofSize: 28, weight: .semibold)
            b.addAction(UIAction { _ in a() }, for: .primaryActionTriggered)
            buttons.addArrangedSubview(b)
        }

        let left = UIStackView(arrangedSubviews: [label("최근 20개"), recentLabel, UIView()])
        left.axis = .vertical; left.spacing = 12
        let right = UIStackView(arrangedSubviews: [label("누적 표"), tableLabel, UIView()])
        right.axis = .vertical; right.spacing = 12

        let columns = UIStackView(arrangedSubviews: [left, right])
        columns.axis = .horizontal
        columns.spacing = 40
        columns.distribution = .fillEqually

        let root = UIStackView(arrangedSubviews: [headerLabel, buttons, columns])
        root.axis = .vertical
        root.spacing = 20
        root.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(root)
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 20),
            root.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 80),
            root.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -80),
            root.bottomAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -20),
        ])
    }

    private func label(_ t: String) -> UILabel {
        let l = UILabel()
        l.text = t
        l.font = .systemFont(ofSize: 30, weight: .bold)
        l.textColor = .white
        return l
    }

    private func refreshHeader() {
        let r = KeyRouter.shared
        headerLabel.text =
            "활성 경로 \(r.activePath.rawValue) · GCKeyboard \(r.gcAvailable ? "붙음" : "없음") · "
          + "GCMouse \(GCMouse.mice().count)개 · X1 \(X1MouseController.shared.stateText)\n"
          + "진단 화면의 '입력 경로: GCKeyboard' 스위치를 끄고 한 바퀴 더 눌러 두 경로를 모두 채웁니다"
    }

    private func clear() {
        seen.removeAll(); recent.removeAll()
        recentLabel.text = ""; tableLabel.text = ""
        DiagLog.info(.input, "key probe cleared", detail: "distinct=0")
    }

    /// 마크다운 표로 만들어 로그에 남긴다(경로 B·C로 함께 빠진다).
    private func exportTable() {
        let rows = seen.values.sorted { $0.code < $1.code }
        var md = "| 코드 | 이름 | 경로 | 수식키 | 횟수 |\n|---|---|---|---|---|\n"
        for s in rows {
            md += "| \(s.code) | \(Self.name(for: s.code)) | \(s.path) | \(s.mods.sorted().joined(separator: ",")) | \(s.count) |\n"
        }
        DiagLog.info(.input, "key probe export", detail: "distinct=\(rows.count) bytes=\(md.utf8.count)")
        for chunk in md.split(separator: "\n") {
            DiagLog.info(.input, "keymap", detail: String(chunk))
        }
        let ac = UIAlertController(title: "표를 로그로 내보냈습니다",
                                   message: "서로 다른 키 \(rows.count)개. 진단 화면에서 로그를 꺼내 docs/KEYMAP_PROBE_RESULT.md 에 붙입니다.",
                                   preferredStyle: .alert)
        ac.addAction(UIAlertAction(title: "확인", style: .default))
        present(ac, animated: true)
    }

    // MARK: 이름 표

    /// UIKeyboardHIDUsage 와 GCKeyCode 는 같은 HID 사용 코드를 쓴다.
    /// 자주 쓰는 것만 이름을 붙이고, 모르는 것은 코드로 남긴다(추측해 적지 않는다).
    static func name(for code: Int) -> String {
        if let n = table[code] { return n }
        if code >= 4 && code <= 29 {   // a~z
            let c = Character(UnicodeScalar(UInt8(97 + code - 4)))
            return "\(c)"
        }
        return "?\(code)"
    }

    private static let table: [Int: String] = [
        30: "1", 31: "2", 32: "3", 33: "4", 34: "5", 35: "6", 36: "7", 37: "8", 38: "9", 39: "0",
        40: "Return", 41: "Esc", 42: "Backspace", 43: "Tab", 44: "Space",
        45: "-", 46: "=", 47: "[", 48: "]", 49: "\\", 51: ";", 52: "'", 53: "`",
        54: ",", 55: ".", 56: "/", 57: "CapsLock",
        58: "F1", 59: "F2", 60: "F3", 61: "F4", 62: "F5", 63: "F6",
        64: "F7", 65: "F8", 66: "F9", 67: "F10", 68: "F11", 69: "F12",
        73: "Insert", 74: "Home", 75: "PageUp", 76: "Delete", 77: "End", 78: "PageDown",
        79: "Right", 80: "Left", 81: "Down", 82: "Up",
        224: "LeftCtrl", 225: "LeftShift", 226: "LeftAlt", 227: "LeftCmd",
        228: "RightCtrl", 229: "RightShift", 230: "RightAlt", 231: "RightCmd",
        144: "Lang1(한/영)", 145: "Lang2(한자)",
    ]
}

// 탐침 화면은 키를 기록만 한다. 앱 전체 탐색(방향키 포커스 이동·Return 실행)이 끼어들지 않게
// Esc 말고는 모두 받아 둔다. Esc 는 기본 처리(뒤로)로 넘겨 화면을 나갈 수 있게 한다.
extension KeyProbeViewController: KeyCommandTarget {
    func handleKey(code: Int, modifiers: UIKeyModifierFlags) -> Bool {
        code != HIDKey.escape
    }
}
