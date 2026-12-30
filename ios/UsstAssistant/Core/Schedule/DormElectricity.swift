import Foundation

/// 照明和空调各自的余额、余量，学校没给的项就是 nil，不推算。
struct DormReadings: Codable, Equatable {
    var lightMoney: String?
    var lightPower: String?
    var acMoney: String?
    var acPower: String?
    var isEmpty: Bool { lightMoney == nil && lightPower == nil && acMoney == nil && acPower == nil }
}

struct DormSnapshot: Codable, Equatable { var values: DormReadings; var checkedAt: Date }

enum DormProblem: Error, Equatable {
    case signIn, accountMismatch, noReadings, invalidResponse, unreachable, verifyStudent, schoolTLS, rateLimited

    var message: String {
        switch self {
        case .signIn: return "宿舍系统需要单独登录一次"
        case .accountMismatch: return "宿舍系统登录的不是课表上的学号，没有显示余额"
        case .noReadings: return "宿舍系统没有返回余额"
        case .invalidResponse: return "宿舍系统返回的内容无法识别，请稍后再试"
        case .unreachable: return "连不上宿舍系统。它只在校园网内开放，请连接校园网后再试"
        case .verifyStudent: return "先同步课表核实本人学号，再查询电费"
        case .schoolTLS: return "无法确认宿舍系统的安全证书，请换校园网再试"
        case .rateLimited: return "查询太频繁，请稍后再试"
        }
    }
}

enum DormElectricity {
    private static let studentPattern = "[A-Za-z0-9_-]{1,40}"

    static func parse(_ reply: Reply, student: String, now: Date = Date()) throws -> DormSnapshot {
        guard student.matches(studentPattern) else { throw DormProblem.verifyStudent }
        let type = reply.contentType?.split(separator: ";").first.map { String($0).trimmed.lowercased() }
        guard reply.status == 200, type == "application/json", reply.body.count <= 128 * 1024,
              let root = try? JSON(data: reply.body), root.object != nil else { throw DormProblem.invalidResponse }
        let status = root["Status"].int
        if status == 999 { throw DormProblem.signIn }
        let data = root["Data"]
        guard let ok = root["Success"].raw as? Bool, ok, status == 200,
              let id = data["StudentId"].string, !id.isBlank else { throw DormProblem.invalidResponse }
        guard id == student else { throw DormProblem.accountMismatch }
        func reading(_ key: String, _ unit: String) -> String? {
            guard let text = data[key].string?.trimmed, !text.isEmpty else { return nil }
            let value = text.hasSuffix(unit) ? String(text.dropLast(unit.count)).trimmed : text
            return value.matches(#"[-+]?[0-9]{1,12}(?:\.[0-9]{1,8})?"#) ? value : nil
        }
        let values = DormReadings(lightMoney: reading("SurplusZMMoney", "元"), lightPower: reading("SurplusZM", "度"),
                                  acMoney: reading("SurplusKTMoney", "元"), acPower: reading("SurplusKT", "度"))
        if values.isEmpty { throw DormProblem.noReadings }
        return DormSnapshot(values: values, checkedAt: now)
    }

    /// 只有用户点了查询才发请求。会话过期时只静默续一次，再交还给登录页。
    static func query(_ portal: SchoolPortal, student: String, afterLogin: Bool) async throws -> DormSnapshot {
        guard student.matches(studentPattern) else { throw DormProblem.verifyStudent }
        func fetch() async throws -> DormSnapshot {
            do { return try parse(try await portal.dormFees(), student: student) } catch is SignInRequired { throw DormProblem.signIn }
        }
        do {
            do { return try await fetch() } catch DormProblem.signIn {
                if afterLogin {
                    // 网页可能先跳转、后写入 Cookie，稍等再读一次。
                    try await Task.sleep(nanoseconds: 450_000_000)
                    return try await fetch()
                }
                let reachedCAS = try await portal.resume(.dorm)
                do { return try await fetch() } catch DormProblem.signIn where !reachedCAS {
                    try await portal.resume(.dorm, from: SchoolPortal.dormLogin)
                    return try await fetch()
                }
            }
        } catch let problem as DormProblem {
            throw problem
        } catch is SignInRequired {
            throw DormProblem.signIn
        } catch let failure as HTTPFailure {
            throw failure.status == 429 ? DormProblem.rateLimited : DormProblem.invalidResponse
        } catch let error as URLError {
            switch error.code {
            case .cancelled: throw CancellationError()
            case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
                 .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot: throw DormProblem.schoolTLS
            default: throw DormProblem.unreachable
            }
        }
    }
}
