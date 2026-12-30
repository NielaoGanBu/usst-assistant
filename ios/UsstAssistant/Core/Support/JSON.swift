import Foundation

/// 学校和住理的接口字段类型不稳定（数字有时是字符串），这里按需取值，缺失就是 nil。
struct JSON {
    let raw: Any?

    init(_ raw: Any?) { self.raw = raw }

    init(data: Data) throws {
        raw = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    }

    init(text: String) throws { try self.init(data: Data(text.utf8)) }

    subscript(key: String) -> JSON { JSON((raw as? [String: Any])?[key]) }

    var object: [String: Any]? { raw as? [String: Any] }
    var array: [JSON]? { (raw as? [Any])?.map(JSON.init) }
    /// 数组里的对象，其他类型的元素跳过。
    var rows: [JSON] { (array ?? []).filter { $0.object != nil } }

    /// 字段不存在。显式的 null 不算缺失。
    var isMissing: Bool { raw == nil }
    var isNull: Bool { raw == nil || raw is NSNull }

    private var number: NSNumber? { raw as? NSNumber }
    var isBoolean: Bool {
        guard let number else { return false }
        return CFGetTypeID(number) == CFBooleanGetTypeID()
    }

    /// 标量转文字；对象、数组和 null 返回 nil。
    var string: String? {
        if let text = raw as? String { return text }
        guard let number else { return nil }
        return isBoolean ? (number.boolValue ? "true" : "false") : number.stringValue
    }

    var int64: Int64? {
        if let text = raw as? String { return Int64(text.trimmed) }
        guard let number, !isBoolean else { return nil }
        let value = number.doubleValue
        if value == value.rounded(), abs(value) < 9.0e18 { return number.int64Value }
        return nil
    }

    var int: Int? { int64.flatMap { Int(exactly: $0) } }

    var double: Double? {
        if let text = raw as? String { return Double(text.trimmed).flatMap { $0.isFinite ? $0 : nil } }
        guard let number, !isBoolean else { return nil }
        return number.doubleValue.isFinite ? number.doubleValue : nil
    }

    /// 兼容 true/false、"true"/"false" 和 0/1，认不出来就是 nil。
    var bool: Bool? {
        if let text = raw as? String {
            switch text.trimmed.lowercased() {
            case "true", "1": return true
            case "false", "0": return false
            default: return nil
            }
        }
        guard let number else { return nil }
        return number.doubleValue != 0
    }

    /// 依次尝试几个字段名，取第一个有内容的文字。
    func text(_ names: String...) -> String {
        for name in names {
            if let value = self[name].string?.trimmed, !value.isEmpty, value != "null" { return value }
        }
        return ""
    }

    static func encode(_ value: Any) -> Data {
        (try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed])) ?? Data()
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var isBlank: Bool { trimmed.isEmpty }
    func or(_ other: @autoclosure () -> String) -> String { isBlank ? other() : self }
    func padLeft(_ width: Int, _ pad: Character = "0") -> String {
        count >= width ? self : String(repeating: pad, count: width - count) + self
    }

    /// 正则整段匹配。
    func matches(_ pattern: String) -> Bool {
        range(of: "\\A(?:\(pattern))\\z", options: .regularExpression) != nil
    }

    /// 第一处匹配的各个分组；没参与匹配的分组是空字符串。
    func groups(_ pattern: String, options: NSRegularExpression.Options = []) -> [String]? {
        allGroups(pattern, options: options, limit: 1).first
    }

    func allGroups(_ pattern: String, options: NSRegularExpression.Options = [], limit: Int = .max) -> [[String]] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return [] }
        let source = self as NSString
        return regex.matches(in: self, range: NSRange(location: 0, length: source.length)).prefix(limit).map { match in
            (0..<match.numberOfRanges).map {
                let part = match.range(at: $0)
                return part.location == NSNotFound ? "" : source.substring(with: part)
            }
        }
    }

    func replacing(regex pattern: String, with template: String) -> String {
        replacingOccurrences(of: pattern, with: template, options: .regularExpression)
    }
}

extension Sequence {
    func distinct<Key: Hashable>(by key: (Element) -> Key) -> [Element] {
        var seen = Set<Key>()
        return filter { seen.insert(key($0)).inserted }
    }
}
