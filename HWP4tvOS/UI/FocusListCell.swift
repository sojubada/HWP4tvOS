import UIKit

/// 목록 줄 — 오피스 세 앱의 파일 목록과 같은 옷(아이콘·굵은 이름·오른쪽 정보, 포커스는 흰 판에 어두운 글자).
final class FocusListCell: UITableViewCell {
    static let height: CGFloat = 72
    private var isFolder = false

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: .value1, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        focusStyle = .custom
        contentView.layer.cornerRadius = HomeStyle.radius
        textLabel?.font = .systemFont(ofSize: 30, weight: .bold)
        textLabel?.lineBreakMode = .byTruncatingMiddle
        detailTextLabel?.font = .monospacedDigitSystemFont(ofSize: 22, weight: .medium)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 는 쓰지 않습니다") }

    func set(icon: String, title: String, detail: String, folder: Bool = false) {
        imageView?.image = SvgIconLoader.shared.image(for: icon, pointSize: 36)
        textLabel?.text = title
        detailTextLabel?.text = detail
        isFolder = folder
        accessibilityLabel = title
        applyColors()
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        coordinator.addCoordinatedAnimations({ self.applyColors() })
    }

    private func applyColors() {
        contentView.backgroundColor = isFocused ? .white : .clear
        textLabel?.textColor = isFocused ? HomeStyle.ink : HomeStyle.text
        detailTextLabel?.textColor = isFocused ? UIColor(white: 0.3, alpha: 1) : HomeStyle.dim
        imageView?.tintColor = isFocused ? HomeStyle.ink : isFolder ? HomeStyle.dim : HomeStyle.accent
    }
}

/// 목록 화면의 머리 — 강조색 막대, 큰 제목, 작은 설명. 목록을 내려도 위에 남는다.
final class ListHeaderView: UIView {
    static let height: CGFloat = 116
    private let head = UILabel(), sub = UILabel()

    init(title: String, detail: String) {
        super.init(frame: .zero)
        // 위쪽 안전 영역으로 지나가는 줄도 가린다.
        let back = UIView(), line = UIView()
        back.backgroundColor = HomeStyle.shell
        line.backgroundColor = HomeStyle.accent
        head.text = title
        head.font = .systemFont(ofSize: 44, weight: .heavy)
        head.textColor = HomeStyle.text
        head.lineBreakMode = .byTruncatingHead
        sub.text = detail
        sub.font = .systemFont(ofSize: 22, weight: .medium)
        sub.textColor = HomeStyle.dim
        for v in [back, line, head, sub] as [UIView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            back.topAnchor.constraint(equalTo: topAnchor, constant: -200),
            back.bottomAnchor.constraint(equalTo: bottomAnchor),
            back.leadingAnchor.constraint(equalTo: leadingAnchor),
            back.trailingAnchor.constraint(equalTo: trailingAnchor),
            line.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),       // 목록은 이미 화면 안전 영역만큼 들어와 있다
            line.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            line.widthAnchor.constraint(equalToConstant: 8),
            line.heightAnchor.constraint(equalToConstant: 84),
            head.leadingAnchor.constraint(equalTo: line.trailingAnchor, constant: 22),
            head.topAnchor.constraint(equalTo: line.topAnchor, constant: -2),
            head.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            sub.leadingAnchor.constraint(equalTo: head.leadingAnchor),
            sub.bottomAnchor.constraint(equalTo: line.bottomAnchor),
            sub.trailingAnchor.constraint(equalTo: head.trailingAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 는 쓰지 않습니다") }
}
