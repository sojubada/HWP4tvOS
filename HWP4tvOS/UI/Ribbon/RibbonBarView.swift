import UIKit

/// 리본 — 위에 13탭, 아래에 선택된 탭의 기능키.
///
/// 2026-12-21 개편(Rob): TV 는 가로로 길고 세로가 귀하다. 문서 모드에서는 **탭 줄(40pt)만** 남기고 접고,
/// 리본 모드(Tab·탭 누름)에서만 기능키 줄을 펼쳐 문서 **위에 덮는다**(문서 크기는 그대로).
/// 크기: 탭 글자 19pt, 기능키 86×76(아이콘 30, 이름 15pt). 펼쳤을 때 높이 128pt(종전 184pt).
public final class RibbonBarView: UIView {
    public static let collapsedHeight: CGFloat = 40
    public static let expandedHeight: CGFloat = 128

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

        tabScroll.showsHorizontalScrollIndicator = false
        tabScroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(tabScroll)

        tabStack.axis = .horizontal
        tabStack.spacing = 6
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

        NSLayoutConstraint.activate([
            tabScroll.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            tabScroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            tabScroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),
            tabScroll.heightAnchor.constraint(equalToConstant: 36),
            tabStack.topAnchor.constraint(equalTo: tabScroll.topAnchor),
            tabStack.bottomAnchor.constraint(equalTo: tabScroll.bottomAnchor),
            tabStack.leadingAnchor.constraint(equalTo: tabScroll.leadingAnchor),
            tabStack.trailingAnchor.constraint(equalTo: tabScroll.trailingAnchor),
            tabStack.heightAnchor.constraint(equalTo: tabScroll.heightAnchor),
            divider.topAnchor.constraint(equalTo: tabScroll.bottomAnchor, constant: 2),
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
        superview?.layoutIfNeeded()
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

final class RibbonTabButton: UIButton {
    let tab: RibbonTab
    var isTabSelected = false { didSet { restyle() } }

    init(tab: RibbonTab) {
        self.tab = tab
        super.init(frame: .zero)
        setTitle(tab.title, for: .normal)
        titleLabel?.font = .systemFont(ofSize: 19, weight: .semibold)
        configuration = {
            var config = UIButton.Configuration.plain()
            config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = .systemFont(ofSize: 19, weight: .semibold)
                return out
            }
            config.contentInsets = NSDirectionalEdgeInsets(top: 3, leading: 14, bottom: 3, trailing: 14)
            return config
        }()
        layer.cornerRadius = 8
        restyle()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) 는 쓰지 않습니다")
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext,
                                 with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        coordinator.addCoordinatedAnimations({ self.restyle() })
    }

    private func restyle() {
        if isFocused {
            backgroundColor = RibbonColors.focusPlate
            setTitleColor(RibbonColors.focusGlyph, for: .normal)
            transform = CGAffineTransform(scaleX: 1.05, y: 1.05)
        } else if isTabSelected {
            backgroundColor = RibbonColors.toggleOnPlate
            setTitleColor(.white, for: .normal)
            transform = .identity
        } else {
            backgroundColor = .clear
            setTitleColor(RibbonColors.glyphNormal, for: .normal)
            transform = .identity
        }
    }
}
