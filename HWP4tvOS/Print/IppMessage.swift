import Foundation

/// IPP(RFC 8010) 메시지 — 프린터와 주고받는 요청·응답. AirPrint 프린터는 모두 이 규약으로 말한다.
/// tvOS 에는 시스템 인쇄(UIPrint*)가 없어 앱이 직접 만든다. Foundation 만 쓴다(리눅스에서도 시험한다).
enum IppValue: Equatable {
    case integer(Int32), enumeration(Int32), boolean(Bool)
    case resolution(x: Int32, y: Int32, unit: UInt8)
    case range(Int32, Int32)
    case text(tag: UInt8, String)
    case collection([IppAttribute])
    case other(tag: UInt8, Data)

    static func keyword(_ s: String) -> IppValue { .text(tag: 0x44, s) }
    static func uri(_ s: String) -> IppValue { .text(tag: 0x45, s) }
    static func charset(_ s: String) -> IppValue { .text(tag: 0x47, s) }
    static func language(_ s: String) -> IppValue { .text(tag: 0x48, s) }
    static func mime(_ s: String) -> IppValue { .text(tag: 0x49, s) }
    static func name(_ s: String) -> IppValue { .text(tag: 0x42, s) }

    var string: String? { if case .text(_, let s) = self { return s }; return nil }
    var int: Int? {
        switch self {
        case .integer(let v), .enumeration(let v): return Int(v)
        default: return nil
        }
    }
    var bool: Bool? { if case .boolean(let b) = self { return b }; return nil }
}

struct IppAttribute: Equatable {
    var name: String
    var values: [IppValue]
    init(_ name: String, _ values: [IppValue]) { self.name = name; self.values = values }
    init(_ name: String, _ value: IppValue) { self.init(name, [value]) }
}

struct IppGroup: Equatable {
    static let operation: UInt8 = 1, job: UInt8 = 2, printer: UInt8 = 4
    var tag: UInt8
    var attributes: [IppAttribute]
    subscript(_ name: String) -> [IppValue] { attributes.first { $0.name == name }?.values ?? [] }
}

struct IppMessage {
    enum Operation { static let printJob: UInt16 = 2, cancelJob: UInt16 = 8, getJobAttributes: UInt16 = 9, getPrinterAttributes: UInt16 = 11 }
    struct Malformed: Error {}

    var version: (UInt8, UInt8) = (2, 0)
    /// 요청이면 하는 일, 응답이면 상태.
    var code: UInt16
    var requestID: UInt32 = 1
    var groups: [IppGroup] = []

    var isSuccess: Bool { code < 0x0100 }
    func group(_ tag: UInt8) -> IppGroup? { groups.first { $0.tag == tag } }

    // MARK: 쓰기

    func encoded() -> Data {
        var d = Data([version.0, version.1])
        d.put16(code)
        d.put32(requestID)
        for g in groups {
            d.append(g.tag)
            for a in g.attributes {
                for (i, v) in a.values.enumerated() { Self.write(v, name: i == 0 ? a.name : "", to: &d) }
            }
        }
        d.append(3)
        return d
    }

    private static func write(_ v: IppValue, name: String, to d: inout Data) {
        func put(_ tag: UInt8, _ body: Data) {
            d.append(tag)
            d.putCounted(Data(name.utf8))
            d.putCounted(body)
        }
        var b = Data()
        switch v {
        case .integer(let n): b.put32(UInt32(bitPattern: n)); put(0x21, b)
        case .enumeration(let n): b.put32(UInt32(bitPattern: n)); put(0x23, b)
        case .boolean(let on): put(0x22, Data([on ? 1 : 0]))
        case .resolution(let x, let y, let unit): b.put32(UInt32(bitPattern: x)); b.put32(UInt32(bitPattern: y)); b.append(unit); put(0x32, b)
        case .range(let lo, let hi): b.put32(UInt32(bitPattern: lo)); b.put32(UInt32(bitPattern: hi)); put(0x33, b)
        case .text(let tag, let s): put(tag, Data(s.utf8))
        case .other(let tag, let raw): put(tag, raw)
        case .collection(let members):
            put(0x34, Data())
            for m in members {
                d.append(0x4A); d.put16(0); d.putCounted(Data(m.name.utf8))
                for value in m.values { write(value, name: "", to: &d) }
            }
            d.append(0x37); d.put16(0); d.put16(0)
        }
    }

