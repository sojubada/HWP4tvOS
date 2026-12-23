import Foundation

/// 공용 창구(hwp4Op·hwp4Query)의 JSON 을 열쇠로 바로 읽는다. 항목이 수백 가지라 모양마다 형을 만들지 않는다.
public struct JSONValue: Decodable, @unchecked Sendable {
    public let raw: Any?

    public init(_ raw: Any?) { self.raw = raw is NSNull ? nil : raw }
    public init(text: String) {
        self.init(try? JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed]))
    }

    /// 봉투 안의 값을 그대로 받는다.
    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { raw = nil }
        else if let v = try? c.decode(Bool.self) { raw = v }
        else if let v = try? c.decode(Double.self) { raw = v }
        else if let v = try? c.decode(String.self) { raw = v }
        else if let v = try? c.decode([JSONValue].self) { raw = v.map { $0.raw ?? NSNull() } }
        else { raw = try c.decode([String: JSONValue].self).mapValues { $0.raw ?? NSNull() } }
    }

    public subscript(_ key: String) -> JSONValue { JSONValue((raw as? [String: Any])?[key]) }
    public subscript(_ index: Int) -> JSONValue {
        guard let a = raw as? [Any], a.indices.contains(index) else { return JSONValue(nil) }
        return JSONValue(a[index])
    }
    public var string: String? { raw as? String }
    public var text: String { string ?? number.map { $0 == $0.rounded() ? String(Int($0)) : String($0) } ?? "" }
    public var number: Double? { (raw as? NSNumber)?.doubleValue }
    public var int: Int? { number.flatMap { $0.isFinite ? Int($0) : nil } }
    public var bool: Bool { (raw as? NSNumber)?.boolValue ?? false }
    public var array: [JSONValue] { (raw as? [Any])?.map(JSONValue.init) ?? [] }
    public var object: [String: Any] { raw as? [String: Any] ?? [:] }
    public var isNull: Bool { raw == nil }

    /// `{section, paragraph, scalarOffset, cellPath}` 를 자리로.
    public var position: RhwpTextPosition? {
        guard raw is [String: Any], let data = try? JSONSerialization.data(withJSONObject: object) else { return nil }
        return try? JSONDecoder().decode(RhwpTextPosition.self, from: data)
    }

    public static func text(_ object: Any) -> String {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }
}
