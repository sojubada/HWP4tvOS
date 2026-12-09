import UIKit
import GameController

/// raw 입력을 받는 틀. 편집 모드에서만 controllerUserInteraction = false 로 바꿘다.
///
/// 리모컨 누름이 .sheet 밖으로 새는 문제가 있으므로(Argo 에서 확인) 편집 화면은
/// present(.fullScreen) 으로 직접 띄우고, 호스트는 처리되지 않은 누름을 위로 보내지 않는다.
class GCEventHostViewController: GCEventViewController {

    private(set) var rawMode = false

    /// 편집 모드로 들어갈 때 true. 나올 때 false 로 되돌려 UIKit 포커스를 되살린다.
    func setRawInput(_ on: Bool) {
        guard rawMode != on else { return }
        rawMode = on
        controllerUserInteractionEnabled = !on
        DiagLog.info(.input, "raw mode", detail: "on=\(on ? 1 : 0) path=\(KeyRouter.shared.activePath)")
    }

    // MARK: 경로 2 — UIPress

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var handled = false
        for p in presses where KeyRouter.shared.handleUIPress(p, phase: .began) { handled = true }
        if !handled { super.pressesBegan(presses, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var handled = false
        for p in presses where KeyRouter.shared.handleUIPress(p, phase: .ended) { handled = true }
        if !handled { super.pressesEnded(presses, with: event) }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        super.pressesCancelled(presses, with: event)
    }
}
