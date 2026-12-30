import QuickLook
import SwiftUI

/// 读取中、失败和成功三种状态的统一外壳。
struct Loader<Value, Content: View>: View {
    @EnvironmentObject private var model: AppModel
    let load: () async throws -> Value
    @ViewBuilder let content: (Value, _ reload: @escaping () async -> Void) -> Content
    @State private var value: Value?
    @State private var problem: String?

    var body: some View {
        Page {
            if let problem { Notice(text: problem); Button("重试") { Task { await fetch() } }.buttonStyle(SoftButton()) }
            if let value { content(value, fetch) } else if problem == nil { Working(text: "正在读取…") }
        }
        .refreshable { await fetch() }
        .task { if value == nil { await fetch() } }
    }

    private func fetch() async {
        do { value = try await load(); problem = nil } catch { problem = model.explain(error) ?? problem }
    }
}

struct CourseHubView: View {
    let course: LearnCourse
    @EnvironmentObject private var model: AppModel
    @State private var part = Part.content

    private enum Part: String, CaseIterable, Identifiable { case content = "内容", exams = "测验", bulletins = "公告", rollcalls = "点名"; var id: Self { self } }

    var body: some View {
        Loader { try await model.learning.hub(course, user: model.profile?.id ?? 0) } content: { hub, _ in
            if hub.total > 0 {
                VStack(alignment: .leading, spacing: 8) {
                    HStack { Text("学习进度"); Spacer(); Text("\(hub.completed)/\(hub.total) 项 · \(hub.completeness)%").monospacedDigit() }.font(.subheadline).foregroundStyle(Ink.muted)
                    ProgressView(value: Double(hub.completeness), total: 100).tint(Ink.accent)
                }
                .card(14)
            }
            Picker("内容", selection: $part) { ForEach(Part.allCases) { Text($0.rawValue) } }.pickerStyle(.segmented)
            switch part {
            case .content: modules(hub)
            case .exams: exams(hub)
            case .bulletins: bulletins(hub)
            case .rollcalls:
                if hub.rollcalls.isEmpty { EmptyNote(icon: "dot.radiowaves.left.and.right", title: "没有点名记录").card(0) } else {
                    VStack(spacing: 0) { ForEach(hub.rollcalls) { RollcallHistoryRow(item: $0, now: model.now, divider: $0.id != hub.rollcalls.last?.id) } }.card(14)
                }
            }
        }
        .navigationTitle(course.name).navigationBarTitleDisplayMode(.inline)
        .toolbar { NavigationLink { SchoolPage(title: course.name, address: LearningAPI.courseURL(course.id)) } label: { Image(systemName: "safari") }.accessibilityLabel("打开学校网页") }
    }

    @ViewBuilder private func modules(_ hub: CourseHub) -> some View {
        let known = Set(hub.modules.map(\.id)), loose = hub.activities.filter { !known.contains($0.moduleId ?? 0) }
        if hub.activities.isEmpty { EmptyNote(icon: "tray", title: "老师还没有发布内容").card(0) }
        ForEach(hub.modules) { module in
            let items = hub.activities.filter { $0.moduleId == module.id }
            if !items.isEmpty { activityGroup(module.name, items) }
        }
        if !loose.isEmpty { activityGroup("其他", loose) }
    }

    private func activityGroup(_ title: String, _ items: [Activity]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.headline).foregroundStyle(Ink.text).padding(.bottom, 6)
            ForEach(items) { item in
                NavigationLink { ActivityView(activity: item) } label: {
                    HStack(spacing: 12) {
                        IconWell(name: ["homework": "square.and.pencil", "material": "doc.text", "exam": "checklist", "online_video": "play.rectangle", "forum": "bubble.left.and.bubble.right", "web_link": "link"][item.type] ?? "doc")
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).font(.body).foregroundStyle(Ink.text).multilineTextAlignment(.leading)
                            Text([item.typeName, item.uploads.isEmpty ? "" : "\(item.uploads.count) 个附件", item.deadline.map { "截止 \(Fmt.short($0, now: model.now))" } ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.footnote).monospacedDigit().foregroundStyle(Ink.muted)
                        }
                        Spacer(minLength: 6)
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Ink.muted)
                    }
                    .padding(.vertical, 8)
                }
                .buttonStyle(CardButton())
            }
        }
        .card(14)
    }

    @ViewBuilder private func exams(_ hub: CourseHub) -> some View {
        if hub.exams.isEmpty { EmptyNote(icon: "checklist", title: "没有测验").card(0) }
        ForEach(hub.exams) { exam in
            NavigationLink { SchoolPage(title: exam.title, address: LearningAPI.examURL(exam, course: course.id)) } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(exam.inClass ? "随堂测试" : "在线测验").font(.subheadline).foregroundStyle(Ink.muted)
                        Spacer()
                        Badge(text: exam.score.map { "\($0) 分" } ?? (exam.submitted ? "已提交" : exam.isClosed ? "已结束" : exam.isStarted ? "进行中" : "未开始"))
                    }
                    Text(exam.title).font(.headline).foregroundStyle(Ink.text).multilineTextAlignment(.leading)
                    let detail = [exam.end.map { "截止 \(Fmt.short($0, now: model.now))" } ?? "", exam.minutes > 0 ? "限时 \(exam.minutes) 分钟" : ""].filter { !$0.isEmpty }
                    if !detail.isEmpty { Text(detail.joined(separator: " · ")).font(.subheadline).monospacedDigit().foregroundStyle(Ink.muted) }
                }
                .card(14)
            }
            .buttonStyle(CardButton())
        }
    }

    @ViewBuilder private func bulletins(_ hub: CourseHub) -> some View {
        if hub.bulletins.isEmpty { EmptyNote(icon: "megaphone", title: "没有公告").card(0) }
        ForEach(hub.bulletins) { item in
            VStack(alignment: .leading, spacing: 8) {
                Text(item.title).font(.headline).foregroundStyle(Ink.text)
                Text([item.author, Fmt.short(item.publishedAt, now: model.now)].filter { !$0.isEmpty }.joined(separator: " · ")).font(.footnote).foregroundStyle(Ink.muted)
                RichText(html: item.content)
                UploadList(uploads: item.uploads)
            }
            .card(14)
        }
    }
}

