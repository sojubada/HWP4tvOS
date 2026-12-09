import UIKit

public enum PageFitMode: Equatable {
    case fitPage
    case fitWidth
    case customScale(CGFloat)
}

/// 쪽 보기 화면(배경 겹).
///
/// 캐럿·선택·전경 겹이 정확히 얹히도록 **문서(pt) ↔ 화면 좌표 변환**을 여기서 제공한다.
/// 캐럿 사각형과 선택 사각형은 **엔진이 서로 다른 모양으로** 준다(계약서 3절) —
/// 캐럿은 `{page,x,y,height}`, 선택은 `{page,bounds{x,y,width,height}}` 다.
/// 그래서 변환 함수도 둘이다. 하나로 합치면 선택 음영이 엉뚱한 자리에 깔린다.
public final class PageCanvasView: UIView {
    private let scrollContainer = UIScrollView()
    private let pageContainer = UIView()
    private let pageImageView = UIImageView()
    private let nightOverlay = UIView()
    private let errorLabel = UILabel()
    private let spinner = UIActivityIndicatorView(style: .large)

    public private(set) var currentPage: RenderedPage?
    public private(set) var fitMode: PageFitMode = .fitPage
    public private(set) var isNightMode = false      // VW-06 기본 끄기
    public private(set) var showPageOutline = true   // VW-05

    /// 쪽이 실제로 그려진 사각형(self 좌표계). 좌표 변환의 기준이다.
    public var renderedPageRect: CGRect {
        pageContainer.convert(pageImageView.frame, to: self)
    }

    public override init(frame: CGRect) {
        super.init(frame: frame)
        setUp()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        setUp()
    }

    private func setUp() {
        backgroundColor = UIColor(red: 0.08, green: 0.08, blue: 0.10, alpha: 1)

        scrollContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollContainer)
        scrollContainer.addSubview(pageContainer)

        pageImageView.contentMode = .scaleAspectFit
        pageImageView.backgroundColor = .white
        pageContainer.addSubview(pageImageView)

        nightOverlay.backgroundColor = UIColor(white: 0, alpha: 0.28)
        nightOverlay.isHidden = true
        nightOverlay.isUserInteractionEnabled = false
        pageContainer.addSubview(nightOverlay)

        errorLabel.textColor = UIColor(red: 1, green: 0.36, blue: 0.36, alpha: 1)
        errorLabel.font = .systemFont(ofSize: 28, weight: .semibold)
        errorLabel.textAlignment = .center
        errorLabel.numberOfLines = 0
        errorLabel.isHidden = true
        errorLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(errorLabel)

        spinner.color = .white
        spinner.hidesWhenStopped = true
        spinner.translatesAutoresizingMaskIntoConstraints = false
        addSubview(spinner)

        NSLayoutConstraint.activate([
            scrollContainer.topAnchor.constraint(equalTo: topAnchor),
            scrollContainer.bottomAnchor.constraint(equalTo: bottomAnchor),
            scrollContainer.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollContainer.trailingAnchor.constraint(equalTo: trailingAnchor),
            errorLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            errorLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            errorLabel.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 60),
            errorLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -60),
            spinner.centerXAnchor.constraint(equalTo: centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        applyOutlineStyle()
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        relayout()
    }

    // MARK: - 보여 주기

    public func showLoading() {
        errorLabel.isHidden = true
        spinner.startAnimating()
    }

    public func show(_ page: RenderedPage) {
        spinner.stopAnimating()
        errorLabel.isHidden = true
        currentPage = page
        pageImageView.image = page.image
        relayout()
    }

    public func showError(_ message: String) {
        spinner.stopAnimating()
        pageImageView.image = nil
        errorLabel.text = "쪽을 그릴 수 없음\n\(message)"
        errorLabel.isHidden = false
    }

    // MARK: - 보기 조작

    public func setFitMode(_ mode: PageFitMode) {
        fitMode = mode
        relayout()
    }

    public func stepZoom(delta: CGFloat) {
        let next = min(max(effectiveScale() + delta, 0.25), 4.0)
        fitMode = .customScale(next)
        relayout()
    }

    public func setNightMode(_ enabled: Bool) {
        isNightMode = enabled
        nightOverlay.isHidden = !enabled
        backgroundColor = enabled
            ? UIColor(red: 0.04, green: 0.04, blue: 0.05, alpha: 1)
            : UIColor(red: 0.08, green: 0.08, blue: 0.10, alpha: 1)
    }

    public func setPageOutline(_ enabled: Bool) {
        showPageOutline = enabled
        applyOutlineStyle()
    }

