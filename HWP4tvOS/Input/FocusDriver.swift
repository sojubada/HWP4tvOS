import ObjectiveC.runtime
import UIKit

/// 포커스 엔진을 **마우스·키보드로** 움직이는 창구.
///
/// tvOS 에는 포인터 히트테스트가 없고, 포커스를 방향으로 옮기는 공개 API 도 없다. 그래서
///  - 맨 위 화면(컨트롤러)에서 포커스 가능한 뷰를 모으고,
///  - 원하는 뷰를 `preferredFocusEnvironments` 로 돌려주게 한 뒤 `setNeedsFocusUpdate` 를 부른다
///    (문서화된 포커스 요청 방법. 그 컨트롤러 클래스에만 작은 재정의를 한 번 건다),
///  - 실행은 포커스된 것을 직접 부른다(UIControl 액션, 표·컬렉션 셀 선택, 알림창 동작 handler).
///
/// 이식 원본: sojubada/TV-safari `BrowserMouseModalNavigator.m`(실기기 1.4.2 확인).
/// 원본은 마우스만 다뤘다. 여기서는 같은 장치를 **키보드 방향키·Return·Esc** 에도 쓴다 —
/// 애플TV 는 블루투스 키보드의 방향키로 포커스를 옮겨 주지 않기 때문이다(2026-12-10 실기기).
final class FocusDriver {
    static let shared = FocusDriver()

    enum Direction { case up, down, left, right }

    /// 포커스 요청 중이면 true. `shouldUpdateFocus` 로 포커스를 막아 둔 화면(문서 보기)이
    /// 마우스·키보드의 요청만은 통과시키려고 본다.
    private(set) var isRequesting = false

    private var installed: Set<String> = []
    private var requests = 0
    private var misses = 0
    private var loggedFirst = false

    private init() {}

    // MARK: 맨 위 화면

