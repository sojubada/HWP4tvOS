import UIKit

/// 2단계 첫 화면 — NAS 문서 열기 및 진단·입력 도구 진입점.
final class RootViewController: UIViewController {

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "HWP4tvOS"
        view.backgroundColor = UIColor(red: 0.078, green: 0.078, blue: 0.094, alpha: 1)

        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let head = UILabel()
        head.text = "HWP4tvOS \(version) — 2단계(문서 보기)"
        head.font = .systemFont(ofSize: 44, weight: .bold)
        head.textColor = .white

        let note = UILabel()
        note.numberOfLines = 0
        note.text = "NAS 에서 hwp·hwpx 문서를 골라 엽니다. 문제가 생기면 진단 화면에서 로그를 NAS 로 올려 주십시오."
        note.font = .systemFont(ofSize: 26, weight: .regular)
        note.textColor = UIColor(white: 0.82, alpha: 1)

        let menu = UIStackView()
        menu.axis = .vertical
        menu.spacing = 20
        for (t, a) in [
            ("문서 열기 (NAS)", { self.openNasBrowser() }),
            ("문서 열기 (기기 안)", { self.push(LocalDocsViewController()) }),
            ("키보드 설정", { self.push(KeyboardSetupViewController()) }),
            ("진단", { self.push(DiagScreenViewController()) }),
            ("입력 탐침", { self.push(KeyProbeViewController()) }),
            ("마우스 설정", { self.showMouseSettings() }),
        ] {
            let b = UIButton(type: .system)
            b.setTitle(t, for: .normal)
            b.titleLabel?.font = .systemFont(ofSize: 36, weight: .semibold)
            b.addAction(UIAction { _ in a() }, for: .primaryActionTriggered)
            menu.addArrangedSubview(b)
        }

        let root = UIStackView(arrangedSubviews: [head, note, menu, UIView()])
        root.axis = .vertical
        root.spacing = 36
        root.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(root)
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 60),
            root.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 120),
            root.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -120),
            root.bottomAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.bottomAnchor),
        ])

        DiagLog.info(.ui, "screen enter", detail: "screen=root")
    }

    private func openNasBrowser() {
        let initialPath: String
        if let server = DiagConfig.shared.webdav, server.isValid {
            if let saved = UserDefaults.standard.string(forKey: "nas.lastFolder"),
               !saved.isEmpty,
               saved.hasPrefix(server.rootPath) {
                initialPath = saved
            } else {
                initialPath = server.rootPath
            }
        } else {
            initialPath = "/"
        }
        push(NasBrowserViewController(path: initialPath))
    }

    private func push(_ vc: UIViewController) {
        navigationController?.pushViewController(vc, animated: true)
    }

    private func showMouseSettings() {
        let m = X1MouseController.shared
        let ac = UIAlertController(title: "마우스",
                                   message: "상태 \(m.stateText)\n속도 \(m.speed)\nGCMouse \(GCMouseProbe.shared.summary)",
                                   preferredStyle: .alert)
        ac.addAction(UIAlertAction(title: "속도 +0.1", style: .default) { _ in m.speed = m.speed + 0.1 })
        ac.addAction(UIAlertAction(title: "속도 -0.1", style: .default) { _ in m.speed = m.speed - 0.1 })
        ac.addAction(UIAlertAction(title: "닫기", style: .cancel))
        present(ac, animated: true)
    }
}

