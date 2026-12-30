import CryptoKit
import Foundation

/// 住理的签名和编码规则，来自 KazemiyaMione/whxinna-kmp（MIT）。
enum WhxinnaSigner {
    static let platformSecret = "6d5dbb85b949447a95ff8fda9a9b759b"
    static let platformURL = "https://pm.whxinna.com"

    static func md5(_ text: String) -> String {
        Insecure.MD5.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// 按键名排序，去掉空值，再去掉引号和空格。
    static func query(_ fields: [RawJSON.Field]) -> String {
        var latest: [String: RawJSON] = [:]
        for field in fields { latest[field.key] = field.value }
        return latest.filter { $0.value != .null && $0.value != .string("") }
            .sorted { Array($0.key.utf16).lexicographicallyPrecedes(Array($1.key.utf16)) }
            .map { "\($0.key)=\($0.value.json)" }.joined(separator: "&")
            .replacingOccurrences(of: "\"", with: "").replacingOccurrences(of: " ", with: "")
    }

    static func sign(_ fields: [RawJSON.Field], secret: String) -> String {
        md5("\(query(fields.filter { $0.key != "sign" }))&key=\(secret)").uppercased()
    }

    static func encode(_ value: RawJSON) -> String {
        Data(value.json.utf8).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
    }

    static func decode(_ text: String) -> RawJSON {
        var base = text.trimmed.replacingOccurrences(of: "_", with: "/").replacingOccurrences(of: "-", with: "+")
        if base.isEmpty { return .string("") }
        while base.count % 4 != 0 { base += "=" }
        // 有的应答在这里直接写一句话，不是 Base64。那也是内容，不算坏应答。
        guard let data = Data(base64Encoded: base) else { return .string(text) }
        let decoded = String(decoding: data, as: UTF8.self)
        return (try? RawJSON(parsing: decoded)) ?? .string(decoded)
    }

    static func verify(_ envelope: RawJSON, secret: String) -> Bool {
        guard case .object(let fields) = envelope else { return false }
        guard let sign = envelope["sign"]?.content, !sign.isBlank else { return true }
        guard let time = envelope["timestamp"]?.content, Int64(time) != nil, !secret.isBlank else { return false }
        return self.sign(fields, secret: secret).caseInsensitiveCompare(sign) == .orderedSame
    }

    static func signed(_ params: [(String, RawJSON)], secret: String, timestamp: String? = nil, nonce: String? = nil) -> [(String, String)] {
        var fields: [RawJSON.Field] = []
        for (key, value) in params {
            switch value {
            case .null: continue
            case .string(let text) where text.isBlank: continue
            case .object, .array: fields.append(.init(key: "base64_\(key)", value: .string(encode(value))))
            default: fields.append(.init(key: key, value: value))
            }
        }
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
        fields.append(.init(key: "timestamp", value: .string(timestamp ?? "\(Int(Date().timeIntervalSince1970))")))
        fields.append(.init(key: "noncestr", value: .string(nonce ?? String((0..<32).map { _ in letters.randomElement()! }))))
        if !secret.isBlank { fields.append(.init(key: "sign", value: .string(sign(fields, secret: secret)))) }
        return fields.map { ($0.key, $0.value.content ?? $0.value.json) }
    }
}
