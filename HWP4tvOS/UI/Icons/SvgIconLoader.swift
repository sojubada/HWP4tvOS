import UIKit

/// `Resources/icons/<군>/ic.<군>.<이름>.svg` 를 48pt 템플릿 그림으로 바꿔 캐시한다.
///
/// 외부 라이브러리를 쓰지 않는다. 우리 아이콘 212개가 실제로 쓰는 것만 다룬다 —
/// `<path>`(837) · `<circle>`(4) · `<rect>`(2), 경로 명령 `M L m l h v c s a` 와 닫기.
/// **쓰지 않는 원소·명령은 만들지 않았다.** 모르는 것이 나오면 `UI` 로그에 경고를 남긴다.
/// 아이콘은 우리 저장소 안에 있으므로 무엇이 들어오는지 우리가 안다(아이콘 설계서 7절 검수 규칙).
public final class SvgIconLoader {
    public static let shared = SvgIconLoader()

    private let cache = NSCache<NSString, UIImage>()
    private let bundle: Bundle

    public init(bundle: Bundle = .main) {
        self.bundle = bundle
        cache.countLimit = 300
    }

    /// 예: `ic.fl.open` → `icons/fl/ic.fl.open.svg`
    public func image(for iconID: String, pointSize: CGFloat = 48) -> UIImage? {
        let cacheKey = "\(iconID)@\(Int(pointSize))" as NSString
        if let cached = cache.object(forKey: cacheKey) { return cached }

        if let asset = UIImage(named: iconID)?.withRenderingMode(.alwaysTemplate) {
            cache.setObject(asset, forKey: cacheKey)
            return asset
        }

        let parts = iconID.split(separator: ".")
        let group = parts.count >= 2 ? String(parts[1]) : ""
        let url = bundle.url(forResource: iconID, withExtension: "svg", subdirectory: "icons/\(group)")
            ?? bundle.url(forResource: iconID, withExtension: "svg", subdirectory: "Resources/icons/\(group)")
            ?? bundle.url(forResource: iconID, withExtension: "svg")

        guard let url, let data = try? Data(contentsOf: url) else {
            DiagLog.warn(.ui, "아이콘 없음", detail: "id=\(iconID) group=\(group)")
            return nil
        }
        guard let rendered = render(data: data, pointSize: pointSize, iconID: iconID) else {
            return nil
        }
        let templated = rendered.withRenderingMode(.alwaysTemplate)
        cache.setObject(templated, forKey: cacheKey)
        return templated
    }

    // MARK: - 그리기

    private struct Shape {
        let path: CGPath
        let filled: Bool
    }

    private func render(data: Data, pointSize: CGFloat, iconID: String) -> UIImage? {
        let parser = IconSvgParser(data: data, iconID: iconID)
        let shapes = parser.parse()
        guard !shapes.isEmpty else {
            DiagLog.warn(.ui, "아이콘에 그릴 것이 없음", detail: "id=\(iconID)")
            return nil
        }

        let format = UIGraphicsImageRendererFormat()
        format.scale = UIScreen.main.scale
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(
            size: CGSize(width: pointSize, height: pointSize), format: format)

        // 아이콘 격자는 24다. 선 굵기 2도 함께 배율이 걸린다(규격서 2절).
        let factor = pointSize / 24
        return renderer.image { context in
            let cg = context.cgContext
            cg.scaleBy(x: factor, y: factor)
            cg.setStrokeColor(UIColor.white.cgColor)
            cg.setFillColor(UIColor.white.cgColor)
            cg.setLineWidth(2)
            cg.setLineCap(.round)
            cg.setLineJoin(.round)
            for shape in shapes {
                cg.addPath(shape.path)
                shape.filled ? cg.fillPath() : cg.strokePath()
            }
        }
    }

    private final class IconSvgParser: NSObject, XMLParserDelegate {
        private let data: Data
        private let iconID: String
        private var shapes: [Shape] = []

        init(data: Data, iconID: String) {
            self.data = data
            self.iconID = iconID
        }

        func parse() -> [Shape] {
            let parser = XMLParser(data: data)
            parser.delegate = self
            parser.parse()
            return shapes
        }