    // MARK: 읽기 — 프린터가 보낸 것이라 길이를 모두 확인한다.

    init(code: UInt16, groups: [IppGroup]) { self.code = code; self.groups = groups }

    init(_ data: Data) throws {
        var r = Reader(bytes: [UInt8](data))
        version = (try r.byte(), try r.byte())
        code = UInt16(try r.number(2))
        requestID = UInt32(try r.number(4))
        while true {
            let tag = try r.byte()
            if tag == 3 { return }
            if tag < 0x10 { groups.append(IppGroup(tag: tag, attributes: [])); continue }
            guard !groups.isEmpty else { throw Malformed() }
            let name = try r.string()
            let value = try r.value(tag, depth: 0)
            let g = groups.count - 1
            if name.isEmpty {
                guard !groups[g].attributes.isEmpty else { throw Malformed() }
                groups[g].attributes[groups[g].attributes.count - 1].values.append(value)
            } else { groups[g].attributes.append(IppAttribute(name, value)) }
        }
    }

    private struct Reader {
        let bytes: [UInt8]
        var at = 0

        mutating func byte() throws -> UInt8 {
            guard at < bytes.count else { throw Malformed() }
            at += 1
            return bytes[at - 1]
        }
        mutating func number(_ n: Int) throws -> UInt64 { try (0..<n).reduce(UInt64(0)) { v, _ in v << 8 | UInt64(try byte()) } }
        mutating func counted() throws -> [UInt8] {
            let n = Int(try number(2))
            guard at + n <= bytes.count else { throw Malformed() }
            at += n
            return Array(bytes[(at - n)..<at])
        }
        mutating func string() throws -> String { String(decoding: try counted(), as: UTF8.self) }

        mutating func value(_ tag: UInt8, depth: Int) throws -> IppValue {
            guard depth < 8 else { throw Malformed() }
            if tag == 0x34 {
                _ = try counted()
                var members: [IppAttribute] = []
                while true {
                    let t = try byte()
                    _ = try counted()                      // 묶음 안에서는 이름 칸이 늘 비어 있다
                    if t == 0x37 { _ = try counted(); return .collection(members) }
                    if t == 0x4A { members.append(IppAttribute(try string(), [])); continue }
                    guard !members.isEmpty else { throw Malformed() }
                    members[members.count - 1].values.append(try value(t, depth: depth + 1))
                }
            }
            let raw = try counted()
            func int(_ from: Int) -> Int32 { Int32(bitPattern: raw[from..<(from + 4)].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }) }
            switch (tag, raw.count) {
            case (0x21, 4): return .integer(int(0))
            case (0x23, 4): return .enumeration(int(0))
            case (0x22, 1): return .boolean(raw[0] != 0)
            case (0x32, 9): return .resolution(x: int(0), y: int(4), unit: raw[8])
            case (0x33, 8): return .range(int(0), int(4))
            case (0x35, 4...), (0x36, 4...):               // 언어가 붙은 글: 언어 길이·언어·글 길이·글
                let skip = 2 + (Int(raw[0]) << 8 | Int(raw[1]))
                guard skip + 2 <= raw.count else { return .other(tag: tag, Data(raw)) }
                return .text(tag: tag == 0x35 ? 0x41 : 0x42, String(decoding: raw[(skip + 2)...], as: UTF8.self))
            case (0x41...0x49, _): return .text(tag: tag, String(decoding: raw, as: UTF8.self))
            default: return .other(tag: tag, Data(raw))
            }
        }
    }
}

extension Data {
    mutating func put16(_ v: UInt16) { append(UInt8(v >> 8)); append(UInt8(v & 255)) }
    mutating func put32(_ v: UInt32) { put16(UInt16(v >> 16)); put16(UInt16(v & 0xFFFF)) }
    mutating func putCounted(_ d: Data) { let body = d.prefix(Int(UInt16.max)); put16(UInt16(body.count)); append(body) }
}
