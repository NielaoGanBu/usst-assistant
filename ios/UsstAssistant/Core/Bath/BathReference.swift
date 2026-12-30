import Foundation

/// 从二维码或手动输入里认出一台水控。只取设备编号，绝不打开扫到的网址，也不转发其他字段。
struct BathReference: Equatable {
    let value: String
    let isMAC: Bool

    private static let serial = "[A-Za-z0-9][A-Za-z0-9_-]{2,63}"
    private static let hardware = "(?i)(?:[a-f0-9]{2}:){5}[a-f0-9]{2}|(?:[a-f0-9]{2}-){5}[a-f0-9]{2}"
    private static let names: Set = ["deviceid", "deviceno", "devicecode", "mac", "blemac", "devicemac", "id"]
    private static let unrelated: Set = ["rollcallid", "courseid", "activityid", "share", "shareid", "accesscode"]

    /// 共用扫码页只认机器屏幕上的码：https://zhuli.whxinna.com/#设备号。旧机器用 http 或 ?d=。
    static func display(_ raw: String) -> BathReference? {
        guard raw.utf16.count <= 2048,
              let match = raw.groups(#"\A *(?i:https?://(?:(?:alipay|wechat|uc)-)?zhuli\.whxinna\.com)/?(?:#|\?d=)([A-Za-z0-9][A-Za-z0-9_-]{2,63}) *\z"#)
        else { return nil }
        return device(match[1])
    }

    static func parse(_ raw: String) -> BathReference? {
        guard (3...2048).contains(raw.utf16.count),
              !raw.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else { return nil }
        if let display = display(raw) { return display }
        let text = raw.trimmed
        if text.matches(hardware) { return mac(text) }
        // 机身标签可能把硬件地址和设备号印在一起。
        if let label = text.groups(#"\A[A-Fa-f0-9]{12}-([0-9]{3,12})\z"#) { return BathReference(value: label[1], isMAC: false) }
        if let id = device(text) { return id }

        let fields: [(String, String)]
        if text.hasPrefix("{") {
            guard let value = try? RawJSON(parsing: text), case .object(let entries) = value,
                  Set(entries.map(\.key)).count == entries.count else { return nil }
            fields = entries.map { ($0.key, $0.value.content ?? "") }
        } else {
            guard let found = linkFields(text) else { return nil }
            fields = found
        }
        let named = fields.map { ($0.0.lowercased().replacingOccurrences(of: "_", with: ""), $0.1) }
        guard !named.contains(where: { unrelated.contains($0.0) }) else { return nil }
        let ids = named.filter { names.contains($0.0) }
        guard ids.count == 1 else { return nil }
        return ids[0].0.hasSuffix("mac") ? mac(ids[0].1) : device(ids[0].1)
    }

    private static func linkFields(_ text: String) -> [(String, String)]? {
        guard text.unicodeScalars.allSatisfy({ $0.isASCII && $0 != " " }),
              let parts = text.groups(#"\A(https?)://([^/?#]*)([^?#]*)(?:\?([^#]*))?(?:#(.*))?\z"#) else { return nil }
        let hasFragment = text.contains("#")
        let port = parts[2].groups(#"\A([a-z0-9.-]+)(?::(80|443))?\z"#) ?? parts[2].lowercased().groups(#"\A([a-z0-9.-]+)(?::(80|443))?\z"#)
        guard let host = port?[1], host == "whxinna.com" || host.hasSuffix(".whxinna.com") else { return nil }
        let path = parts[3], query = parts[4], fragment = parts[5]
        if hasFragment {
            // 片段只允许旧版的“#/路由?参数”写法；写坏的屏幕码不能落到别的编号上。
            guard let mark = fragment.firstIndex(of: "?") else { return nil }
            let route = fragment[..<mark].trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
            guard route.isEmpty || route.first!.isLetter, !["j", "scanner-jumper", "s", "share"].contains(route) else { return nil }
        }
        guard !["/j", "/scanner-jumper", "/s", "/s/"].contains(path) else { return nil }
        var fields: [(String, String)] = []
        let queries = [query, fragment.firstIndex(of: "?").map { String(fragment[fragment.index(after: $0)...]) } ?? ""]
        for part in queries where !part.isBlank {
            for pair in part.split(separator: "&", omittingEmptySubsequences: false) {
                let sides = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map { formDecoded(String($0)) }
                guard let key = sides[0] else { return nil }
                guard sides.count < 2 || sides[1] != nil else { return nil }
                fields.append((key, sides.count > 1 ? sides[1]! : ""))
            }
        }
        let segments = path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).components(separatedBy: "/")
        if segments.count >= 2, ["device", "bath", "shower"].contains(segments[segments.count - 2].lowercased()) {
            guard let last = segments.last!.removingPercentEncoding else { return nil }
            fields.append(("deviceId", last))
        }
        return fields
    }

    private static func formDecoded(_ text: String) -> String? {
        text.replacingOccurrences(of: "+", with: " ").removingPercentEncoding
    }

    /// 手机号长得像编号，但不是设备。
    private static func device(_ text: String) -> BathReference? {
        guard text.matches(serial), text.contains(where: { $0.isASCII && $0.isNumber }), !text.matches("1[0-9]{10}") else { return nil }
        return BathReference(value: text, isMAC: false)
    }

    private static func mac(_ text: String) -> BathReference? {
        guard text.matches(hardware) || text.matches("(?i)[a-f0-9]{12}") else { return nil }
        let hex = Array(text.uppercased().filter { $0 != ":" && $0 != "-" })
        guard String(hex) != "000000000000", String(hex) != "FFFFFFFFFFFF" else { return nil }
        return BathReference(value: stride(from: 0, to: 12, by: 2).map { String(hex[$0...$0 + 1]) }.joined(separator: ":"), isMAC: true)
    }
}
