import UIKit

/// AP-01 진단 화면. 리모컨만으로 조작되게 만든다.
/// 3m·55인치 기준이라 글자는 크고 굵게 쓴다. 이 화면이 릴리즈 수를 줄이는 장치다.
final class DiagScreenViewController: UIViewController {
    /// 알림창은 작은 창으로 바꿔 띄운다(문서를 가리지 않게).
    override func present(_ vc: UIViewController, animated flag: Bool, completion: (() -> Void)? = nil) {
        let small = SmallWindow.swap(vc, from: self)
        super.present(small, animated: flag && small === vc, completion: completion)
    }


    private let stack = UIStackView()
    private let statusLabel = UILabel()
    private var levelRows: [DiagCategory: LevelRow] = [:]

    // MARK: 생명주기

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "진단"
        view.backgroundColor = UIColor(red: 0.078, green: 0.078, blue: 0.094, alpha: 1) // #141418
        buildUI()
        refreshStatus()
        DiagLog.info(.ui, "screen enter", detail: "screen=diag")
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        refreshStatus()
    }

    // MARK: 화면 구성

    private func buildUI() {
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 90),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -90),
        ])

        stack.axis = .vertical
        stack.spacing = 18
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: scroll.topAnchor, constant: 24),
            stack.bottomAnchor.constraint(equalTo: scroll.bottomAnchor, constant: -24),
            stack.leadingAnchor.constraint(equalTo: scroll.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
            stack.widthAnchor.constraint(equalTo: scroll.widthAnchor),
        ])

        // 지금 상태
        statusLabel.numberOfLines = 0
        statusLabel.font = .monospacedSystemFont(ofSize: 26, weight: .semibold)
        statusLabel.textColor = UIColor(white: 0.90, alpha: 1)
        stack.addArrangedSubview(sectionTitle("지금 상태"))
        stack.addArrangedSubview(statusLabel)

        // 일괄 레벨
        stack.addArrangedSubview(sectionTitle("레벨 일괄"))
        stack.addArrangedSubview(buttonRow([
            ("전부 info",  { DiagConfig.shared.setLevelAll(.info);  self.syncLevelRows() }),
            ("전부 debug", { DiagConfig.shared.setLevelAll(.debug); self.syncLevelRows() }),
            ("전부 off",   { DiagConfig.shared.setLevelAll(.off);   self.syncLevelRows() }),
        ]))

        // 카테고리별 레벨
        stack.addArrangedSubview(sectionTitle("카테고리별 레벨 (좌우로 바꿈)"))
        for c in DiagCategory.allCases {
            let row = LevelRow(category: c)
            levelRows[c] = row
            stack.addArrangedSubview(row)
        }

        // 전송 대상
        let curInsecure = DiagConfig.shared.webdav?.allowInsecureTLS == true
        let insecureTitle = curInsecure ? "인증서 검사 끄기: 켬" : "인증서 검사 끄기: 끔"
        stack.addArrangedSubview(sectionTitle("로그 전송 대상 (NAS WebDAV)"))
        stack.addArrangedSubview(buttonRow([
            ("NAS WebDAV", { self.askWebDAVConfig() }),
            ("지금 NAS 로 올리기", { self.flushWebDAVNow() }),
            (insecureTitle, { self.toggleInsecureTLS() }),
        ]))

        // 꺼내기
        stack.addArrangedSubview(sectionTitle("로그 꺼내기"))
        stack.addArrangedSubview(buttonRow([
            ("WebDAV 업로드", { DiagExport.uploadRecentToWebDAV { self.toast($0) } }),
            ("AirDrop 보내기", { DiagExport.sendRecentByAirDrop { self.toast($0) } }),
            ("로그 비우기",   { self.confirmClear() }),
        ]))

        // 기능 스위치
        stack.addArrangedSubview(sectionTitle("기능 스위치 (2단계 이후 적용)"))
        for s in DiagConfig.Switch.allCases {
            stack.addArrangedSubview(SwitchRow(sw: s))
        }

        // 마지막 실패
        stack.addArrangedSubview(sectionTitle("마지막 실패"))
        let fail = UILabel()
        fail.numberOfLines = 0
        fail.font = .monospacedSystemFont(ofSize: 22, weight: .regular)
        fail.textColor = UIColor(red: 1, green: 0.36, blue: 0.36, alpha: 1)
        fail.text = DiagConfig.shared.lastFailure ?? "없음"
        stack.addArrangedSubview(fail)
    }

    private func sectionTitle(_ t: String) -> UILabel {
        let l = UILabel()
        l.text = t
        l.font = .systemFont(ofSize: 32, weight: .bold)
        l.textColor = .white
        return l
    }

    private func buttonRow(_ items: [(String, () -> Void)]) -> UIStackView {
        let row = UIStackView()
        row.axis = .horizontal
        row.spacing = 24
        row.distribution = .fillEqually
        for (title, action) in items {
            let b = UIButton(type: .system)
            b.setTitle(title, for: .normal)
            b.titleLabel?.font = .systemFont(ofSize: 28, weight: .semibold)
            b.addAction(UIAction { _ in action() }, for: .primaryActionTriggered)
            row.addArrangedSubview(b)
        }
        return row
    }

    // MARK: 동작

    private func syncLevelRows() {
        for (_, r) in levelRows { r.sync() }
        refreshStatus()
    }

    private func askWebDAVConfig() {
        let current = DiagConfig.shared.webdav
        let ac = UIAlertController(
            title: "NAS WebDAV",
            message: "예: https://cooltall.iptime.org:5006/dav",
            preferredStyle: .alert
        )
        ac.addTextField { tf in
            tf.placeholder = "URL (https://...)"
            tf.text = current?.urlString
            tf.keyboardType = .URL
        }
        ac.addTextField { tf in
            tf.placeholder = "아이디"
            tf.text = current?.username
        }
        ac.addTextField { tf in
            tf.placeholder = "비밀번호"
            tf.text = current?.password
            tf.isSecureTextEntry = true
        }

        let saveHandler: (Bool) -> Void = { testAfterSave in
            let urlText = ac.textFields?[0].text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let userText = ac.textFields?[1].text ?? ""
            let passText = ac.textFields?[2].text ?? ""

            var candidate = WebDAVServer()
            candidate.urlString = urlText
            candidate.username = userText
            candidate.password = passText
            candidate.allowInsecureTLS = current?.allowInsecureTLS ?? false

            guard candidate.isValid else {
                self.toastMessage(title: "입력 오류", message: "http(s):// 로 시작하는 주소를 넣어 주십시오")
                return
            }

            DiagConfig.shared.webdav = candidate
            DiagWebDAVSink.shared.reconfigure()
            self.refreshStatus()

            if testAfterSave {
                let client = WebDAVClient(server: candidate)
                client.testConnection { res in
                    switch res {
                    case .success:
                        self.toastMessage(title: "연결 시험", message: "연결됨")
                    case .failure(let err):
                        self.toastMessage(title: "연결 시험", message: err.localizedDescription)
                    }
                }
            }
        }

        ac.addAction(UIAlertAction(title: "저장", style: .default) { _ in saveHandler(false) })
        ac.addAction(UIAlertAction(title: "저장하고 연결 시험", style: .default) { _ in saveHandler(true) })
        ac.addAction(UIAlertAction(title: "취소", style: .cancel))
        present(ac, animated: true)
    }

    private func toggleInsecureTLS() {
        var next = DiagConfig.shared.webdav ?? WebDAVServer()
        next.allowInsecureTLS.toggle()
        if !next.urlString.isEmpty {
            DiagConfig.shared.webdav = next
        } else {
            UserDefaults.standard.set(next.allowInsecureTLS, forKey: "diag.webdav.insecure")
        }
        DiagWebDAVSink.shared.reconfigure()
        // buildUI() 를 다시 부르면 화면이 한 벌 더 쌓인다 — 단추 글자는 다음 진입 때 바뀐다.
        toastMessage(title: "인증서 검사 끄기", message: next.allowInsecureTLS ? "켬 (자체 서명 인증서 허용)" : "끔")
        refreshStatus()
    }

    private func flushWebDAVNow() {
        DiagWebDAVSink.shared.flushNow { ok, msg in
            self.toastMessage(title: ok ? "업로드 완료" : "업로드 실패", message: msg)
            self.refreshStatus()
        }
    }

    private func confirmClear() {
        let ac = UIAlertController(title: "로그를 비웁니까?", message: "되돌릴 수 없습니다", preferredStyle: .alert)
        ac.addAction(UIAlertAction(title: "비우기", style: .destructive) { _ in
            DiagFileSink.shared.clearAll()
            self.refreshStatus()
        })
        ac.addAction(UIAlertAction(title: "취소", style: .cancel))
        present(ac, animated: true)
    }

    private func toast(_ r: DiagExport.Result) {
        switch r {
        case .ok(let s):   toastMessage(title: "완료", message: s)
        case .fail(let s): toastMessage(title: "실패", message: s)
        }
    }

    private func toastMessage(title: String, message: String) {
        let ac = UIAlertController(title: title, message: message, preferredStyle: .alert)
        ac.addAction(UIAlertAction(title: "확인", style: .default))
        present(ac, animated: true)
    }

    private func refreshStatus() {
        DiagFileSink.shared.status { f in
            DiagWebDAVSink.shared.status { w in
                let mem = DiagScreenViewController.footprintMB()
                let timeStr: String
                if let at = w.lastAt {
                    timeStr = Self.clockFormatter.string(from: at)
                } else {
                    timeStr = "--:--:--"
                }
                let lines = [
                    "로그파일 \(f.files)개 · 오늘 \(f.todayBytes / 1024)KB · 줄 \(f.lines) · 쓰기실패 \(f.writeFails) · 상한버림 \(f.capDropped) · 묶음 \(f.repeatsCollapsed)",
                    "NAS \(w.host) · 올림 \(w.uploads) · 실패 \(w.failures) · 최근 \(w.lastResult) \(timeStr)",
                    "메모리 \(mem)MB / 상한 2097MB · 폴더 \(f.dir)",
                ]
                self.statusLabel.text = lines.joined(separator: "\n")
            }
        }
    }

    private static let clockFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "HH:mm:ss"
        return df
    }()

    static func footprintMB() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kerr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard kerr == KERN_SUCCESS else { return -1 }
        return Int(info.phys_footprint) / (1024 * 1024)
    }
}

