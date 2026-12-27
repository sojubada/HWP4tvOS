import UIKit

/// 아이콘 설계서 3절의 색·상태. 강조색은 첫 화면과 같은 하늘색(HomeStyle.accent) — 오피스 세 앱처럼 켜짐·고른 탭은
/// 강조색 판에 어두운 글자, 포커스는 흰 판이다(2026-12-27).
public enum RibbonColors {
    public static let panelBg       = UIColor(red: 0x14/255, green: 0x14/255, blue: 0x18/255, alpha: 1)
    public static let glyphNormal   = UIColor(red: 0xE6/255, green: 0xE6/255, blue: 0xEB/255, alpha: 1)
    public static let glyphDisabled = UIColor(red: 0xE6/255, green: 0xE6/255, blue: 0xEB/255, alpha: 0.36)
    public static let focusPlate    = UIColor.white
    public static let focusGlyph    = UIColor(red: 0x14/255, green: 0x14/255, blue: 0x18/255, alpha: 1)
    public static let hoverPlate    = UIColor(red: 0x2A/255, green: 0x2A/255, blue: 0x32/255, alpha: 1)
    public static let toggleOnPlate = HomeStyle.accent
    /// 접힌 탭 줄에서 고른 탭.
    public static let quietPlate    = UIColor(red: 0x2B/255, green: 0x2B/255, blue: 0x33/255, alpha: 1)
    public static let danger        = UIColor(red: 0xFF/255, green: 0x5B/255, blue: 0x5B/255, alpha: 1)
}

/// 기능키 하나. 아이콘 48pt, 포커스 판 72pt(반경 12, 1.06배 + 들림), 이름 20pt 굵게.
public final class RibbonActionButton: UIControl {
    public let item: RibbonActionItem

    public var isToggledOn = false { didSet { restyle() } }
    public var isMouseHovered = false { didSet { restyle() } }
    public override var isEnabled: Bool { didSet { restyle() } }

    private let plate = UIView()
    private let iconView = UIImageView()
    private let label = UILabel()

    public init(item: RibbonActionItem) {
        self.item = item
        super.init(frame: .zero)
        build()
        restyle()
    }

    public required init?(coder: NSCoder) {
        fatalError("init(coder:) 는 쓰지 않습니다")
    }

    /// 비활성 기능키는 **화면에 남기고 포커스만 건너뛴다**(설계 4.4절 2항 — 숨기지 않는다).
    public override var canBecomeFocused: Bool { isEnabled }

    private func build() {
        translatesAutoresizingMaskIntoConstraints = false
        plate.layer.cornerRadius = 9
        plate.isUserInteractionEnabled = false
        plate.translatesAutoresizingMaskIntoConstraints = false
        addSubview(plate)

        iconView.contentMode = .scaleAspectFit
        iconView.image = SvgIconLoader.shared.image(for: item.iconID, pointSize: 48)
        iconView.translatesAutoresizingMaskIntoConstraints = false
        plate.addSubview(iconView)

        label.text = item.title
        label.font = .systemFont(ofSize: 15, weight: .semibold)
        label.textAlignment = .center
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 86),
            heightAnchor.constraint(equalToConstant: 76),
            plate.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            plate.centerXAnchor.constraint(equalTo: centerXAnchor),
            plate.widthAnchor.constraint(equalToConstant: 46),
            plate.heightAnchor.constraint(equalToConstant: 46),
            iconView.centerXAnchor.constraint(equalTo: plate.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: plate.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 30),
            iconView.heightAnchor.constraint(equalToConstant: 30),
            label.topAnchor.constraint(equalTo: plate.bottomAnchor, constant: 4),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2)
        ])
    }

    public override func didUpdateFocus(in context: UIFocusUpdateContext,
                                       with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        coordinator.addCoordinatedAnimations({ self.restyle() })
    }

    public override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        guard isEnabled, presses.contains(where: { $0.type == .select }) else {
            super.pressesEnded(presses, with: event)
            return
        }
        sendActions(for: .primaryActionTriggered)
    }

    private func restyle() {
        if !isEnabled {
            plate.backgroundColor = .clear
            plate.transform = .identity
            plate.layer.shadowOpacity = 0
            iconView.tintColor = RibbonColors.glyphDisabled
            label.textColor = RibbonColors.glyphDisabled
            return
        }
        if isFocused {
            plate.backgroundColor = item.isDanger ? RibbonColors.danger : RibbonColors.focusPlate
            iconView.tintColor = RibbonColors.focusGlyph
            label.textColor = item.isDanger ? RibbonColors.danger : .white
            plate.transform = CGAffineTransform(scaleX: 1.06, y: 1.06)
            plate.layer.shadowColor = UIColor.black.cgColor
            plate.layer.shadowOpacity = 0.5
            plate.layer.shadowRadius = 10
            plate.layer.shadowOffset = CGSize(width: 0, height: 3)
            return
        }
        plate.transform = .identity
        plate.layer.shadowOpacity = 0
        if isToggledOn, item.isToggle {
            // 토글 켜짐은 **모양을 바꾸지 않고 판 색으로만** 나타낸다(규격서 3절).
            plate.backgroundColor = RibbonColors.toggleOnPlate
            iconView.tintColor = RibbonColors.focusGlyph
            label.textColor = .white
        } else if isMouseHovered {
            plate.backgroundColor = RibbonColors.hoverPlate
            iconView.tintColor = item.isDanger ? RibbonColors.danger : .white
            label.textColor = .white
        } else {
            plate.backgroundColor = .clear
            iconView.tintColor = item.isDanger ? RibbonColors.danger : RibbonColors.glyphNormal
            label.textColor = item.isDanger ? RibbonColors.danger : RibbonColors.glyphNormal
        }
    }
}
