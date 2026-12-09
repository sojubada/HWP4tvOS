import UIKit

/// 전경을 어떻게 그릴지. 2단계 끝 200회 측정으로 고른다(설계 3.1절).
public enum ForegroundRenderMode: String, CaseIterable {
    /// 2안(기본값) — 엔진에 영역만 다시 그려 달라고 한다. 조판 결과가 100% 같다.
    case engineRenderRegion = "mode2_render_region"
    /// 1안 — Swift 가 직접 그린다. 왕복이 없지만 조판기가 둘이 된다.
    case directCoreGraphics = "mode1_direct_cg"
    /// 3안 — 둘 다 100ms 를 넘을 때. 줄 나눔을 0.3초 디바운스한다.
    case debouncedFallback = "mode3_debounce_fallback"
}

/// 전경 겹 — 편집 중인 문단·셀·개체 하나만 덮어 그린다.
public final class LiveEditLayerView: UIView {
    private let patchView = UIImageView()
    private var directText: String?
    private var directFont: UIFont = .systemFont(ofSize: 22)
    private var directRect: CGRect = .zero
    public var mode: ForegroundRenderMode = .engineRenderRegion

    public override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        patchView.contentMode = .scaleToFill
        patchView.isHidden = true
        addSubview(patchView)
    }

    public required init?(coder: NSCoder) {
        fatalError("init(coder:) 는 쓰지 않습니다")
    }

    /// 2안 — `renderRegion` 결과를 그 경계 사각형에만 붙인다.
    public func applyRegionPatch(image: UIImage, viewRect: CGRect) {
        directText = nil
        patchView.image = image
        patchView.frame = viewRect
        patchView.isHidden = false
        setNeedsDisplay()
    }

    /// 1안 — 경계 사각형을 지운 뒤 글자를 올린다.
    public func applyDirectDraw(text: String, viewRect: CGRect, fontSizePt: CGFloat) {
        patchView.isHidden = true
        directText = text
        directRect = viewRect
        directFont = .systemFont(ofSize: max(10, fontSizePt))
        setNeedsDisplay()
    }

    public func clear() {
        patchView.image = nil
        patchView.isHidden = true
        directText = nil
        setNeedsDisplay()
    }

    public override func draw(_ rect: CGRect) {
        guard mode == .directCoreGraphics, let text = directText, !directRect.isEmpty,
              let context = UIGraphicsGetCurrentContext() else { return }
        context.setFillColor(UIColor.white.cgColor)
        context.fill(directRect)
        (text as NSString).draw(in: directRect, withAttributes: [
            .font: directFont,
            .foregroundColor: UIColor.black
        ])
    }
}

/// 장식 겹 — 캐럿과 선택 음영. 0.1ms 목표이므로 여기서 엔진을 부르지 않는다.
public final class DecorationOverlayView: UIView {
    private let caret = UIView()
    private var selectionRects: [CGRect] = []
    private var blinkTimer: Timer?
    private var caretVisible = false

    private let selectionColor = UIColor(red: 0x2F/255, green: 0x6F/255, blue: 0xED/255, alpha: 0.28)
    private let caretColor = UIColor(red: 0x2F/255, green: 0x6F/255, blue: 0xED/255, alpha: 1)

    public override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        caret.backgroundColor = caretColor
        caret.layer.cornerRadius = 1
        caret.isHidden = true
        addSubview(caret)
    }

    public required init?(coder: NSCoder) {
        fatalError("init(coder:) 는 쓰지 않습니다")
    }

    deinit { blinkTimer?.invalidate() }

    public override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil { stopBlinking() }
    }

    /// 캐럿 사각형. nil 은 **"사각형 없음"**이고 0 사각형이 아니다(계약서 3절).
    public func updateCaret(viewRect: CGRect?) {
        guard let rect = viewRect else {
            caretVisible = false
            caret.isHidden = true
            stopBlinking()
            return
        }
        caret.frame = rect
        caret.alpha = 1
        caret.isHidden = false
        caretVisible = true
        startBlinking()
    }

    public func updateSelection(viewRects: [CGRect]) {
        selectionRects = viewRects
        if !viewRects.isEmpty {
            caret.isHidden = true
            stopBlinking()
        } else if caretVisible {
            caret.isHidden = false
            startBlinking()
        }
        setNeedsDisplay()
    }

    public func clearAll() {
        selectionRects = []
        updateCaret(viewRect: nil)
        setNeedsDisplay()
    }

    public override func draw(_ rect: CGRect) {
        guard !selectionRects.isEmpty,
              let context = UIGraphicsGetCurrentContext() else { return }
        context.setFillColor(selectionColor.cgColor)
        for selectionRect in selectionRects { context.fill(selectionRect) }
    }

    private func startBlinking() {
        stopBlinking()
        let timer = Timer(timeInterval: 0.53, repeats: true) { [weak self] _ in
            guard let self, !self.caret.isHidden else { return }
            self.caret.alpha = self.caret.alpha > 0.5 ? 0 : 1
        }
        RunLoop.main.add(timer, forMode: .common)
        blinkTimer = timer
    }

    private func stopBlinking() {
        blinkTimer?.invalidate()
        blinkTimer = nil
    }
}