// MARK: - 행

private final class LevelRow: UIStackView {
    private let category: DiagCategory
    private let valueLabel = UILabel()

    init(category: DiagCategory) {
        self.category = category
        super.init(frame: .zero)
        axis = .horizontal
        spacing = 20
        let name = UILabel()
        name.text = category.rawValue
        name.font = .systemFont(ofSize: 28, weight: .medium)
        name.textColor = UIColor(white: 0.90, alpha: 1)
        name.widthAnchor.constraint(equalToConstant: 260).isActive = true
        addArrangedSubview(name)

        let down = makeButton("◀") { self.step(-1) }
        let up = makeButton("▶") { self.step(+1) }
        valueLabel.font = .monospacedSystemFont(ofSize: 28, weight: .bold)
        valueLabel.textColor = .white
        valueLabel.textAlignment = .center
        valueLabel.widthAnchor.constraint(equalToConstant: 160).isActive = true

        addArrangedSubview(down)
        addArrangedSubview(valueLabel)
        addArrangedSubview(up)
        addArrangedSubview(UIView())
        sync()
    }

    required init(coder: NSCoder) { fatalError() }

    private func makeButton(_ t: String, _ a: @escaping () -> Void) -> UIButton {
        let b = UIButton(type: .system)
        b.setTitle(t, for: .normal)
        b.titleLabel?.font = .systemFont(ofSize: 30, weight: .bold)
        b.addAction(UIAction { _ in a() }, for: .primaryActionTriggered)
        return b
    }

