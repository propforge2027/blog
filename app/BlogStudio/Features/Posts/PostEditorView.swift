import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct PostEditorView: View {
    @EnvironmentObject private var store: BlogStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    @State private var draft: PostDraft
    @State private var showPreview = false
    @State private var showPublishConfirm = false
    @State private var photoItem: PhotosPickerItem?
    @State private var didPublish = false

    init(draft: PostDraft) {
        _draft = State(initialValue: draft)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("标题", text: $draft.title, axis: .vertical)
                        .font(.system(.title3, design: .serif))
                    TextField("副标题（可选）", text: $draft.subtitle, axis: .vertical)
                        .font(.system(.subheadline, design: .serif))
                }

                Section("文章信息") {
                    LabeledContent("Slug") {
                        HStack(spacing: 8) {
                            TextField("slug", text: $draft.slug)
                                .multilineTextAlignment(.trailing)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .disabled(!draft.isNew)
                            if draft.isNew {
                                Button("生成") {
                                    draft.slug = Slug.make(
                                        from: draft.title,
                                        date: draft.date,
                                        existing: Set(store.posts.map(\.slug))
                                    )
                                }
                                .font(.footnote)
                            }
                        }
                    }
                    DatePicker("日期", selection: $draft.date, displayedComponents: [.date, .hourAndMinute])
                    Picker("语言", selection: $draft.lang) {
                        Text("中文").tag("zh")
                        Text("English").tag("en")
                    }
                    TextField("摘要", text: $draft.summary, axis: .vertical)
                        .lineLimit(2...4)
                    TextField("标签，用逗号分隔", text: $draft.tags)
                    if !store.tracks.isEmpty {
                        Picker("背景音乐", selection: $draft.music) {
                            Text("无").tag("")
                            ForEach(store.tracks) { track in
                                Text(track.title).tag(track.id)
                            }
                        }
                    }
                }

                Section {
                    TextEditor(text: $draft.body)
                        .font(.system(.body, design: .monospaced))
                        .frame(minHeight: 320)
                        .scrollContentBackground(.hidden)
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Label("从相册插入图片", systemImage: "photo.on.rectangle")
                    }
                } header: {
                    Text("正文 · \(draft.wordCount) 字")
                } footer: {
                    Text("图片按原图上传到 static/img/，不压缩、不转码，并在正文末尾插入 figure 短代码。")
                }

                Section {
                    Toggle("作为 Hugo 草稿（线上暂不显示）", isOn: $draft.isHugoDraft)
                }

                Section {
                    Button {
                        store.saveDraft(draft)
                        dismiss()
                    } label: {
                        Label("保存为本地草稿", systemImage: "tray.and.arrow.down")
                    }
                    Button {
                        showPublishConfirm = true
                    } label: {
                        Label(draft.isNew ? "发布到博客" : "提交修改", systemImage: "paperplane")
                    }
                    .disabled(store.busy)
                }
            }
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.background(scheme))
            .navigationTitle(draft.isNew ? "新文章" : "编辑文章")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    ShareLink(item: draft.markdown) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    Button {
                        showPreview = true
                    } label: {
                        Image(systemName: "eye")
                    }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { UIApplication.endEditing() }
                }
            }
            .sheet(isPresented: $showPreview) {
                PreviewSheet(
                    draft: draft,
                    baseURL: MarkdownRenderer.baseURL(
                        owner: store.settings.owner,
                        repo: store.settings.repo,
                        branch: store.settings.branch
                    )
                )
            }
            .confirmationDialog(
                draft.isNew ? "确认发布？" : "确认提交修改？",
                isPresented: $showPublishConfirm,
                titleVisibility: .visible
            ) {
                Button(draft.isNew ? "发布" : "提交") {
                    Task {
                        if await store.publish(draft) {
                            didPublish = true
                            dismiss()
                        }
                    }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("提交到 \(store.settings.owner)/\(store.settings.repo)，约 1–2 分钟后上线。")
            }
            .onChange(of: photoItem) { _, item in
                handlePhoto(item)
            }
            .onDisappear {
                guard !didPublish, draft.isNew else { return }
                let hasTitle = !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                let hasBody = !draft.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                if hasTitle || hasBody {
                    store.saveDraft(draft, notify: false)
                }
            }
            .overlay {
                if store.busy {
                    BusyOverlay()
                }
            }
            .interactiveDismissDisabled(store.busy)
            .storeFeedback()
        }
    }

    @MainActor
    private func handlePhoto(_ item: PhotosPickerItem?) {
        guard let item else { return }
        Task {
            defer { photoItem = nil }
            guard let data = try? await item.loadTransferable(type: Data.self) else { return }
            let ext = photoExtension(for: item, data: data)
            if let path = await store.uploadImage(data, fileExtension: ext) {
                draft.body += "\n\n{{< figure src=\"\(path)\" alt=\"\" caption=\"\" >}}\n"
            }
        }
    }

    private func photoExtension(for item: PhotosPickerItem, data: Data) -> String {
        if let type = item.supportedContentTypes.first(where: { $0.conforms(to: .image) }) {
            if type.conforms(to: .heic) { return "heic" }
            if type.conforms(to: .png) { return "png" }
            if type.conforms(to: .jpeg) { return "jpg" }
        }
        if data.starts(with: [0xFF, 0xD8, 0xFF]) { return "jpg" }
        if data.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "png" }
        return "jpg"
    }
}
