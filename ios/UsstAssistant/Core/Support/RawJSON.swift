import Foundation

/// 保留字段顺序和数字原文的 JSON。住理的签名和点名二维码都要按原文处理，系统解析器会丢掉这些信息。
indirect enum RawJSON: Equatable {
    case object([Field]), array([RawJSON]), string(String), number(String), bool(Bool), null
    struct Field: Equatable { let key: String; let value: RawJSON }

    static let empty = RawJSON.object([])

    subscript(key: String) -> RawJSON? {
        guard case .object(let fields) = self else { return nil }
        return fields.last { $0.key == key }?.value
    }

    func has(_ key: String) -> Bool { self[key] != nil }
    var isObject: Bool { if case .object = self { return true } else { return false } }
    var items: [RawJSON]? { if case .array(let rows) = self { return rows } else { return nil } }

    /// 标量的原文；对象、数组和 null 是 nil。
    var content: String? {
        switch self {
        case .string(let text), .number(let text): return text
        case .bool(let value): return value ? "true" : "false"
        default: return nil
        }
    }

    var int: Int? { content.flatMap { $0.matches("[-+]?[0-9]{1,18}") ? Int($0) : nil } }
    var double: Double? { content.flatMap(Double.init).flatMap { $0.isFinite ? $0 : nil } }
    var bool: Bool? { content == "true" ? true : content == "false" ? false : nil }

    func text(_ keys: String...) -> String {
        for key in keys { if let value = self[key]?.content, !value.isBlank, value != "null" { return value } }
        return ""
    }

    func number(_ keys: String...) -> Int { keys.lazy.compactMap { self[$0]?.int }.first ?? 0 }

    /// 金额统一成分。字段名带 `_fen` 的本来就是分，其余是元。
    func fen(_ keys: String...) -> Int {
        for key in keys {
            guard let value = self[key]?.double, abs(value) < 1e12 else { continue }
            return Int((key.hasSuffix("_fen") ? value : value * 100).rounded())
        }
        return 0
    }

    var json: String {
        switch self {
        case .object(let fields): return "{" + fields.map { "\(Self.quote($0.key)):\($0.value.json)" }.joined(separator: ",") + "}"
        case .array(let rows): return "[" + rows.map(\.json).joined(separator: ",") + "]"
        case .string(let text): return Self.quote(text)
        case .number(let text): return text
        case .bool(let value): return value ? "true" : "false"
        case .null: return "null"
        }
    }

    private static func quote(_ text: String) -> String {
        var out = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case "\u{08}": out += "\\b"
            case "\u{0C}": out += "\\f"
            default:
                if scalar.value < 0x20 { out += String(format: "\\u%04x", scalar.value) } else { out.unicodeScalars.append(scalar) }
            }
        }
        return out + "\""
    }

    // MARK: 解析

    struct Malformed: Error {}

    init(parsing text: String) throws {
        var reader = Reader(bytes: Array(text.utf8))
        reader.space()
        self = try reader.value(depth: 0)
        reader.space()
        guard reader.position == reader.bytes.count else { throw Malformed() }
    }

    private struct Reader {
        let bytes: [UInt8]
        var position = 0

        var peek: UInt8? { position < bytes.count ? bytes[position] : nil }

        mutating func space() { while let c = peek, c == 32 || c == 9 || c == 10 || c == 13 { position += 1 } }

        mutating func take(_ c: Character) throws {
            guard peek == c.asciiValue else { throw Malformed() }
            position += 1
        }

        mutating func value(depth: Int) throws -> RawJSON {
            guard depth < 64, let c = peek else { throw Malformed() }
            switch c {
            case UInt8(ascii: "{"):
                try take("{"); space()
                var fields: [Field] = []
                if peek == UInt8(ascii: "}") { try take("}"); return .object([]) }
                while true {
                    space()
                    let key = try string()
                    space(); try take(":"); space()
                    fields.append(Field(key: key, value: try value(depth: depth + 1)))
                    space()
                    if peek == UInt8(ascii: ",") { try take(",") } else { try take("}"); return .object(fields) }
                }
            case UInt8(ascii: "["):
                try take("["); space()
                var rows: [RawJSON] = []
                if peek == UInt8(ascii: "]") { try take("]"); return .array([]) }
                while true {
                    space()
                    rows.append(try value(depth: depth + 1))
                    space()
                    if peek == UInt8(ascii: ",") { try take(",") } else { try take("]"); return .array(rows) }
                }
            case UInt8(ascii: "\""): return .string(try string())
            default:
                let start = position
                while let c = peek, c.isWordByte || c == 43 || c == 45 || c == 46 { position += 1 }
                let token = String(decoding: bytes[start..<position], as: UTF8.self)
                switch token {
                case "true": return .bool(true)
                case "false": return .bool(false)
                case "null": return .null
                default:
                    guard token.matches(#"-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][-+]?[0-9]+)?"#) else { throw Malformed() }
                    return .number(token)
                }
            }
        }

        mutating func string() throws -> String {
            try take("\"")
            var out: [UInt8] = []
            while let c = peek {
                position += 1
                if c == UInt8(ascii: "\"") {
                    guard let text = String(bytes: out, encoding: .utf8) else { throw Malformed() }
                    return text
                }
                guard c == UInt8(ascii: "\\") else {
                    guard c >= 0x20 else { throw Malformed() }
                    out.append(c)
                    continue
                }
                guard let escape = peek else { throw Malformed() }
                position += 1
                switch escape {
                case UInt8(ascii: "n"): out.append(10)
                case UInt8(ascii: "r"): out.append(13)
                case UInt8(ascii: "t"): out.append(9)
                case UInt8(ascii: "b"): out.append(8)
                case UInt8(ascii: "f"): out.append(12)
                case UInt8(ascii: "\""), UInt8(ascii: "\\"), UInt8(ascii: "/"): out.append(escape)
                case UInt8(ascii: "u"):
                    var code = try hex()
                    if (0xD800..<0xDC00).contains(code) {
                        try take("\\"); try take("u")
                        let low = try hex()
                        guard (0xDC00..<0xE000).contains(low) else { throw Malformed() }
                        code = 0x10000 + (code - 0xD800) << 10 + (low - 0xDC00)
                    }
                    guard let scalar = Unicode.Scalar(code) else { throw Malformed() }
                    out += Array(String(Character(scalar)).utf8)
                default: throw Malformed()
                }
            }
            throw Malformed()
        }

        mutating func hex() throws -> UInt32 {
            guard position + 4 <= bytes.count,
                  let code = UInt32(String(decoding: bytes[position..<position + 4], as: UTF8.self), radix: 16) else { throw Malformed() }
            position += 4
            return code
        }
    }
}

private extension UInt8 {
    var isWordByte: Bool { (48...57).contains(self) || (65...90).contains(self) || (97...122).contains(self) }
}