    private func step(_ d: Int) {
        let cur = DiagConfig.shared.level(category).rawValue
        let next = max(0, min(DiagLevel.off.rawValue, cur + d))
        DiagConfig.shared.setLevel(DiagLevel(rawValue: next) ?? .info, for: category)
        sync()
    }

    func sync() { valueLabel.text = DiagConfig.shared.level(category).label }
}

private final class SwitchRow: UIStackView {
    private let sw: DiagConfig.Switch
    private let valueLabel = UILabel()

    init(sw: DiagConfig.Switch) {
        self.sw = sw
        super.init(frame: .zero)
        axis = .horizontal
        spacing = 20
        let name = UILabel()
        name.text = sw.title
        name.font = .systemFont(ofSize: 28, weight: .medium)
        name.textColor = UIColor(white: 0.90, alpha: 1)
        name.widthAnchor.constraint(equalToConstant: 420).isActive = true
        addArrangedSubview(name)

        valueLabel.font = .monospacedSystemFont(ofSize: 28, weight: .bold)
        valueLabel.textColor = .white
        valueLabel.widthAnchor.constraint(equalToConstant: 120).isActive = true
        addArrangedSubview(valueLabel)

        let b = UIButton(type: .system)
        b.setTitle("바꾸기", for: .normal)
        b.titleLabel?.font = .systemFont(ofSize: 26, weight: .semibold)
        b.addAction(UIAction { [weak self] _ in self?.toggle() }, for: .primaryActionTriggered)
        addArrangedSubview(b)
        addArrangedSubview(UIView())
        sync()
    }

    required init(coder: NSCoder) { fatalError() }

    private func toggle() {
        let cur = DiagConfig.shared.intValue(sw)
        let next = (sw == .saveModeForce) ? (cur + 1) % 3 : (cur == 0 ? 1 : 0)
        DiagConfig.shared.setInt(next, for: sw)
        sync()
    }

    private func sync() {
        let v = DiagConfig.shared.intValue(sw)
        valueLabel.text = (sw == .saveModeForce) ? ["자동", "mode0", "mode1"][min(v, 2)] : (v != 0 ? "켬" : "끔")
    }
}
