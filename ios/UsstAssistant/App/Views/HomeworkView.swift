import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct HomeworkView: View {
    let id: Int64, title: String, courseName: String
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Loader { try await model.learning.homework(id, courseName: courseName, user: model.profile?.id ?? 0) } content: { work, reload in
            VStack(alignment: .leading, spacing: 10) {
                Text(work.activity.title).font(.title3.weight(.bold)).foregroundStyle(Ink.text)
                if !courseName.isEmpty { Text(courseName).font(.subheadline).foregroundStyle(Ink.muted) }
                if let end = work.activity.deadline {
                    HStack {
                        Text("截止 \(Fmt.short(end, now: model.now))").font(.subheadline.weight(.semibold)).monospacedDigit()
                        Spacer()
                        if let left = Fmt.remaining(end, now: model.now) { Badge(text: left.text, ink: left.urgent || left.overdue ? Ink.signalText : Ink.muted, fill: left.urgent || left.overdue ? Ink.signalSoft : Ink.well) }
                    }
                }
                RichText(html: work.activity.description)
                UploadList(uploads: work.activity.uploads)
            }
            .card()
            let sent = work.submissions.filter { !$0.isDraft }
            if !sent.isEmpty { SectionTitle(title: "已提交", detail: "\(sent.count) 次") }
            ForEach(sent) { SubmissionCard(item: $0, reload: reload) }
            if work.activity.canSubmitInApp { SubmitForm(activity: work.activity, draft: work.submissions.first(where: \.isDraft), reload: reload) } else {
                Notice(text: why(work.activity))
                NavigationLink("打开学校网页") { SchoolPage(title: title, address: LearningAPI.courseURL(work.activity.courseId)) }.buttonStyle(SoftButton())
            }
        }
        .navigationTitle("作业").navigationBarTitleDisplayMode(.inline)
    }

    private func why(_ activity: Activity) -> String {
        if activity.isClosed || activity.isLocked { return "作业已关闭，不能再提交。" }
        if activity.submitByGroup { return "这是小组作业，请在学校网页提交。" }
        if activity.userSubmitCount > 0 { return "老师没有开放重新提交，或提交次数已用完。" }
        return "这种作业需要在学校网页完成。"
    }
}

private struct SubmissionCard: View {
    let item: Submission
    let reload: () async -> Void
    @EnvironmentObject private var model: AppModel
    @State private var asking = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(Fmt.short(item.submittedAt, now: model.now).or("已提交")).font(.subheadline).monospacedDigit().foregroundStyle(Ink.muted)
                Spacer()
                Badge(text: item.score.map { "\($0) 分" } ?? "未评分", ink: item.score == nil ? Ink.muted : Ink.accent, fill: item.score == nil ? Ink.well : Ink.accentSoft)
            }
            RichText(html: item.comment)
            UploadList(uploads: item.uploads)
            if let note = item.teacherComment { Text("老师评语：\(Fmt.plain(note))").font(.subheadline).foregroundStyle(Ink.text) }
            if item.canRetract { Button("撤回为草稿") { asking = true }.font(.subheadline.weight(.semibold)).foregroundStyle(Ink.accent).frame(minHeight: 44) }
        }
        .card(14)
        .confirmationDialog("撤回这次提交？", isPresented: $asking, titleVisibility: .visible) {
            Button("撤回") { Task { do { model.toast = try await model.learning.retract(item.id); await reload() } catch { model.toast = model.explain(error) } } }
        } message: { Text("撤回后老师看不到这份作业，需要在截止前重新提交。") }
    }
}

private struct SubmitForm: View {
    let activity: Activity
    let draft: Submission?
    let reload: () async -> Void
    @EnvironmentObject private var model: AppModel
    @State private var text = ""
    @State private var files: [Upload] = []
    @State private var photos: [PhotosPickerItem] = []
    @State private var importing = false
    @State private var working = ""
    @State private var problem: String?
    @State private var asking = false
    @State private var loaded = false
    @FocusState private var typing: Bool