    var keyWindow: UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first { $0.isKeyWindow }
            ?? UIApplication.shared.windows.first { $0.isKeyWindow }
    }

    /// 지금 입력을 받아야 할 컨트롤러. 띄운 화면을 끝까지 따라가고, 내비게이션이면 맨 위 화면.
    /// 띄우는 중·닫는 중인 화면은 건너뛴다(그동안 입력은 버린다 — 지침 §7.7).
    var topController: UIViewController? {
        guard var vc = keyWindow?.rootViewController else { return nil }
        while let p = vc.presentedViewController, !p.isBeingDismissed { vc = p }
        if let nav = vc as? UINavigationController, let top = nav.topViewController { vc = top }
        return vc
    }

    var isTransitioning: Bool {
        guard let vc = topController else { return true }
        return vc.isBeingPresented || vc.isBeingDismissed
            || (vc.navigationController?.transitionCoordinator != nil)
    }

    var focusedView: UIView? { UIScreen.main.focusedItem as? UIView }

    // MARK: 포커스 가능한 뷰

    func focusableViews(in controller: UIViewController) -> [UIView] {
        var result: [UIView] = []
        collect(controller.view, into: &result)
        return result.filter(isShown)
    }

    private func collect(_ view: UIView, into result: inout [UIView]) {
        if view.isHidden || view.alpha < 0.01 { return }
        if view.canBecomeFocused { result.append(view) }
        for sub in view.subviews { collect(sub, into: &result) }
    }

    private func isShown(_ view: UIView) -> Bool {
        var v: UIView? = view
        while let cur = v {
            if cur.isHidden || cur.alpha < 0.01 { return false }
            v = cur.superview
        }
        return view.window != nil
    }

    /// 창 좌표로 본 "실제로 보이는" 사각형 — 잘라 내는 조상(스크롤 뷰 등)의 영역과 겹친 부분만.
    /// 스크롤로 밀려 잘린 단추가 다른 자리에서 클릭되지 않게 한다.
    func visibleFrame(of view: UIView, in window: UIWindow) -> CGRect {
        var rect = view.convert(view.bounds, to: window)
        var cur = view.superview
        while let s = cur, s !== window {
            if s.clipsToBounds { rect = rect.intersection(s.convert(s.bounds, to: window)) }
            if rect.isNull || rect.isEmpty { return .null }
            cur = s.superview
        }
        return rect.intersection(window.bounds)
    }

    /// 창 좌표 point 아래에서 가장 작은 포커스 가능 뷰.
    func focusableView(at windowPoint: CGPoint, in controller: UIViewController) -> UIView? {
        guard let window = controller.view.window else { return nil }
        var best: UIView?
        var bestArea = CGFloat.greatestFiniteMagnitude
        for v in focusableViews(in: controller) {
            let f = visibleFrame(of: v, in: window)
            guard !f.isNull, f.contains(windowPoint) else { continue }
            let area = f.width * f.height
            if area < bestArea { best = v; bestArea = area }
        }
        return best
    }

    // MARK: 포커스 요청

    @discardableResult
    func requestFocus(on target: UIView, in controller: UIViewController) -> Bool {
        installOverride(type(of: controller))
        requests += 1
        objc_setAssociatedObject(controller, focusTargetKey, target, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        isRequesting = true
        controller.setNeedsFocusUpdate()
        controller.updateFocusIfNeeded()
        isRequesting = false
        objc_setAssociatedObject(controller, focusTargetKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)

        let moved = focusedView === target || (focusedView?.isDescendant(of: target) ?? false)
        if !moved { misses += 1 }
        if !loggedFirst || !moved {
            // 첫 결과는 재정의가 먹는지 알려 주고, 실패는 늘 한 줄 값어치가 있다.
            loggedFirst = true
            let parts = ["target=\(type(of: target))", "in=\(type(of: controller))",
                         "focused=\(focusedView.map { "\(type(of: $0))" } ?? "-")",
                         "requests=\(requests)", "misses=\(misses)"]
            if moved {
                DiagLog.info(.input, "focus moved", detail: parts.joined(separator: " "))
            } else {
                DiagLog.warn(.input, "focus not moved", detail: parts.joined(separator: " "))
            }
        }
        return moved
    }

    /// 확실히 옮긴다. 리모컨 누름을 처리하는 도중이나 알림창이 막 닫힌 뒤에는 포커스 엔진이 요청을 흘려버린다
    /// (2026-12-23 시뮬레이터: 재생/멈춤으로 도구 막대에 가면 포커스가 문서에 남음). 다음 차례로 미루고, 옮겨질 때까지 몇 번 더 청한다.
    func settle(on target: @escaping () -> UIView?, in controller: UIViewController, tries: Int = 6) {
        DispatchQueue.main.asyncAfter(deadline: .now() + (tries == 6 ? 0 : 0.12)) { [weak controller] in
            guard let controller else { return }
            // 메뉴에서 고른 직후에는 그 창이 아직 닫히는 중이다. 포기하지 말고 닫힌 뒤에 옮긴다.
            if controller.presentedViewController != nil { if tries > 1 { self.settle(on: target, in: controller, tries: tries - 1) }; return }
            guard let v = target() else { return }
            if self.focusedView === v || (self.focusedView?.isDescendant(of: v) ?? false) { return }
            // 지금 포커스를 품지 않은 뷰로 바로 청하면(requestFocusUpdate(to:)) 엔진이 거절한다
            // (2026-12-24: 메모 카드 → 입력 칸·옆 카드가 옮겨지지 않음). 컨트롤러를 거쳐 청한다.
            if self.requestFocus(on: v, in: controller) { return }
            if tries > 1 { self.settle(on: target, in: controller, tries: tries - 1) }
            else { DiagLog.warn(.input, "focus not settled", detail: "target=\(type(of: v)) focused=\(self.focusedView.map { "\(type(of: $0))" } ?? "-") tries=6") }
        }
    }

    /// 그 컨트롤러 클래스에 "요청한 뷰가 있으면 그것을, 없으면 원래대로" 를 돌려주는 재정의를 건다.
    /// 클래스마다 한 번. 물려받은 메서드면 그 클래스에 **추가**하고(부모는 그대로), 자기 것이면 바꾼다.
    private func installOverride(_ cls: AnyClass) {
        let name = NSStringFromClass(cls)
        guard !installed.contains(name) else { return }
        installed.insert(name)

        let sel = NSSelectorFromString("preferredFocusEnvironments")
        guard let method = class_getInstanceMethod(cls, sel) else { return }
        typealias Original = @convention(c) (AnyObject, Selector) -> NSArray
        let original = unsafeBitCast(method_getImplementation(method), to: Original.self)
        let key = focusTargetKey
        let block: @convention(block) (AnyObject) -> NSArray = { receiver in
            if let target = objc_getAssociatedObject(receiver, key) {
                return [target] as NSArray
            }
            return original(receiver, sel)
        }
        let imp = imp_implementationWithBlock(block)
        if !class_addMethod(cls, sel, imp, method_getTypeEncoding(method)) {
            method_setImplementation(method, imp)
        }
    }

    // MARK: 키보드 — 방향으로 다음 포커스

    /// 현재 포커스에서 그 방향으로 가장 가까운 포커스 가능 뷰로 옮긴다.
    /// 점수 = 진행 방향 거리 + 옆 방향 어긋남 × 2(같은 줄·같은 칸을 먼저 고른다).
    @discardableResult
    func moveFocus(_ direction: Direction) -> Bool {
        guard let controller = topController, let window = controller.view.window else { return false }
        let views = focusableViews(in: controller)
        guard !views.isEmpty else { return false }
        guard let current = focusedView, current.window === window else {
            return requestFocus(on: views[0], in: controller)
        }
        let cur = current.convert(current.bounds, to: window)
        var best: UIView?
        var bestScore = CGFloat.greatestFiniteMagnitude
        for v in views where v !== current && !v.isDescendant(of: current) && !current.isDescendant(of: v) {
            let f = v.convert(v.bounds, to: window)
            let primary: CGFloat, secondary: CGFloat
            switch direction {
            case .right: primary = f.midX - cur.midX; secondary = abs(f.midY - cur.midY)
            case .left:  primary = cur.midX - f.midX; secondary = abs(f.midY - cur.midY)
            case .down:  primary = f.midY - cur.midY; secondary = abs(f.midX - cur.midX)
            case .up:    primary = cur.midY - f.midY; secondary = abs(f.midX - cur.midX)
            }
            guard primary > 1 else { continue }
            let score = primary + secondary * 2
            if score < bestScore { bestScore = score; best = v }
        }
        guard let best else { return false }
        return requestFocus(on: best, in: controller)
    }

    /// Tab: 위→아래, 왼→오른 순서의 다음(⇧ 면 이전).
    @discardableResult
    func moveFocusSequential(forward: Bool) -> Bool {
        guard let controller = topController, let window = controller.view.window else { return false }
        let views = focusableViews(in: controller).sorted { a, b in
            let fa = a.convert(a.bounds, to: window), fb = b.convert(b.bounds, to: window)
            if abs(fa.minY - fb.minY) > 4 { return fa.minY < fb.minY }
            return fa.minX < fb.minX
        }
        guard !views.isEmpty else { return false }
        let idx = views.firstIndex { v in focusedView === v || (focusedView?.isDescendant(of: v) ?? false) }
        let next: Int
        if let idx { next = (idx + (forward ? 1 : views.count - 1)) % views.count } else { next = 0 }
        return requestFocus(on: views[next], in: controller)
    }

    // MARK: 실행 · 취소

    /// 포커스된 것을 실행한다(마우스 왼쪽 클릭·Return·Space).
    @discardableResult
    func activateFocused() -> Bool {
        guard let controller = topController else { return false }
        guard let focused = focusedView else {
            DiagLog.warn(.input, "activate", detail: "nothing focused in=\(type(of: controller))")
            return false
        }
        if focused is UITextField || focused is UITextView {
            DiagLog.info(.input, "activate", detail: "text field → keyboard")
            focused.becomeFirstResponder()
            return true
        }
        if let alert = controller as? UIAlertController {
            var texts: [String] = []
            collectTexts(focused, into: &texts)
            if let action = alert.actions.first(where: { ($0.title ?? "").isEmpty == false && texts.contains($0.title!) }) {
                trigger(action, in: alert)
                return true
            }
            DiagLog.warn(.input, "activate",
                         detail: "no alert action matches texts=\(texts.joined(separator: "|"))")
            return false
        }
        var v: UIView? = focused
        while let cur = v, cur !== controller.view.superview {
            if let control = cur as? UIControl, control.isEnabled {
                // 한 가지 사건만 보낸다. UIButton 은 touchUpInside 를 받으면 primaryActionTriggered 도
                // 스스로 내므로, 둘을 같이 보내면 UIAction 이 두 번 돈다
                // (2026-12-11 로그: activate 한 번에 진단·입력 탐침 화면이 두 번 열림).
                let event: UIControl.Event = control.allControlEvents.contains(.primaryActionTriggered)
                    ? .primaryActionTriggered : .touchUpInside
                DiagLog.info(.input, "activate", detail: "control=\(type(of: control)) event=\(event == .primaryActionTriggered ? "primary" : "touchUp")")
                control.sendActions(for: event)
                return true
            }
            if let cell = cur as? UITableViewCell, let table = cell.enclosing(UITableView.self),
               let ip = table.indexPath(for: cell) {
                DiagLog.info(.input, "activate", detail: "table row=\(ip.section)/\(ip.row)")
                table.delegate?.tableView?(table, didSelectRowAt: ip)
                return true
            }
            if let cell = cur as? UICollectionViewCell, let coll = cell.enclosing(UICollectionView.self),
               let ip = coll.indexPath(for: cell) {
                DiagLog.info(.input, "activate", detail: "collection item=\(ip.section)/\(ip.item)")
                coll.delegate?.collectionView?(coll, didSelectItemAt: ip)
                return true
            }
            v = cur.superview
        }
        DiagLog.warn(.input, "activate", detail: "focused=\(type(of: focused)) has no action in=\(type(of: controller))")
        return false
    }

    /// 취소(마우스 오른쪽·Esc). 알림창이면 취소 동작, 아니면 한 화면 뒤로.
    func cancelOrBack() {
        guard let controller = topController else { return }
        if let alert = controller as? UIAlertController {
            if let cancel = alert.actions.first(where: { $0.style == .cancel }) {
                trigger(cancel, in: alert)
            } else {
                alert.dismiss(animated: true)
            }
            return
        }
        if let nav = controller.navigationController, nav.viewControllers.count > 1 {
            DiagLog.info(.input, "back", detail: "pop from=\(type(of: controller))")
            nav.popViewController(animated: true)
            return
        }
        if controller.presentingViewController != nil {
            DiagLog.info(.input, "back", detail: "dismiss \(type(of: controller))")
            controller.dismiss(animated: true)
        }
    }

    private func trigger(_ action: UIAlertAction, in alert: UIAlertController) {
        DiagLog.info(.input, "alert action", detail: "title=\(action.title ?? "-") enabled=\(action.isEnabled ? 1 : 0)")
        guard action.isEnabled else { return }
        // 창이 닫힌 뒤 부르는 것이 시스템 순서와 같다.
        alert.dismiss(animated: true) { Self.run(action) }
    }

    /// 알림창 단추에 달린 일을 한다. UIKit 이 부르는 바로 그 handler.
    /// 비공개 키라 블록이 아닌 것이 오면 부르지 않는다(부르면 바로 죽는다).
    static func run(_ action: UIAlertAction) {
        guard let h = HWPSafeValueForKey(action, "handler") else { return }
        if let blockClass = NSClassFromString("NSBlock"), !(h as AnyObject).isKind(of: blockClass) {
            DiagLog.warn(.input, "alert action", detail: "handler not a block type=\(type(of: h))")
            return
        }
        typealias Handler = @convention(block) (UIAlertAction) -> Void
        unsafeBitCast(h as AnyObject, to: Handler.self)(action)
    }

    private func collectTexts(_ view: UIView, into texts: inout [String]) {
        if let l = view as? UILabel, let t = l.text, !t.isEmpty { texts.append(t) }
        if let b = view as? UIButton, let t = b.title(for: .normal), !t.isEmpty { texts.append(t) }
        if let a = view.accessibilityLabel, !a.isEmpty { texts.append(a) }
        for s in view.subviews { collectTexts(s, into: &texts) }
    }
}

/// 연결 객체 키. 주소만 쓰인다.
private let focusTargetKey = UnsafeRawPointer(UnsafeMutablePointer<UInt8>.allocate(capacity: 1))

extension UIView {
    func enclosing<T: UIView>(_ type: T.Type) -> T? {
        var v = superview
        while let cur = v {
            if let t = cur as? T { return t }
            v = cur.superview
        }
        return nil
    }
}
