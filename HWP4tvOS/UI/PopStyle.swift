import UIKit

/// 작은 창의 색과 글꼴. PopMenu.swift 는 docx4tvOS·xlsx4tvOS·pptx4tvOS 와 같은 파일이고, 앱마다 다른 것은 여기에만 둔다.
enum PopStyle {
    static var shell: UIColor { HomeStyle.shell }
    static var text: UIColor { HomeStyle.text }
    static var dim: UIColor { HomeStyle.dim }
    static var ink: UIColor { HomeStyle.ink }
    static var accent: UIColor { HomeStyle.accent }
    static var radius: CGFloat { HomeStyle.radius }
    /// 한자 변환이 있는 앱인가(키보드 맞추기에 한자 키를 보인다).
    static let hasHanja = true
    static func font(_ s: CGFloat, _ w: UIFont.Weight) -> UIFont { .systemFont(ofSize: s, weight: w) }
}

extension FocusDriver {
    /// 이 화면 위에 떠 있는 것 가운데 맨 위(그 위에 새 창을 띄운다). 닫히는 중인 창은 세지 않는다.
    func presenter(for vc: UIViewController) -> UIViewController {
        var v = vc
        while let p = v.presentedViewController, !p.isBeingDismissed { v = p }
        return v
    }
}

/// 시스템 알림창은 애플TV 에서 화면 전체를 덮는다. 같은 제목·단추·입력 칸으로 작은 창을 만들어 대신 띄운다.
/// 부르는 쪽은 그대로 UIAlertController 를 만들어 present 하면 된다.
enum SmallWindow {
    /// 시스템 입력 창(리모컨으로 글자를 고를 때)은 원래 알림창으로 띄운다.
    private static var asIs = false

    static func swap(_ vc: UIViewController, from host: UIViewController) -> UIViewController {
        guard let a = vc as? UIAlertController, !asIs else { return vc }
        let place = PopPlace.now(for: host)
        if !(a.textFields ?? []).isEmpty { return AskBox(a, place: place) { [weak host] in host.map { plain(a, on: $0) } } }
        let cancel = a.actions.first { $0.style == .cancel }
        let items = a.actions.filter { $0 !== cancel }.map { x in MenuItem(x.title ?? "", enabled: x.isEnabled) { FocusDriver.run(x); _ = a } }
        let m = PopMenu(a.title ?? "", a.message, items, cancel: a.preferredStyle == .actionSheet ? nil : cancel?.title, place: place)
        m.onCancel = { cancel.map(FocusDriver.run); _ = a }
        return m
    }
    /// 알림창을 바꾸지 않고 그대로 띄운다.
    static func plain(_ a: UIAlertController, on host: UIViewController) {
        asIs = true
        FocusDriver.shared.presenter(for: host).present(a, animated: true)
        asIs = false
    }
}
