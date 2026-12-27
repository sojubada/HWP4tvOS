import UIKit

/// 한컴 한/글 단축키(2026-12-22 적용). 출처: 한컴 "한/글 단축키 일람" 도움말.
/// 처리는 DocumentViewerViewController.handleKey/handleEditKey 가 하고, 이 표는 F1 도움말 화면이 그대로 보여 준다.
/// **키를 더하거나 바꾸면 둘을 같이 고친다.** Ctrl 자리에 ⌘ 을 눌러도 된다(키보드 설정을 따른다).
enum HancomShortcuts {
    static let groups: [(title: String, items: [(key: String, name: String)])] = [
        ("파일·화면", [
            ("Alt+S · Ctrl+S", "저장(사본)"), ("Alt+V · Ctrl+Shift+S", "다른 이름으로·덮어쓰기"), ("Alt+O · Alt+F3", "다른 문서 열기"),
            ("Alt+X · Ctrl+F4", "문서 닫기"), ("Alt+P · Ctrl+P", "인쇄(AirPrint)"), ("Ctrl+Shift+P", "PDF·글로 내보내기"), ("Ctrl+Q, I / D", "문서 정보"),
            ("Ctrl+G, P / W", "쪽 맞춤 / 폭 맞춤"), ("Ctrl+G, Q / L", "100% / 쪽 테두리"), ("Ctrl+8", "읽기 폭 맞춤"),
            ("Ctrl+= / Ctrl+-", "확대 / 축소"), ("Alt+N", "새 문서"), ("Ctrl+O", "여러 문서 열기·전환"), ("Ctrl+Alt+] / [", "다음 / 앞 문서"), ("Ctrl+1", "작업 창"),
            ("Ctrl+Shift+8", "조판 부호"), ("F10", "리본 메뉴"), ("F1", "이 도움말"), ("Esc", "한 단계 물러나기"),
            ("리모컨 쓸기", "포인터 (누르기 · 길게=메뉴 · 누른 채 쓸기=끌기)"),
        ]),
        ("이동", [
            ("Ctrl+← / →", "낱말"), ("Ctrl+↑ / ↓", "문단"), ("Home / End", "줄 처음 / 끝"),
            ("Alt+Home / End", "문단 처음 / 끝"), ("(Alt+)PgUp / PgDn", "앞 쪽 / 다음 쪽"),
            ("Ctrl+PgUp / PgDn", "문서 처음 / 끝"), ("Alt+G", "쪽 찾아가기"),
        ]),
        ("블록·편집", [
            ("Shift+이동키", "블록 늘리기"), ("F3", "블록 시작(두 번 낱말, 세 번 문단, 네 번 전체)"), ("Ctrl+A", "모두 선택"),
            ("Ctrl+Z / Ctrl+Shift+Z", "되돌리기 / 다시 실행"), ("Ctrl+X · Shift+Del", "오려두기"),
            ("Ctrl+C · Ctrl+Ins", "복사"), ("Ctrl+V · Shift+Ins", "붙이기"), ("Ctrl+E", "지우기"),
            ("Ctrl+Backspace", "앞 낱말 지우기"), ("Ctrl+T · Ctrl+Del", "뒤 낱말 지우기"),
            ("Ctrl+Y", "한 줄 지우기"), ("Alt+Y", "줄 뒤 지우기"), ("Alt+Backspace", "줄 지우기 (Shift=문단)"), ("F9", "한자 변환"), ("Alt+I", "상용구"), ("F4 / Shift+F4", "찾은 곳 다음 / 앞"), ("Alt+C", "모양 복사 / 블록이면 붙이기(글자·문단 고르기)"),
            ("Ctrl+F · F2 · Ctrl+Q, F", "찾기"), ("Ctrl+H · Ctrl+F2 · Ctrl+Q, A", "찾아 바꾸기"), ("Ctrl+L", "다시 찾기"), ("Ctrl+Q, L", "거꾸로 찾기"),
        ]),
        ("글자", [
            ("Alt+L", "글자 모양"), ("Ctrl+B / I / U · Alt+Shift+B / I / U", "굵게 / 기울임 / 밑줄"), ("Ctrl+] / [", "크게 / 작게"),
            ("Alt+Shift+E / R", "크게 / 작게"), ("Alt+Shift+W / N", "자간 +1% / −1%"),
            ("Alt+Shift+P / S", "위 첨자 / 아래 첨자"), ("Alt+Shift+F", "글꼴"),
            ("Ctrl+M, R·B·G·K…", "글자 색(빨강·파랑·초록·검정)"), ("한/영 · Shift+Space", "한글 / 영문"),
            ("Ctrl+F10", "문자표"), ("Ctrl+\\", "글자 모양 지우기"),
        ]),
        ("문단·쪽", [
            ("Alt+T", "문단 모양"), ("Ctrl+Shift+M/L/C/R/T", "양쪽/왼쪽/가운데/오른쪽/배분 정렬"),
            ("Alt+Shift+Z / A · Ctrl+Shift+W / Q", "줄 간격 넓게 / 좁게"), ("Ctrl+Shift+G / E", "왼쪽 여백 늘림 / 줄임"),
            ("Ctrl+Shift+D / F", "오른쪽 여백 늘림 / 줄임"), ("Ctrl+Shift+I / O · Ctrl+F6 / F5", "첫 줄 들여 / 내어쓰기"),
            ("Ctrl+Shift+Ins · Ctrl+K, N", "문단 번호"), ("Ctrl+Shift+Del", "글머리표"),
            ("Ctrl+Enter · Ctrl+J", "쪽 나누기"), ("Shift+Enter", "강제 줄 나눔"), ("Ctrl+K, E", "누름틀"),
            ("F6 · Alt+1~9", "스타일 · 지정한 스타일"), ("F7", "용지·여백"), ("Ctrl+Shift+Enter", "단 나누기"), ("Ctrl+N, N / E", "각주 / 미주"), ("Ctrl+N, H", "머리말"),
            ("Ctrl+K, B", "책갈피"), ("Ctrl+K, H · Ctrl+Shift+K", "하이퍼링크"), ("Ctrl+Alt+M", "메모"),
        ]),
        ("표", [
            ("Ctrl+N, T", "표 만들기"), ("Tab / Shift+Tab", "다음 / 앞 칸 (Ctrl+Tab 탭 글자)"), ("Alt+화살표", "이웃 칸"),
            ("F5", "칸 블록(화살표로 늘리기)"), ("F5 → M / S", "칸 합치기 / 나누기"), ("F5 → L / C / A", "테두리 / 배경 / 자동 채우기"), ("F5 → Ctrl+화살표", "칸 크기"), ("F5 → Ctrl+C / V", "칸 복사 / 붙이기"),
            ("Ctrl+Enter", "아래에 줄 추가"), ("Ctrl+Backspace", "줄 지우기"),
            ("Alt+Ins / Alt+Del", "줄·칸 추가 / 지우기"),
        ]),
        ("개체", [
            ("Ctrl+N, I / B / M", "그림 / 글상자 / 수식"), ("F11 / Shift+F11", "다음 / 앞 개체 고르기"), ("방향키", "1mm 옮기기 (Ctrl+Shift = 0.2mm)"), ("Shift+방향키", "크기"),
            ("Enter / Alt+Enter", "편집 / 속성"), ("Shift+클릭", "여럿 고르기"), ("Ctrl+G / Ctrl+Shift+G", "묶기 / 풀기"), ("Ctrl+D", "복제"), ("Del / Esc", "지우기 / 풀기"),
        ]),
    ]
}

