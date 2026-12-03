import UIKit

/// 1단계 첫 화면. 문서 기능은 아직 없다.
/// 2단계에서 이 화면이 문서 목록 + 리본으로 바뀐다.
final class RootViewController: UIViewController {

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "HWP4tvOS"
        view.backgroundColor = UIColor(red: 0.078, green: 0.078, blue: 0.094, alpha: 1)

        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let head = UILabel()
        head.text = "HWP4tvOS \(version) — 1단계(로그·입력 확인)"
        head.font = .systemFont(ofSize: 44, weight: .bold)
        head.textColor = .white

        let note = UILabel()
        note.numberOfLines = 0
        note.text = "문서 편집 기능은 2단계부터 들어옵니다.\n이 빌드는 로그가 제대로 쌓이는지, 키보드·마우스 입력이 들어오는지 확인하는 용도입니다."
        note.font = .systemFont(ofSize: 26, weight: .regular)
        note.textColor = UIColor(white: 0.82, alpha: 1)

        let menu = UIStackView()
        menu.axis = .vertical
        menu.spacing = 20
        for (t, a) in [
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
