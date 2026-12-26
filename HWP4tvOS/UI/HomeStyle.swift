import UIKit

/// 첫 화면의 옷 — docx4tvOS·xlsx4tvOS·pptx4tvOS 와 같은 틀(어두운 껍데기, 왼쪽 앱의 얼굴, 오른쪽 줄 목록, 포커스는 흰 판).
/// 이 앱만의 것은 하늘색과 원고지 무늬다.
enum HomeStyle {
    static let shell = rgb(0x141418), panel = rgb(0x1E1E24), text = rgb(0xF2F2F5), dim = rgb(0xA8A8B3), ink = rgb(0x141418)
    static let accent = rgb(0x6CC6F5), desk = rgb(0x152431)
    static let radius: CGFloat = 14

    static func rgb(_ v: UInt32, _ a: CGFloat = 1) -> UIColor {
        UIColor(red: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: a)
    }
}

/// 첫 화면의 한 줄. 높이가 정해져 있어 기기의 글자·대비 설정에 따라 커지거나 눌리지 않는다.
final class HomeRow: UIControl {
    let title: String
    private let titleLabel = UILabel(), detailLabel = UILabel(), icon = UIImageView(), bar = UIView()

    init(icon iconID: String, title: String, detail: String, action: @escaping () -> Void) {
        self.title = title
        super.init(frame: .zero)
        layer.cornerRadius = HomeStyle.radius
        titleLabel.text = title
        titleLabel.font = .systemFont(ofSize: 30, weight: .bold)
        titleLabel.lineBreakMode = .byTruncatingMiddle
        detailLabel.text = detail
        detailLabel.font = .systemFont(ofSize: 22, weight: .medium)
        detailLabel.textAlignment = .right
        detailLabel.lineBreakMode = .byTruncatingHead
        icon.image = SvgIconLoader.shared.image(for: iconID, pointSize: 40)
        icon.contentMode = .scaleAspectFit
        bar.backgroundColor = HomeStyle.accent
        bar.layer.cornerRadius = 3
        for v in [bar, icon, titleLabel, detailLabel] as [UIView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            v.isUserInteractionEnabled = false
            addSubview(v)
        }
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        detailLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 78),
            bar.leadingAnchor.constraint(equalTo: leadingAnchor), bar.widthAnchor.constraint(equalToConstant: 6),
            bar.topAnchor.constraint(equalTo: topAnchor, constant: 14), bar.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14),
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 28), icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 38), icon.heightAnchor.constraint(equalToConstant: 38),
            titleLabel.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 22), titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            detailLabel.leadingAnchor.constraint(greaterThanOrEqualTo: titleLabel.trailingAnchor, constant: 20),
            detailLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -26), detailLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            detailLabel.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, multiplier: 0.5),
        ])
        isAccessibilityElement = true
        accessibilityLabel = title
        accessibilityTraits = .button
        addAction(UIAction { _ in action() }, for: .primaryActionTriggered)
        restyle()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 는 쓰지 않습니다") }

    override var canBecomeFocused: Bool { isEnabled }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        coordinator.addCoordinatedAnimations { self.restyle() }
    }

    /// 리모컨 가운데 단추. (키보드·마우스는 FocusDriver 가 같은 동작을 부른다.)
    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        guard presses.contains(where: { $0.type == .select }) else { super.pressesEnded(presses, with: event); return }
        sendActions(for: .primaryActionTriggered)
    }

    private func restyle() {
        backgroundColor = isFocused ? .white : HomeStyle.panel
        titleLabel.textColor = isFocused ? HomeStyle.ink : HomeStyle.text
        detailLabel.textColor = isFocused ? UIColor(white: 0.3, alpha: 1) : HomeStyle.dim
        icon.tintColor = isFocused ? HomeStyle.ink : HomeStyle.accent
        transform = isFocused ? CGAffineTransform(scaleX: 1.02, y: 1.02) : .identity
    }
}

/// 앱의 얼굴 — 원고지 위에 아이콘과 같은 '가' 와 커서.
final class HomeMotifView: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = HomeStyle.desk
        contentMode = .redraw
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 는 쓰지 않습니다") }

    override func draw(_ rect: CGRect) {
        guard let c = UIGraphicsGetCurrentContext() else { return }
        func line(_ points: [(CGFloat, CGFloat)]) { c.addLines(between: points.map { CGPoint(x: $0.0, y: $0.1) }) }
        // 원고지 칸: 줄 사이에 좁은 띠가 있다.
        c.setStrokeColor(HomeStyle.accent.withAlphaComponent(0.2).cgColor)
        c.setLineWidth(2)
        for row in 0..<5 {
            let y = CGFloat(row) * 136 - 40
            line([(0, y), (bounds.maxX, y)])
            line([(0, y + 110), (bounds.maxX, y + 110)])
            for x in stride(from: CGFloat(30), to: bounds.maxX, by: 110) { line([(x, y), (x, y + 110)]) }
        }
        c.strokePath()
        c.setLineCap(.round)
        c.setLineJoin(.round)
        c.setLineWidth(66)
        c.setStrokeColor(HomeStyle.rgb(0x4C86EE).cgColor)
        line([(128, 218), (292, 218), (292, 452)])
        c.strokePath()
        c.setStrokeColor(HomeStyle.rgb(0xFF9B8C).cgColor)
        line([(424, 196), (424, 462)])
        line([(424, 322), (504, 322)])
        c.strokePath()
        c.setLineWidth(16)
        c.setStrokeColor(HomeStyle.accent.cgColor)
        line([(604, 222), (604, 440)])
        for (y, bend) in [(CGFloat(210), CGFloat(14)), (452, -14)] {
            for side in [CGFloat(-22), 22] {
                c.move(to: CGPoint(x: 604 + side, y: y))
                c.addQuadCurve(to: CGPoint(x: 604, y: y + bend), control: CGPoint(x: 604 + side * 0.2, y: y))
            }
        }
        c.strokePath()
    }
}
