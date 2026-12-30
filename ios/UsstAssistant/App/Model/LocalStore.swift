import Foundation

/// 学校数据的本机副本，断网时也能看。退出登录即删除。
struct Snapshot: Codable {
    var profile: StudentProfile?
    var official: OfficialSchedule?
    var grades: [Grade]?
    var gradesAt: Date?
    var semesters: [Semester]?
    var semester: Int64?
    var courses: [LearnCourse]?
    var todos: [Todo]?
    var learnedAt: Date?
    var dorm: DormSnapshot?
}

struct LocalStore {
    private let folder: URL?

    /// 传 nil 时什么都不落盘，演示用。
    init(_ folder: URL?) { self.folder = folder }

    static var standard: LocalStore {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Usst", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return LocalStore(base)
    }

    func load<T: Decodable>(_ type: T.Type, _ name: String) -> T? {
        guard let folder, let data = try? Data(contentsOf: folder.appendingPathComponent(name)) else { return nil }
        if let value = try? JSONDecoder().decode(type, from: data) { return value }
        // 读不懂的旧文件留一份，不直接覆盖掉。
        try? data.write(to: folder.appendingPathComponent(name + ".unreadable"), options: .completeFileProtectionUntilFirstUserAuthentication)
        return nil
    }

    func data(_ name: String) -> Data? { folder.flatMap { try? Data(contentsOf: $0.appendingPathComponent(name)) } }

    @discardableResult func save(_ data: Data, _ name: String, backup: Bool) -> Bool {
        guard let folder else { return true }
        var url = folder.appendingPathComponent(name)
        do {
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            var values = URLResourceValues()
            values.isExcludedFromBackup = !backup
            try url.setResourceValues(values)
            return true
        } catch { return false }
    }

    @discardableResult func save(_ value: some Encodable, _ name: String, backup: Bool = false) -> Bool {
        guard let data = try? JSONEncoder().encode(value) else { return false }
        return save(data, name, backup: backup)
    }

    func remove(_ names: String...) {
        guard let folder else { return }
        for name in names { try? FileManager.default.removeItem(at: folder.appendingPathComponent(name)) }
    }
}
