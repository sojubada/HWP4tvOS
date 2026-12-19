import UIKit

/// 목록 줄 — 포커스를 받으면 바탕이 밝아지므로 글자를 어둡게 바꾼다.
/// (흰 글자를 고정해 두면 포커스된 줄의 파일 이름이 흰 바탕에 묻혀 안 보였다 — 2026-12-19 기기 사진.)
final class FocusListCell: UITableViewCell {
    static let titleColor = UIColor.white
    static let detailColor = UIColor(white: 0.72, alpha: 1)

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: .value1, reuseIdentifier: reuseIdentifier)
    }

    required init?(coder: NSCoder) { super.init(coder: coder) }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        coordinator.addCoordinatedAnimations({ self.applyColors() })
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        applyColors()
    }

    func applyColors() {
        textLabel?.textColor = isFocused ? .black : Self.titleColor
        detailTextLabel?.textColor = isFocused ? UIColor(white: 0.25, alpha: 1) : Self.detailColor
    }
}
