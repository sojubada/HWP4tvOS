import UIKit

/// 리본 — 위에 13탭, 아래에 선택된 탭의 기능키.
public final class RibbonBarView: UIView {
    public var onAction: ((RibbonActionItem) -> Void)?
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
        tabStack.spacing = 12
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
        actionStack.spacing = 14
        actionStack.alignment = .center
        actionStack.translatesAutoresizingMaskIntoConstraints = false
        actionScroll.addSubview(actionStack)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 184),
            tabScroll.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            tabScroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            tabScroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),
            tabScroll.heightAnchor.constraint(equalToConstant: 48),
            tabStack.topAnchor.constraint(equalTo: tabScroll.topAnchor),
            tabStack.bottomAnchor.constraint(equalTo: tabScroll.bottomAnchor),
            tabStack.leadingAnchor.constraint(equalTo: tabScroll.leadingAnchor),
            tabStack.trailingAnchor.constraint(equalTo: tabScroll.trailingAnchor),
            tabStack.heightAnchor.constraint(equalTo: tabScroll.heightAnchor),
            divider.topAnchor.constraint(equalTo: tabScroll.bottomAnchor, constant: 6),
            divider.leadingAnchor.constraint(equalTo: leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: trailingAnchor),
            divider.heightAnchor.constraint(equalToConstant: 1),
            actionScroll.topAnchor.constraint(equalTo: divider.bottomAnchor, constant: 6),
            actionScroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            actionScroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),
            actionScroll.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            actionStack.topAnchor.constraint(equalTo: actionScroll.topAnchor),
            actionStack.bottomAnchor.constraint(equalTo: actionScroll.bottomAnchor),
            actionStack.leadingAnchor.constraint(equalTo: actionScroll.leadingAnchor),
            actionStack.trailingAnchor.constraint(equalTo: actionScroll.trailingAnchor),
            actionStack.heightAnchor.constraint(equalTo: actionScroll.heightAnchor)
        ])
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

    @objc private func tabTapped(_ sender: RibbonTabButton) { select(sender.tab) }

    @objc private func actionTapped(_ sender: RibbonActionButton) { onAction?(sender.item) }
}

final class RibbonTabButton: UIButton {
    let tab: RibbonTab
    var isTabSelected = false { didSet { restyle() } }

    init(tab: RibbonTab) {
        self.tab = tab
        super.init(frame: .zero)
        setTitle(tab.title, for: .normal)
        titleLabel?.font = .systemFont(ofSize: 22, weight: .bold)
        configuration = {
            var config = UIButton.Configuration.plain()
            config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 18, bottom: 6, trailing: 18)
            return config
        }()
        layer.cornerRadius = 10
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
