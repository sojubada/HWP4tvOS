import UIKit

/// 리본 — 위에 13탭, 아래에 선택된 탭의 기능키.
///
/// 2026-12-21 개편(Rob): TV 는 가로로 길고 세로가 귀하다. 문서 모드에서는 **탭 줄만** 남기고 접고,
/// 리본 모드(Tab·탭 누름)에서만 기능키 줄을 펼쳐 문서 **위에 덮는다**(문서 크기는 그대로).
/// 2026-12-27(Rob): 접힌 줄은 docx4tvOS 의 도구 막대와 같은 틀 — 높이 66pt, 왼쪽에 문서 이름(점 = 고침), 오른쪽에 탭.
/// 크기: 탭 글자 20pt, 기능키 86×76(아이콘 30, 이름 15pt). 펼쳤을 때 높이 154pt.
public final class RibbonBarView: UIView {
    public static let collapsedHeight: CGFloat = 66
    public static let expandedHeight: CGFloat = 154

    public var onAction: ((RibbonActionItem) -> Void)?
    /// 탭을 눌렀다(마우스로 접힌 탭 줄을 누르면 펼치기용).
    public var onTabTapped: ((RibbonTab) -> Void)?
    public private(set) var isExpanded = false
    private var heightConstraint: NSLayoutConstraint?
    public private(set) var selectedTab: RibbonTab = .file

    private let tabScroll = UIScrollView()
    private let tabStack = UIStackView()
    private let actionScroll = UIScrollView()
    private let actionStack = UIStackView()
    private let divider = UIView()
    private let dot = UIView()
    private let nameLabel = UILabel()

    private var tabButtons: [RibbonTab: RibbonTabButton] = [:]
    private var actionButtons: [RibbonActionButton] = []
    private var context = RibbonContext()
    private var activeToggleActionIDs: Set<String> = []

    public override init(frame: CGRect) {
        super.init(frame: frame)
        build()
        select(.file)
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        build()
        select(.file)
    }

    private func build() {
        backgroundColor = RibbonColors.panelBg

        dot.backgroundColor = HomeStyle.accent
        dot.layer.cornerRadius = 6
        nameLabel.font = .systemFont(ofSize: 24, weight: .bold)
        nameLabel.textColor = HomeStyle.text
        nameLabel.lineBreakMode = .byTruncatingMiddle
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for v in [dot, nameLabel] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }

        tabScroll.showsHorizontalScrollIndicator = false
        tabScroll.clipsToBounds = false         // 포커스로 커진 탭이 잘리지 않게
        tabScroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(tabScroll)

        tabStack.axis = .horizontal
        tabStack.spacing = 4
        tabStack.alignment = .center
        tabStack.translatesAutoresizingMaskIntoConstraints = false
        tabScroll.addSubview(tabStack)