struct ActivityView: View {
    let activity: Activity
    @EnvironmentObject private var model: AppModel
    var body: some View {
        switch activity.type {
        case "homework": HomeworkView(id: activity.id, title: activity.title, courseName: activity.courseName)
        case "material", "page", "web_link":
            Page {
                VStack(alignment: .leading, spacing: 10) {
                    Text(activity.title).font(.title3.weight(.bold)).foregroundStyle(Ink.text)
                    RichText(html: activity.description)
                    UploadList(uploads: activity.uploads)
                    if activity.uploads.isEmpty, Fmt.plain(activity.description).isEmpty { Text("这里没有可直接查看的内容，请打开学校网页。").font(.subheadline).foregroundStyle(Ink.muted) }
                }
                .card()
                NavigationLink("打开学校网页") { SchoolPage(title: activity.title, address: page) }.buttonStyle(SoftButton())
            }
            .navigationTitle(activity.typeName).navigationBarTitleDisplayMode(.inline)
        default: SchoolPage(title: activity.title, address: page)
        }
    }
    private var page: URL { URL(string: "\(LearningAPI.site)/course/\(activity.courseId)/learning-activity/full-screen#/\(activity.type == "exam" ? "exam/" : "")\(activity.id)")! }
}

/// 老师写的富文本：文字用系统字体重排，图片按原顺序放在后面。
struct RichText: View {
    let html: String
    var body: some View {
        let text = Fmt.plain(html)
        if !text.isEmpty { Text(text).font(.body).foregroundStyle(Ink.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
        ForEach(Array(Fmt.images(html, base: LearningAPI.site).prefix(20).enumerated()), id: \.offset) { SchoolImage(address: $1) }
    }
}

struct SchoolImage: View {
    let address: String
    @EnvironmentObject private var model: AppModel
    @State private var image: UIImage?
    @State private var failed = false
    var body: some View {
        Group {
            if let image { Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: max(120, image.size.width)).clipShape(RoundedRectangle(cornerRadius: Radius.well)) }
            else if failed { Label("图片没有加载出来", systemImage: "photo").font(.footnote).foregroundStyle(Ink.muted) }
            else { ProgressView().frame(maxWidth: .infinity, minHeight: 80) }
        }
        .task {
            guard image == nil else { return }
            var data: Data?
            if address.hasPrefix("data:"), let comma = address.firstIndex(of: ",") { data = Data(base64Encoded: String(address[address.index(after: comma)...]), options: .ignoreUnknownCharacters) }
            else if let url = URL(string: address.replacing(regex: "^http://1906\\.usst", with: "https://1906.usst")) { data = try? await model.learning.download(url).data }
            image = data.flatMap(UIImage.init)
            failed = image == nil && !Task.isCancelled
        }
    }
}

/// 附件。下载后直接交给系统预览，Office、PDF、图片和视频都能看，也能从预览里分享出去。
struct UploadList: View {
    let uploads: [Upload]
    @EnvironmentObject private var model: AppModel
    @State private var busy: Int64?
    @State private var preview: URL?
    @State private var problem: String?

    var body: some View {
        ForEach(uploads) { upload in
            Button { open(upload) } label: {
                HStack(spacing: 10) {
                    Image(systemName: "doc").foregroundStyle(Ink.navyIcon)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(upload.name).font(.subheadline.weight(.medium)).foregroundStyle(Ink.text).lineLimit(2).multilineTextAlignment(.leading)
                        Text(upload.allowDownload ? Fmt.size(upload.size) : "\(Fmt.size(upload.size)) · 老师未开放下载").font(.footnote).foregroundStyle(Ink.muted)
                    }
                    Spacer(minLength: 6)
                    if busy == upload.id { ProgressView() } else { Image(systemName: "eye").foregroundStyle(Ink.muted) }
                }
                .padding(.horizontal, 12).padding(.vertical, 8).frame(minHeight: 48).background(Ink.well, in: RoundedRectangle(cornerRadius: Radius.inner, style: .continuous))
            }
            .buttonStyle(CardButton()).disabled(busy != nil || !upload.allowDownload)
        }
        .quickLookPreview($preview)
        if let problem { Text(problem).font(.footnote).foregroundStyle(Ink.signalText) }
    }

    private func open(_ upload: Upload) {
        busy = upload.id
        problem = nil
        Task {
            defer { busy = nil }
            do { preview = try Attachments.write(try await model.learning.file(upload), id: upload.id, name: upload.name) } catch { problem = model.explain(error) }
        }
    }
}