/// F1 — 단축키 도움말. Esc·Menu 로 닫는다.
final class ShortcutHelpViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 0.08, green: 0.08, blue: 0.10, alpha: 1)
        let title = UILabel()
        title.text = "단축키 — 한컴 한/글과 같게 (Esc=닫기)"
        title.font = .systemFont(ofSize: 34, weight: .bold)
        title.textColor = .white
        let columns = UIStackView()
        columns.axis = .horizontal
        columns.alignment = .top
        columns.distribution = .fillEqually
        columns.spacing = 36
        for pair in [[0, 1], [2], [3, 5], [4]] {
            let column = UIStackView()
            column.axis = .vertical
            column.spacing = 18
            for index in pair {
                let group = HancomShortcuts.groups[index]
                let text = NSMutableAttributedString(string: group.title + "\n", attributes: [
                    .font: UIFont.systemFont(ofSize: 24, weight: .bold), .foregroundColor: UIColor.systemYellow])
                for item in group.items {
                    text.append(NSAttributedString(string: item.key, attributes: [
                        .font: UIFont.systemFont(ofSize: 19, weight: .semibold), .foregroundColor: UIColor.white]))
                    text.append(NSAttributedString(string: "  \(item.name)\n", attributes: [
                        .font: UIFont.systemFont(ofSize: 19), .foregroundColor: UIColor(white: 0.75, alpha: 1)]))
                }
                let label = UILabel()
                label.numberOfLines = 0
                label.attributedText = text
                column.addArrangedSubview(label)
            }
            columns.addArrangedSubview(column)
        }
        let stack = UIStackView(arrangedSubviews: [title, columns])
        stack.axis = .vertical
        stack.spacing = 22
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 44),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 70),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -70),
        ])
        DiagLog.info(.ui, "screen enter", detail: "screen=shortcuts groups=\(HancomShortcuts.groups.count)")
    }
}
