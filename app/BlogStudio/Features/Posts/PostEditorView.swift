import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import UIKit

struct PostEditorView: View {
    @EnvironmentObject private var store: BlogStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    @State private var draft: PostDraft
    @State private var bodySelection = NSRange(location: 0, length: 0)
    @State private var showPreview = false
    @State private var showPublishConfirm = false
    @State private var photoItem: PhotosPickerItem?
    @State private var didPublish = false
    @State private var showAlbumPicker = false

    init(draft: PostDraft) {
        _draft = State(initialValue: draft)
        _bodySelection = State(initialValue: NSRange(location: (draft.body as NSString).length, length: 0))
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
                        Picker("文章音乐", selection: $draft.music) {
                            Text("无").tag("")
                            ForEach(store.tracks) { track in
                                Text(track.title).tag(track.id)
                            }
                        }
                    }
                }

                Section {
                    MarkdownTextEditor(
                        text: $draft.body,
                        selection: $bodySelection,
                        textColor: Theme.text(scheme)
                    )
                    .frame(minHeight: 320)
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Label("从相册插入图片", systemImage: "photo.on.rectangle")
                    }
                    Button {
                        showAlbumPicker = true
                    } label: {
                        Label("从相册插入", systemImage: "rectangle.stack")
                    }
                } header: {
                    Text("正文 · \(draft.wordCount) 字")
                } footer: {
                    Text("本机照片按原图上传到 static/img/，不压缩、不转码；也可以直接从「相册」里已上传的照片插入。插入的 figure 短代码会追加到正文末尾。")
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
            .sheet(isPresented: $showAlbumPicker) {
                AlbumPhotoPickerView { photo in
                    insertAlbumPhoto(photo)
                }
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
            .task {
                if store.isConfigured {
                    await store.loadTracks()
                }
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

    private func insertAlbumPhoto(_ photo: AlbumPhoto) {
        insertFigure(src: photo.src, caption: photo.caption)
    }

    private func insertFigure(src: String, caption: String) {
        let safeCaption = caption.replacingOccurrences(of: "\"", with: "'")
        let snippet = "\n\n{{< figure src=\"\(src)\" alt=\"\" caption=\"\(safeCaption)\" >}}\n"
        let current = draft.body as NSString
        let location = min(max(0, bodySelection.location), current.length)
        draft.body = current.replacingCharacters(
            in: NSRange(location: location, length: 0),
            with: snippet
        )
        bodySelection = NSRange(location: location + (snippet as NSString).length, length: 0)
    }

    @MainActor
    private func handlePhoto(_ item: PhotosPickerItem?) {        guard let item else { return }
        Task {
            defer { photoItem = nil }
            guard let data = try? await item.loadTransferable(type: Data.self) else { return }
            let ext = photoExtension(for: item, data: data)
            if let path = await store.uploadImage(data, fileExtension: ext) {
                insertFigure(src: path, caption: "")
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

private struct AlbumPhotoPickerView: View {
    @EnvironmentObject private var store: BlogStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    let onPick: (AlbumPhoto) -> Void

    var body: some View {
        NavigationStack {
            Group {
                if store.allAlbums.isEmpty {
                    EmptyStateView(
                        icon: "rectangle.stack",
                        title: "还没有可用的相册",
                        subtitle: "先在「相册」里新建相册并上传照片，再回来插入。"
                    )
                } else {
                    List(store.allAlbums) { album in
                        NavigationLink {
                            AlbumPhotoGrid(album: album) { photo in
                                onPick(photo)
                                dismiss()
                            }
                        } label: {
                            HStack(spacing: 12) {
                                AsyncImage(url: coverURL(album)) { phase in
                                    if let image = phase.image {
                                        image.resizable().scaledToFill()
                                    } else {
                                        Rectangle().fill(Theme.surface(scheme))
                                    }
                                }
                                .frame(width: 44, height: 44)
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(album.title)
                                        .font(.system(.subheadline, design: .serif))
                                        .foregroundStyle(Theme.text(scheme))
                                    Text("\(album.photos.count) 张")
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(Theme.secondary(scheme))
                                }
                            }
                            .padding(.vertical, 3)
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background(scheme))
            .navigationTitle("从相册插入")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .task {
                if !store.albumsLoaded {
                    await store.refreshAlbums()
                }
            }
        }
    }

    private func coverURL(_ album: Album) -> URL? {
        guard let photo = album.photos.max(by: { $0.date < $1.date }) else { return nil }
        return store.imageURL(for: photo.src)
    }
}

private struct AlbumPhotoGrid: View {
    @EnvironmentObject private var store: BlogStore
    @Environment(\.colorScheme) private var scheme

    let album: Album
    let onPick: (AlbumPhoto) -> Void

    private var photos: [AlbumPhoto] {
        album.photos.sorted { $0.date > $1.date }
    }

    var body: some View {
        ScrollView {
            if photos.isEmpty {
                Text("这本相册还没有照片")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondary(scheme))
                    .padding(.top, 40)
            } else {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 96), spacing: 6)],
                    spacing: 6
                ) {
                    ForEach(photos) { photo in
                        Button {
                            onPick(photo)
                        } label: {
                            Rectangle()
                                .fill(Theme.surface(scheme))
                                .overlay {
                                    AsyncImage(url: store.imageURL(for: photo.src)) { phase in
                                        if let image = phase.image {
                                            image.resizable().scaledToFill()
                                        }
                                    }
                                    .clipped()
                                }
                                .aspectRatio(1, contentMode: .fit)
                                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background(scheme))
        .navigationTitle(album.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 带光标位置的 Markdown 编辑器，用于把图片插入到光标处。
private struct MarkdownTextEditor: UIViewRepresentable {
    @Binding var text: String
    @Binding var selection: NSRange
    let textColor: Color

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.delegate = context.coordinator
        view.backgroundColor = .clear
        view.font = UIFont.monospacedSystemFont(
            ofSize: UIFont.preferredFont(forTextStyle: .body).pointSize,
            weight: .regular
        )
        view.adjustsFontForContentSizeCategory = true
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.autocorrectionType = .no
        view.autocapitalizationType = .none
        view.textColor = UIColor(textColor)
        view.text = text
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        view.textColor = UIColor(textColor)
        if view.text != text {
            view.text = text
        }
        if context.coordinator.lastSelection != selection {
            let length = (view.text as NSString).length
            let location = min(max(0, selection.location), length)
            let maxLength = max(0, length - location)
            view.selectedRange = NSRange(
                location: location,
                length: min(max(0, selection.length), maxLength)
            )
            context.coordinator.lastSelection = selection
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: MarkdownTextEditor
        var lastSelection = NSRange(location: NSNotFound, length: 0)

        init(_ parent: MarkdownTextEditor) {
            self.parent = parent
        }

        func textViewDidChange(_ textView: UITextView) {
            parent.text = textView.text
            lastSelection = textView.selectedRange
            parent.selection = textView.selectedRange
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            let range = textView.selectedRange
            lastSelection = range
            parent.selection = range
        }
    }
}
