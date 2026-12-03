import Foundation

/// 기능 단위. Console·NAS에서 거르는 기준이다.
/// 늘릴 때는 docs/hwpedit-tvos-design.md 12절도 같이 고친다.
enum DiagCategory: String, CaseIterable, Codable {
    case lifecycle = "Lifecycle"
    case storage   = "Storage"
    case parse     = "Parse"
    case layout    = "Layout"
    case render    = "Render"
    case input     = "Input"
    case edit      = "Edit"
    case save      = "Save"
    case ui        = "UI"
    case font      = "Font"
    case object    = "Object"
}

enum DiagLevel: Int, Comparable, Codable, CaseIterable {
    case debug = 0, info = 1, warn = 2, error = 3, off = 4

    static func < (a: DiagLevel, b: DiagLevel) -> Bool { a.rawValue < b.rawValue }

    var label: String {
        switch self {
        case .debug: return "debug"
        case .info:  return "info"
        case .warn:  return "warn"
        case .error: return "error"
        case .off:   return "off"
        }
    }
}