    private var empty: Bool { text.isBlank && files.isEmpty }

    var body: some View {
        SectionTitle(title: draft == nil ? "提交作业" : "继续编辑草稿")
        VStack(alignment: .leading, spacing: 12) {
            TextField("写下作业内容", text: $text, axis: .vertical).lineLimit(5...16).focused($typing)
                .padding(12).background(Ink.well, in: RoundedRectangle(cornerRadius: Radius.inner, style: .continuous))
            ForEach(files) { file in
                HStack {
                    Image(systemName: "paperclip").foregroundStyle(Ink.muted)
                    Text(file.name).font(.subheadline).foregroundStyle(Ink.text).lineLimit(1)
                    Spacer()
                    Button { files.removeAll { $0.id == file.id } } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Ink.muted).frame(width: 44, height: 44) }.accessibilityLabel("移除 \(file.name)")
                }
            }
            HStack(spacing: 10) {
                PhotosPicker(selection: $photos, maxSelectionCount: 9, matching: .images) { Label("照片", systemImage: "photo") }.buttonStyle(SoftButton())
                Button { importing = true } label: { Label("文件", systemImage: "folder") }.buttonStyle(SoftButton())
            }
            if !working.isEmpty { HStack(spacing: 8) { ProgressView(); Text(working).font(.subheadline).foregroundStyle(Ink.muted) } }
            if let problem { Notice(text: problem) }
            Button("提交作业") { typing = false; asking = true }.buttonStyle(FilledButton()).disabled(empty)
            Button("存为草稿") { send(asDraft: true) }.buttonStyle(SoftButton()).disabled(empty)
        }
        .disabled(!working.isEmpty).card(14)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            if let draft { text = Fmt.plain(draft.comment); files = draft.uploads }
        }
        .onChange(of: photos) { _, items in if !items.isEmpty { photos = []; Task { await add(items) } } }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): Task { await add(urls) }
            case .failure: problem = "没有读到所选文件"
            }
        }
        .confirmationDialog("提交“\(activity.title)”？", isPresented: $asking, titleVisibility: .visible) {
            Button("确认提交") { send(asDraft: false) }
        } message: { Text(files.isEmpty ? "将提交文字内容。" : "将提交文字内容和 \(files.count) 个附件。") }
    }

    private func add(_ items: [PhotosPickerItem]) async {
        for (index, item) in items.enumerated() {
            guard let data = try? await item.loadTransferable(type: Data.self) else { problem = "有照片没有读取出来"; continue }
            let type = item.supportedContentTypes.first { $0.conforms(to: .image) } ?? .jpeg
            await upload(data, name: "照片-\(Int(Date().timeIntervalSince1970))-\(index + 1).\(type.preferredFilenameExtension ?? "jpg")", type: type.preferredMIMEType ?? "image/jpeg")
        }
    }

    private func add(_ urls: [URL]) async {
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { problem = "没有读到 \(url.lastPathComponent)"; continue }
            await upload(data, name: url.lastPathComponent, type: UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream")
        }
    }

    private func upload(_ data: Data, name: String, type: String) async {
        working = "正在上传 \(name)…"
        problem = nil
        defer { working = "" }
        do { files.append(try await model.learning.upload(data, name: name, type: type)) } catch { problem = model.explain(error) }
    }

    private func send(asDraft: Bool) {
        typing = false
        working = asDraft ? "正在保存草稿…" : "正在提交…"
        problem = nil
        Task {
            defer { working = "" }
            do {
                model.toast = try await model.learning.submit(activity, comment: text, uploads: files.map(\.id), asDraft: asDraft, draft: draft?.id)
                await reload()
                if !asDraft { text = ""; files = []; await model.refreshLearning(quiet: true) }
            } catch { problem = model.explain(error) }
        }
    }
}