        func parser(_ parser: XMLParser, didStartElement element: String,
                    namespaceURI: String?, qualifiedName: String?,
                    attributes: [String: String]) {
            let fill = attributes["fill"]
            let stroke = attributes["stroke"]
            let filled = (fill == "currentColor")

            switch element {
            case "svg":
                return
            case "path":
                guard let d = attributes["d"] else { return }
                // Tabler 의 투명 바탕 사각형("M0 0h24v24H0z")은 규격상 지운다.
                if stroke == "none", fill == "none" || fill == nil { return }
                if let path = SvgPathParser.parse(d) {
                    shapes.append(Shape(path: path, filled: filled))
                }
            case "circle":
                guard let cx = number(attributes["cx"]), let cy = number(attributes["cy"]),
                      let r = number(attributes["r"]) else { return }
                let rect = CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2)
                shapes.append(Shape(path: CGPath(ellipseIn: rect, transform: nil), filled: filled))
            case "rect":
                guard let w = number(attributes["width"]), let h = number(attributes["height"])
                else { return }
                let x = number(attributes["x"]) ?? 0
                let y = number(attributes["y"]) ?? 0
                let rx = number(attributes["rx"]) ?? number(attributes["ry"]) ?? 0
                let ry = number(attributes["ry"]) ?? rx
                let rect = CGRect(x: x, y: y, width: w, height: h)
                let path = rx > 0
                    ? CGPath(roundedRect: rect,
                             cornerWidth: min(rx, w / 2), cornerHeight: min(ry, h / 2),
                             transform: nil)
                    : CGPath(rect: rect, transform: nil)
                shapes.append(Shape(path: path, filled: filled))
            default:
                // 우리 아이콘에 없는 원소다. 조용히 넘기지 않는다.
                DiagLog.warn(.ui, "아이콘에 모르는 원소",
                             detail: "id=\(iconID) element=\(element)")
            }
        }

        private func number(_ text: String?) -> CGFloat? {
            guard let text, let value = Double(text) else { return nil }
            return CGFloat(value)
        }
    }
}

/// `d` 속성 파서. 우리 아이콘이 쓰는 `M L H V C S A Z`(대·소문자)만 다룬다.
enum SvgPathParser {
    static func parse(_ d: String) -> CGPath? {
        let tokens = tokenize(d)
        guard !tokens.isEmpty else { return nil }

        let path = CGMutablePath()
        var index = 0
        var command: Character = " "
        var current = CGPoint.zero
        var start = CGPoint.zero
        var lastControl: CGPoint?

        func next() -> CGFloat? {
            guard index < tokens.count, let value = Double(tokens[index]) else { return nil }
            index += 1
            return CGFloat(value)
        }

        while index < tokens.count {
            if tokens[index].count == 1, let character = tokens[index].first, character.isLetter {
                command = character
                index += 1
            } else if command == " " {
                index += 1
                continue
            }
            let relative = command.isLowercase

            switch command.lowercased().first! {
            case "m":
                guard let x = next(), let y = next() else { return path }
                let point = relative ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
                path.move(to: point)
                current = point; start = point; lastControl = nil
                command = relative ? "l" : "L"

            case "l":
                guard let x = next(), let y = next() else { return path }
                let point = relative ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
                path.addLine(to: point)
                current = point; lastControl = nil

            case "h":
                guard let x = next() else { return path }
                let point = CGPoint(x: relative ? current.x + x : x, y: current.y)
                path.addLine(to: point)
                current = point; lastControl = nil

            case "v":
                guard let y = next() else { return path }
                let point = CGPoint(x: current.x, y: relative ? current.y + y : y)
                path.addLine(to: point)
                current = point; lastControl = nil

            case "c":
                guard let x1 = next(), let y1 = next(), let x2 = next(), let y2 = next(),
                      let x = next(), let y = next() else { return path }
                let c1 = relative ? CGPoint(x: current.x + x1, y: current.y + y1) : CGPoint(x: x1, y: y1)
                let c2 = relative ? CGPoint(x: current.x + x2, y: current.y + y2) : CGPoint(x: x2, y: y2)
                let to = relative ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
                path.addCurve(to: to, control1: c1, control2: c2)
                current = to; lastControl = c2

            case "s":
                guard let x2 = next(), let y2 = next(), let x = next(), let y = next()
                else { return path }
                let c1 = lastControl.map {
                    CGPoint(x: 2 * current.x - $0.x, y: 2 * current.y - $0.y)
                } ?? current
                let c2 = relative ? CGPoint(x: current.x + x2, y: current.y + y2) : CGPoint(x: x2, y: y2)
                let to = relative ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
                path.addCurve(to: to, control1: c1, control2: c2)
                current = to; lastControl = c2

            case "a":
                guard let rx = next(), let ry = next(), let rotation = next(),
                      let largeArc = next(), let sweep = next(),
                      let x = next(), let y = next() else { return path }
                let to = relative ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
                addArc(to: path, from: current, end: to, rx: abs(rx), ry: abs(ry),
                       rotationDegrees: rotation, largeArc: largeArc != 0, sweep: sweep != 0)
                current = to; lastControl = nil

            case "z":
                path.closeSubpath()
                current = start; lastControl = nil
                command = " "

            default:
                index += 1
            }
        }
        return path
    }