        for tab in RibbonTab.allCases {
            let button = RibbonTabButton(tab: tab)
            button.addTarget(self, action: #selector(tabTapped(_:)), for: .primaryActionTriggered)
            tabButtons[tab] = button
            tabStack.addArrangedSubview(button)
        }

        divider.backgroundColor = UIColor(white: 1, alpha: 0.12)
        divider.translatesAutoresizingMaskIntoConstraints = false
        addSubview(divider)

        actionScroll.showsHorizontalScrollIndicator = false
        actionScroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(actionScroll)

        actionStack.axis = .horizontal
        actionStack.spacing = 8
        actionStack.alignment = .center
        actionStack.translatesAutoresizingMaskIntoConstraints = false
        actionScroll.addSubview(actionStack)

        // 탭 줄은 제 폭만큼 오른쪽에 붙고, 남는 왼쪽을 이름이 쓴다.
        let fit = tabScroll.widthAnchor.constraint(equalTo: tabStack.widthAnchor)
        fit.priority = .defaultHigh
        NSLayoutConstraint.activate([
            dot.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 40),
            dot.centerYAnchor.constraint(equalTo: tabScroll.centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: 12),
            dot.heightAnchor.constraint(equalToConstant: 12),
            nameLabel.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 14),
            nameLabel.centerYAnchor.constraint(equalTo: tabScroll.centerYAnchor),
            nameLabel.trailingAnchor.constraint(lessThanOrEqualTo: tabScroll.leadingAnchor, constant: -20),
            nameLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 520),
            fit,
            tabScroll.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            tabScroll.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 300),
            tabScroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -36),
            tabScroll.heightAnchor.constraint(equalToConstant: 50),
            tabStack.topAnchor.constraint(equalTo: tabScroll.topAnchor),
            tabStack.bottomAnchor.constraint(equalTo: tabScroll.bottomAnchor),
            tabStack.leadingAnchor.constraint(equalTo: tabScroll.leadingAnchor),
            tabStack.trailingAnchor.constraint(equalTo: tabScroll.trailingAnchor),
            tabStack.heightAnchor.constraint(equalTo: tabScroll.heightAnchor),
            divider.topAnchor.constraint(equalTo: tabScroll.bottomAnchor, constant: 7),
            divider.leadingAnchor.constraint(equalTo: leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: trailingAnchor),
            divider.heightAnchor.constraint(equalToConstant: 1),
            actionScroll.topAnchor.constraint(equalTo: divider.bottomAnchor, constant: 4),
            actionScroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            actionScroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),
            actionScroll.heightAnchor.constraint(equalToConstant: 80),
            actionStack.topAnchor.constraint(equalTo: actionScroll.topAnchor),
            actionStack.bottomAnchor.constraint(equalTo: actionScroll.bottomAnchor),
            actionStack.leadingAnchor.constraint(equalTo: actionScroll.leadingAnchor),
            actionStack.trailingAnchor.constraint(equalTo: actionScroll.trailingAnchor),
            actionStack.heightAnchor.constraint(equalTo: actionScroll.heightAnchor)
        ])
    }

    /// 펼치기(기능키 줄 보임)·접기(탭 줄만).
    public func setExpanded(_ expanded: Bool) {
        if heightConstraint == nil {
            heightConstraint = heightAnchor.constraint(equalToConstant: Self.collapsedHeight)
            heightConstraint?.isActive = true
        }
        isExpanded = expanded
        heightConstraint?.constant = expanded ? Self.expandedHeight : Self.collapsedHeight
        actionScroll.isHidden = !expanded
        divider.isHidden = !expanded
        backgroundColor = expanded ? RibbonColors.panelBg : RibbonColors.panelBg.withAlphaComponent(0.92)
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = expanded ? 0.5 : 0
        layer.shadowRadius = 12
        layer.shadowOffset = CGSize(width: 0, height: 6)
        for button in tabButtons.values { button.isQuiet = !expanded }
        superview?.layoutIfNeeded()
    }

    /// 문서 이름과 고침 표시(점).
    public func setDocument(name: String, dirty: Bool) {
        nameLabel.text = name
        nameLabel.accessibilityLabel = name + (dirty ? " 고침" : "")
        dot.alpha = dirty ? 1 : 0.18
    }

    public func select(_ tab: RibbonTab) {
        selectedTab = tab
        for (id, button) in tabButtons { button.isTabSelected = (id == tab) }
        rebuild()
    }

    public func refresh(context: RibbonContext, activeToggleActionIDs: Set<String>) {
        self.context = context
        self.activeToggleActionIDs = activeToggleActionIDs
        applyStates()
    }

    private func rebuild() {
        actionButtons.forEach { $0.removeFromSuperview() }
        actionButtons.removeAll()
        for item in RibbonCatalog.items(for: selectedTab) {
            let button = RibbonActionButton(item: item)
            button.addTarget(self, action: #selector(actionTapped(_:)), for: .primaryActionTriggered)
            actionStack.addArrangedSubview(button)
            actionButtons.append(button)
        }
        applyStates()
    }

    private func applyStates() {
        let store = CapabilitiesStore.shared
        for button in actionButtons {
            button.isEnabled = store.isEnabled(button.item, context: context)
            // 토글은 **actionID** 로 본다. featureID 로 보면 정렬 네 개가 같이 켜진다.
            button.isToggledOn = activeToggleActionIDs.contains(button.item.actionID)
        }
    }

    @objc private func tabTapped(_ sender: RibbonTabButton) {
        select(sender.tab)
        onTabTapped?(sender.tab)
    }

    @objc private func actionTapped(_ sender: RibbonActionButton) { onAction?(sender.item) }
}

/// 리본 탭 하나. 오피스 세 앱의 도구 단추와 같은 옷 — 포커스는 흰 판, 고른 탭은 강조색 판.
final class RibbonTabButton: UIControl {
    let tab: RibbonTab
    var isTabSelected = false { didSet { restyle() } }
    /// 접힌 줄(문서 모드)에서는 고른 탭을 옅게만 보인다.
    var isQuiet = true { didSet { restyle() } }
    private let label = UILabel()

    init(tab: RibbonTab) {
        self.tab = tab
        super.init(frame: .zero)
        label.text = tab.title
        label.font = .systemFont(ofSize: 20, weight: .bold)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        layer.cornerRadius = 10
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 50),
            widthAnchor.constraint(greaterThanOrEqualToConstant: 68),
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 18)
        ])
        isAccessibilityElement = true
        accessibilityLabel = tab.title
        accessibilityTraits = .button
        restyle()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) 는 쓰지 않습니다")
    }

    override var canBecomeFocused: Bool { isEnabled }

    override func didUpdateFocus(in context: UIFocusUpdateContext,
                                 with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        coordinator.addCoordinatedAnimations({ self.restyle() })
    }

    /// 리모컨 가운데 단추. (키보드·마우스는 FocusDriver 가 같은 동작을 부른다.)
    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        guard presses.contains(where: { $0.type == .select }) else {
            super.pressesEnded(presses, with: event)
            return
        }
        sendActions(for: .primaryActionTriggered)
    }

    private func restyle() {
        // 문서 모드에서도 포커스는 탭 줄에 머문다. 조작 대상이 아니므로 흰 판으로 보이지 않게 한다.
        let lit = isFocused && !isQuiet
        let on = isTabSelected && !isQuiet
        backgroundColor = lit ? RibbonColors.focusPlate : on ? RibbonColors.toggleOnPlate
            : isTabSelected ? RibbonColors.quietPlate : .clear
        label.textColor = lit || on ? RibbonColors.focusGlyph : RibbonColors.glyphNormal
        transform = lit ? CGAffineTransform(scaleX: 1.05, y: 1.05) : .identity
    }
}
