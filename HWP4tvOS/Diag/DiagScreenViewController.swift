import UIKit

/// AP-01 진단 화면. 리모컨만으로 조작되게 만든다.
/// 3m·55인치 기준이라 글자는 크고 굵게 쓴다. 이 화면이 릴리즈 수를 줄이는 장치다.
final class DiagScreenViewController: UIViewController {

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
        stack.addArrangedSubview(sectionTitle("로그 전송 대상 (NAS)"))
        stack.addArrangedSubview(buttonRow([
            ("주소 입력", { self.askSinkAddress() }),
            ("전송 끄기", {
                DiagNetSink.shared.retarget(nil)
                DiagLog.info(.lifecycle, "diag sink off", detail: "target=-")
                self.refreshStatus()
            }),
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

    private func askSinkAddress() {
        let ac = UIAlertController(title: "NAS 주소", message: "예: 192.168.0.20:9999", preferredStyle: .alert)
        ac.addTextField { tf in
            tf.text = DiagConfig.shared.sinkHostPort
            tf.keyboardType = .URL
        }
        ac.addAction(UIAlertAction(title: "저장", style: .default) { _ in
            let v = ac.textFields?.first?.text
            DiagNetSink.shared.retarget(v?.isEmpty == true ? nil : v)
            self.refreshStatus()
        })
        ac.addAction(UIAlertAction(title: "취소", style: .cancel))
        present(ac, animated: true)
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
        let (t, m): (String, String)
        switch r {
        case .ok(let s):   (t, m) = ("완료", s)
        case .fail(let s): (t, m) = ("실패", s)
        }
        let ac = UIAlertController(title: t, message: m, preferredStyle: .alert)
        ac.addAction(UIAlertAction(title: "확인", style: .default))
        present(ac, animated: true)
    }

    private func refreshStatus() {
        DiagFileSink.shared.status { f in
            DiagNetSink.shared.status { n in
                let mem = DiagScreenViewController.footprintMB()
                self.statusLabel.text =
                    "로그파일 \(f.files)개 · 오늘 \(f.todayBytes / 1024)KB · 줄 \(f.lines) · 쓰기실패 \(f.writeFails)\n"
                  + "전송 \(n.target) · ready=\(n.ready ? 1 : 0) · 보냄 \(n.sent) · 실패 \(n.failed) · 버림 \(n.dropped)\n"
                  + "메모리 \(mem)MB / 상한 2097MB · 폴더 \(f.dir)"
            }
        }
    }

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