    private static func tokenize(_ d: String) -> [String] {
        var tokens: [String] = []
        var buffer = ""
        var afterExponent = false

        func flush() {
            if !buffer.isEmpty { tokens.append(buffer); buffer = "" }
        }

        for character in d {
            if character.isLetter, character != "e", character != "E" {
                flush(); tokens.append(String(character)); afterExponent = false
            } else if character == "," || character.isWhitespace {
                flush(); afterExponent = false
            } else if character == "-" || character == "+", !afterExponent {
                flush(); buffer.append(character); afterExponent = false
            } else if character == ".", buffer.contains(".") {
                flush(); buffer.append(character); afterExponent = false
            } else {
                buffer.append(character)
                afterExponent = (character == "e" || character == "E")
            }
        }
        flush()
        return tokens
    }

    /// SVG 호를 베지어로 바꾼다(W3C 구현 노트의 중심 변수화).
    private static func addArc(to path: CGMutablePath, from p1: CGPoint, end p2: CGPoint,
                               rx initialRx: CGFloat, ry initialRy: CGFloat,
                               rotationDegrees: CGFloat, largeArc: Bool, sweep: Bool) {
        if p1 == p2 { return }
        if initialRx == 0 || initialRy == 0 { path.addLine(to: p2); return }

        let phi = rotationDegrees * .pi / 180
        let cosPhi = cos(phi), sinPhi = sin(phi)
        let dx = (p1.x - p2.x) / 2, dy = (p1.y - p2.y) / 2
        let x1 = cosPhi * dx + sinPhi * dy
        let y1 = -sinPhi * dx + cosPhi * dy

        var rx = initialRx, ry = initialRy
        let lambda = (x1 * x1) / (rx * rx) + (y1 * y1) / (ry * ry)
        if lambda > 1 {
            let scale = sqrt(lambda)
            rx *= scale; ry *= scale
        }

        let numerator = max(0, rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1)
        let denominator = max(rx * rx * y1 * y1 + ry * ry * x1 * x1, 1e-12)
        let coefficient = (largeArc == sweep ? -1 : 1) * sqrt(numerator / denominator)
        let cx1 = coefficient * (rx * y1) / ry
        let cy1 = coefficient * -(ry * x1) / rx
        let cx = cosPhi * cx1 - sinPhi * cy1 + (p1.x + p2.x) / 2
        let cy = sinPhi * cx1 + cosPhi * cy1 + (p1.y + p2.y) / 2

        func angle(_ ux: CGFloat, _ uy: CGFloat, _ vx: CGFloat, _ vy: CGFloat) -> CGFloat {
            let dot = ux * vx + uy * vy
            let length = sqrt((ux * ux + uy * uy) * (vx * vx + vy * vy))
            var value = acos(min(max(dot / max(length, 1e-12), -1), 1))
            if ux * vy - uy * vx < 0 { value = -value }
            return value
        }

        let ux = (x1 - cx1) / rx, uy = (y1 - cy1) / ry
        let vx = (-x1 - cx1) / rx, vy = (-y1 - cy1) / ry
        let theta = angle(1, 0, ux, uy)
        var sweepAngle = angle(ux, uy, vx, vy)
        if !sweep, sweepAngle > 0 { sweepAngle -= 2 * .pi }
        if sweep, sweepAngle < 0 { sweepAngle += 2 * .pi }

        let segments = max(1, Int(ceil(abs(sweepAngle) / (.pi / 2))))
        let delta = sweepAngle / CGFloat(segments)
        let tangent = 4.0 / 3.0 * tan(delta / 4)
        var angleStart = theta

        func map(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: cx + cosPhi * rx * x - sinPhi * ry * y,
                    y: cy + sinPhi * rx * x + cosPhi * ry * y)
        }

        for _ in 0..<segments {
            let angleEnd = angleStart + delta
            let cos1 = cos(angleStart), sin1 = sin(angleStart)
            let cos2 = cos(angleEnd), sin2 = sin(angleEnd)
            path.addCurve(to: map(cos2, sin2),
                          control1: map(cos1 - tangent * sin1, sin1 + tangent * cos1),
                          control2: map(cos2 + tangent * sin2, sin2 - tangent * cos2))
            angleStart = angleEnd
        }
    }
}
