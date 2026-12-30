import Foundation
import UserNotifications

/// 上课提醒。系统最多排 64 条本地通知，每次打开 App 或课表变化时往后续排。
enum Reminders {
    static let choices = [5, 10, 15, 20, 30]
    private static let limit = 60
    private static let prefix = "class."

    static func authorize() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    static func upcoming(_ schedule: Schedule, minutes: Int, now: Date) -> [(slot: Slot, at: Date)] {
        guard schedule.knowsTerm else { return [] }
        var out: [(Slot, Date)] = []
        let today = Day(now)
        for offset in 0..<150 where out.count < limit {
            for slot in schedule.slots(on: today + offset) {
                let at = slot.startAt.addingTimeInterval(Double(-minutes * 60))
                if at > now { out.append((slot, at)) }
            }
        }
        return Array(out.prefix(limit))
    }

    /// minutes 为 nil 时关闭提醒。
    static func replan(_ schedule: Schedule, minutes: Int?, now: Date = Date()) async {
        let center = UNUserNotificationCenter.current()
        let old = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: old)
        guard let minutes else { return }
        for (slot, at) in upcoming(schedule, minutes: minutes, now: now) {
            let content = UNMutableNotificationContent()
            content.title = "\(minutes) 分钟后上课 · \(slot.course.name)"
            content.body = [slot.course.room.or("教室待定"), slot.timeText, schedule.must(slot).map { $0.isBlank ? "这节不能缺课" : "不能缺课：\($0)" }]
                .compactMap { $0 }.joined(separator: " · ")
            content.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, at.timeIntervalSinceNow), repeats: false)
            try? await center.add(UNNotificationRequest(identifier: prefix + slot.id, content: content, trigger: trigger))
        }
    }
}