    public func scrollBy(dx: CGFloat, dy: CGFloat) {
        let maxX = max(0, scrollContainer.contentSize.width - scrollContainer.bounds.width)
        let maxY = max(0, scrollContainer.contentSize.height - scrollContainer.bounds.height)
        let x = min(max(0, scrollContainer.contentOffset.x + dx), maxX)
        let y = min(max(0, scrollContainer.contentOffset.y + dy), maxY)
        scrollContainer.setContentOffset(CGPoint(x: x, y: y), animated: false)
    }

    // MARK: - 좌표 변환

    /// 화면 좌표 → 문서(pt) 좌표. 쪽 밖으로 나가지 않게 가둔다(설계 8.4절).
    public func documentPoint(from viewPoint: CGPoint) -> CGPoint? {
        guard let page = currentPage else { return nil }
        let rect = renderedPageRect
        guard rect.width > 0, rect.height > 0 else { return nil }
        let x = min(max(viewPoint.x, rect.minX), rect.maxX)
        let y = min(max(viewPoint.y, rect.minY), rect.maxY)
        return CGPoint(x: (x - rect.minX) / rect.width * page.pageSizePt.width,
                       y: (y - rect.minY) / rect.height * page.pageSizePt.height)
    }

    /// 캐럿 사각형 → 화면 사각형. 너비는 엔진이 주지 않으므로 화면이 정한다.
    public func viewRect(forCaret caret: RhwpCaretRect, caretWidth: CGFloat = 3) -> CGRect? {
        guard let scale = documentScale() else { return nil }
        let rect = renderedPageRect
        return CGRect(x: rect.minX + CGFloat(caret.x) * scale.x,
                      y: rect.minY + CGFloat(caret.y) * scale.y,
                      width: caretWidth,
                      height: max(CGFloat(caret.height) * scale.y, 14))
    }

    /// 선택 사각형 → 화면 사각형. 엔진은 `bounds` 안에 x·y·width·height 를 담아 준다.
    public func viewRect(forSelection selection: RhwpSelectionRect) -> CGRect? {
        guard let scale = documentScale() else { return nil }
        let rect = renderedPageRect
        let bounds = selection.bounds
        return CGRect(x: rect.minX + CGFloat(bounds.x) * scale.x,
                      y: rect.minY + CGFloat(bounds.y) * scale.y,
                      width: max(CGFloat(bounds.width) * scale.x, 2),
                      height: max(CGFloat(bounds.height) * scale.y, 4))
    }

    private func documentScale() -> (x: CGFloat, y: CGFloat)? {
        guard let page = currentPage,
              page.pageSizePt.width > 0, page.pageSizePt.height > 0 else { return nil }
        let rect = renderedPageRect
        guard rect.width > 0, rect.height > 0 else { return nil }
        return (rect.width / page.pageSizePt.width, rect.height / page.pageSizePt.height)
    }

    // MARK: - 배치

    private func effectiveScale() -> CGFloat {
        guard let size = currentPage?.pageSizePt, size.width > 0, size.height > 0 else { return 1 }
        let availableWidth = max(1, bounds.width - 80)
        let availableHeight = max(1, bounds.height - 80)
        switch fitMode {
        case .fitPage:            return min(availableWidth / size.width, availableHeight / size.height)
        case .fitWidth:           return availableWidth / size.width
        case .customScale(let s): return s
        }
    }

    private func relayout() {
        guard let size = currentPage?.pageSizePt, size.width > 0, size.height > 0 else { return }
        let scale = effectiveScale()
        let drawWidth = size.width * scale
        let drawHeight = size.height * scale
        let margin: CGFloat = 40

        let contentWidth = max(bounds.width, drawWidth + margin * 2)
        let contentHeight = max(bounds.height, drawHeight + margin * 2)
        scrollContainer.contentSize = CGSize(width: contentWidth, height: contentHeight)

        pageContainer.frame = CGRect(x: (contentWidth - drawWidth) / 2,
                                     y: (contentHeight - drawHeight) / 2,
                                     width: drawWidth, height: drawHeight)
        pageImageView.frame = pageContainer.bounds
        nightOverlay.frame = pageContainer.bounds
    }

    private func applyOutlineStyle() {
        pageImageView.layer.borderWidth = showPageOutline ? 1.5 : 0
        pageImageView.layer.borderColor = UIColor(white: 0.35, alpha: 1).cgColor
        pageContainer.layer.shadowColor = UIColor.black.cgColor
        pageContainer.layer.shadowOpacity = showPageOutline ? 0.45 : 0
        pageContainer.layer.shadowRadius = 14
        pageContainer.layer.shadowOffset = CGSize(width: 0, height: 6)
    }
}
