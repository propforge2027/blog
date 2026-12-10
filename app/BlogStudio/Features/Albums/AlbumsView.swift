import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct AlbumsView: View {
    @EnvironmentObject private var store: BlogStore
    @Environment(\.colorScheme) private var scheme

    @State private var creating = false
    @State private var deleteTarget: Album?
    @State private var showDeleteConfirm = false

    var body: some View {
        NavigationStack {
            Group {
                if !store.isConfigured {
                    EmptyStateView(
                        icon: "key.horizontal",
                        title: "先配置 GitHub Token",
                        subtitle: "在「设置」里填入令牌，就能管理相册了。"
                    )
                } else if !store.albumsLoaded {
                    if let error = store.albumsError {
                        EmptyStateView(
                            icon: "exclamationmark.icloud",
                            title: "相册没读出来",
                            subtitle: error,
                            actionTitle: "重新加载",
                            action: { Task { await store.refreshAlbums() } }
                        )
                    } else {
                        VStack(spacing: 12) {
                            ProgressView()
                            Text("正在读取相册…")
                                .font(.footnote)
                                .foregroundStyle(Theme.secondary(scheme))
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                } else if store.allAlbums.isEmpty {
                    EmptyStateView(
                        icon: "photo.on.rectangle.angled",
                        title: "还没有相册",
                        subtitle: store.albumsError ?? "点右上角新建一本，或者先往文章里插图。",
                        actionTitle: "重新加载",
                        action: { Task { await store.refreshAlbums() } }
                    )
                } else {
                    list
                }
            }
            .background(Theme.background(scheme).ignoresSafeArea())
            .navigationTitle("相册")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        creating = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .disabled(!store.isConfigured)
                }
            }
            .sheet(isPresented: $creating) {
                AlbumCreateView()
            }
            .confirmationDialog(
                "删除这本相册？",
                isPresented: $showDeleteConfirm,
                presenting: deleteTarget
            ) { album in
                Button("删除《\(album.title)》", role: .destructive) {
                    Task { _ = await store.deleteAlbum(album) }
                }
                Button("取消", role: .cancel) {}
            } message: { _ in
                Text("相册和相册里的所有照片会一起删除。")
            }
            .task {
                if store.isConfigured && !store.albumsLoaded {
                    await store.refreshAlbums()
                }
            }
            .storeFeedback()
        }
    }

    private var list: some View {
        List {
            if !store.articlePhotos.isEmpty {
                Section {
                    NavigationLink {
                        AlbumDetailView(albumID: BlogStore.articleAlbumID)
                    } label: {
                        albumRow(store.articleAlbum)
                    }
                } header: {
                    sectionHeader("来自文章")
                } footer: {
                    Text("由文章里的配图自动汇总，只能在 App 里查看。")
                        .font(.caption2)
                        .foregroundStyle(Theme.secondary(scheme))
                }
            }

            if !store.noteAlbum.photos.isEmpty {
                Section {
                    NavigationLink {
                        AlbumDetailView(albumID: BlogStore.noteAlbumID)
                    } label: {
                        albumRow(store.noteAlbum)
                    }
                } header: {
                    sectionHeader("来自碎念")
                } footer: {
                    Text("由碎念里的配图自动汇总，只能在 App 里查看。")
                        .font(.caption2)
                        .foregroundStyle(Theme.secondary(scheme))
                }
            }

            Section {
                ForEach(store.albums) { album in
                    NavigationLink {
                        AlbumDetailView(albumID: album.id)
                    } label: {
                        albumRow(album)
                    }
                    .swipeActions {
                        Button(role: .destructive) {
                            deleteTarget = album
                            showDeleteConfirm = true
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
                }
                if store.albums.isEmpty {
                    Text("还没有自建相册，点右上角 + 新建。")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondary(scheme))
                }
            } header: {
                sectionHeader("我的相册")
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .refreshable { await store.refreshAlbums() }
        .overlay {
            if store.busy { BusyOverlay() }
        }
    }

    private func albumRow(_ album: Album) -> some View {
        HStack(spacing: 12) {
            AlbumCover(src: cover(of: album)?.src, scheme: scheme)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(album.title)
                        .font(.system(.headline, design: .serif))
                        .foregroundStyle(Theme.text(scheme))
                        .lineLimit(1)
                    if album.isReadOnly {
                        Text("只读")
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.accent.opacity(0.1), in: Capsule())
                            .foregroundStyle(Color.accent)
                    }
                }
                Text("\(album.photos.count) 张")
                    .font(.caption)
                    .foregroundStyle(Theme.secondary(scheme))
                if !album.description.isEmpty {
                    Text(album.description)
                        .font(.caption2)
                        .foregroundStyle(Theme.secondary(scheme))
                        .lineLimit(1)
                }
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    private func cover(of album: Album) -> AlbumPhoto? {
        album.photos.max { $0.date < $1.date }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .textCase(nil)
            .font(.caption.weight(.semibold))
            .foregroundStyle(Theme.secondary(scheme))
    }
}

struct AlbumDetailView: View {
    @EnvironmentObject private var store: BlogStore
    @Environment(\.colorScheme) private var scheme

    let albumID: String

    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var viewer: ViewerTarget?
    @State private var removeTarget: AlbumPhoto?
    @State private var showRemoveConfirm = false
    @State private var uploading = false
    @State private var selecting = false
    @State private var selectedIDs: Set<String> = []
    @State private var showBatchDeleteConfirm = false

    private struct ViewerTarget: Identifiable {
        let photos: [AlbumPhoto]
        let index: Int
        let id = UUID()
    }

    private var album: Album? {
        store.allAlbums.first { $0.id == albumID }
    }

    private var photos: [AlbumPhoto] {
        (album?.photos ?? []).sorted { $0.date > $1.date }
    }

    var body: some View {
        ZStack {
            Theme.background(scheme).ignoresSafeArea()
            Group {
                if let album {
                    content(album)
                } else {
                    EmptyStateView(
                        icon: "photo.on.rectangle.angled",
                        title: "相册不存在",
                        subtitle: "可能已经被删除，返回列表刷新看看。"
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle(album?.title ?? "相册")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if selecting {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        selecting = false
                        selectedIDs.removeAll()
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .destructive) {
                        showBatchDeleteConfirm = true
                    } label: {
                        Text(selectedIDs.isEmpty ? "删除" : "删除（\(selectedIDs.count)）")
                    }
                    .disabled(selectedIDs.isEmpty || store.busy)
                }
            } else if let album, !album.isReadOnly {
                if !photos.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("选择") { selecting = true }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    PhotosPicker(
                        selection: $pickerItems,
                        maxSelectionCount: 30,
                        matching: .images
                    ) {
                        if uploading {
                            ProgressView()
                        } else {
                            Image(systemName: "plus")
                        }
                    }
                    .disabled(store.busy || uploading)
                }
            }
        }
        .onChange(of: pickerItems) { _, items in
            handlePicked(items)
        }
        .sheet(item: $viewer) { target in
            PhotoViewerView(
                photos: target.photos,
                initialIndex: target.index,
                canDelete: !(album?.isReadOnly ?? true),
                onDelete: { photo in
                    if let album {
                        Task { _ = await store.removePhoto(photo, from: album.id) }
                    }
                }
            )
        }
        .confirmationDialog(
            "删除这张照片？",
            isPresented: $showRemoveConfirm,
            presenting: removeTarget
        ) { photo in
            Button("删除", role: .destructive) {
                if let album {
                    Task { _ = await store.removePhoto(photo, from: album.id) }
                }
            }
            Button("取消", role: .cancel) {}
        } message: { _ in
            Text("会从相册移除，并删除仓库里的图片文件（若没有文章或其他相册在用）。")
        }
        .confirmationDialog(
            "删除选中的 \(selectedIDs.count) 张照片？",
            isPresented: $showBatchDeleteConfirm
        ) {
            Button("删除", role: .destructive) {
                let targets = photos.filter { selectedIDs.contains($0.id) }
                Task {
                    if await store.removePhotos(targets, from: albumID) {
                        selecting = false
                        selectedIDs.removeAll()
                    }
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("会从相册移除，并删除仓库里的图片文件（若没有文章或其他相册在用）。")
        }
        .overlay {
            if store.busy { BusyOverlay() }
        }
        .storeFeedback()
    }

    private func content(_ album: Album) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(album.photos.count) 张")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(Theme.secondary(scheme))
                    if album.isReadOnly {
                        Text("来自文章，只读")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(Theme.secondary(scheme))
                    }
                    Spacer(minLength: 0)
                }

                if !album.description.isEmpty {
                    Text(album.description)
                        .font(.footnote)
                        .foregroundStyle(Theme.secondary(scheme))
                        .padding(.top, 6)
                }

                if photos.isEmpty {
                    Text(album.isReadOnly ? "文章里还没有配图。" : "还没有照片，点右上角 + 上传。")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondary(scheme))
                        .padding(.top, 24)
                } else {
                    ForEach(monthGroups) { group in
                        Text(group.title)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(Theme.secondary(scheme))
                            .padding(.top, 26)
                            .padding(.bottom, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .overlay(alignment: .bottom) {
                                Rectangle()
                                    .fill(Theme.divider(scheme))
                                    .frame(height: 0.8)
                            }

                        LazyVGrid(
                            columns: [GridItem(.adaptive(minimum: 82), spacing: 6)],
                            spacing: 6
                        ) {
                            ForEach(group.photos) { photo in
                                Button {
                                    if selecting {
                                        if selectedIDs.contains(photo.id) {
                                            selectedIDs.remove(photo.id)
                                        } else {
                                            selectedIDs.insert(photo.id)
                                        }
                                    } else if let index = photos.firstIndex(of: photo) {
                                        viewer = ViewerTarget(photos: photos, index: index)
                                    }
                                } label: {
                                    Rectangle()
                                        .fill(Theme.surface(scheme))
                                        .overlay {
                                            PhotoThumbnail(src: photo.src, contentMode: .fill)
                                                .clipped()
                                        }
                                        .aspectRatio(1, contentMode: .fit)
                                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                                        .overlay(alignment: .topTrailing) {
                                            if selecting {
                                                ZStack {
                                                    Circle()
                                                        .fill(selectedIDs.contains(photo.id)
                                                              ? Color.accent
                                                              : Color.black.opacity(0.35))
                                                    if selectedIDs.contains(photo.id) {
                                                        Image(systemName: "checkmark")
                                                            .font(.system(size: 10, weight: .bold))
                                                            .foregroundStyle(.white)
                                                    }
                                                }
                                                .frame(width: 18, height: 18)
                                                .padding(5)
                                            }
                                        }
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    if !album.isReadOnly && !selecting {
                                        Button(role: .destructive) {
                                            removeTarget = photo
                                            showRemoveConfirm = true
                                        } label: {
                                            Label("删除照片", systemImage: "trash")
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.top, 12)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 40)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.background(scheme))
        .refreshable { await store.refreshAlbums() }
    }

    private struct AlbumMonth: Identifiable {
        let id: String
        let title: String
        let photos: [AlbumPhoto]
    }

    private var monthGroups: [AlbumMonth] {
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.dateFormat = "yyyy-MM-dd"

        let display = DateFormatter()
        display.locale = Locale(identifier: "zh_CN")
        display.dateFormat = "yyyy · MM"

        var order: [String] = []
        var buckets: [String: [AlbumPhoto]] = [:]
        for photo in photos {
            let key: String
            if let date = parser.date(from: photo.date) {
                key = display.string(from: date)
            } else {
                key = photo.date.isEmpty ? "更早" : photo.date
            }
            if buckets[key] == nil {
                buckets[key] = []
                order.append(key)
            }
            buckets[key]?.append(photo)
        }
        return order.map { AlbumMonth(id: $0, title: $0, photos: buckets[$0] ?? []) }
    }

    @MainActor
    private func handlePicked(_ items: [PhotosPickerItem]) {
        guard let album, !album.isReadOnly, !items.isEmpty else { return }
        uploading = true
        Task {
            var uploads: [PhotoUpload] = []
            for item in items {
                guard let data = try? await item.loadTransferable(type: Data.self) else { continue }
                uploads.append(PhotoUpload(data: data, fileExtension: photoExtension(for: item, data: data)))
            }
            if !uploads.isEmpty {
                _ = await store.addPhotos(uploads, to: album.id)
            }
            pickerItems = []
            uploading = false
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

struct AlbumCreateView: View {
    @EnvironmentObject private var store: BlogStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    @State private var title = ""
    @State private var description = ""
    @State private var albumID = ""

    private var trimmedTitle: String {
        title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canCreate: Bool {
        !trimmedTitle.isEmpty
            && !albumID.isEmpty
            && !store.albums.contains(where: { $0.id == albumID })
            && !store.busy
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("相册名", text: $title)
                    TextField("简介（可选）", text: $description, axis: .vertical)
                        .lineLimit(2...4)
                }

                Section {
                    LabeledContent("目录名") {
                        HStack(spacing: 8) {
                            TextField("river", text: $albumID)
                                .multilineTextAlignment(.trailing)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            if albumID.isEmpty {
                                Button("生成") {
                                    albumID = Slug.makeAlbum(
                                        from: title,
                                        existing: Set(store.albums.map(\.id))
                                    )
                                }
                                .font(.footnote)
                            }
                        }
                    }
                } footer: {
                    Text("用于相册链接锚点和图片目录 static/img/albums/\(albumID.isEmpty ? "…" : albumID)。只能用英文、数字和连字符。")
                }
            }
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.background(scheme))
            .navigationTitle("新建相册")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("创建") {
                        Task {
                            if await store.createAlbum(
                                title: title,
                                albumID: albumID,
                                description: description
                            ) {
                                dismiss()
                            }
                        }
                    }
                    .disabled(!canCreate)
                }
            }
            .overlay {
                if store.busy { BusyOverlay() }
            }
            .storeFeedback()
        }
    }
}

struct PhotoViewerView: View {
    let photos: [AlbumPhoto]
    let canDelete: Bool
    var onDelete: ((AlbumPhoto) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: BlogStore
    @State private var index: Int
    @State private var showDeleteConfirm = false

    init(
        photos: [AlbumPhoto],
        initialIndex: Int,
        canDelete: Bool,
        onDelete: ((AlbumPhoto) -> Void)? = nil
    ) {
        self.photos = photos
        self.canDelete = canDelete
        self.onDelete = onDelete
        _index = State(initialValue: initialIndex)
    }

    private var current: AlbumPhoto? {
        guard !photos.isEmpty else { return nil }
        return photos[min(max(index, 0), photos.count - 1)]
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                if photos.isEmpty {
                    Image(systemName: "photo")
                        .font(.system(size: 40, weight: .light))
                        .foregroundStyle(.white.opacity(0.4))
                } else {
                    TabView(selection: $index) {
                        ForEach(Array(photos.enumerated()), id: \.offset) { offset, photo in
                            page(photo).tag(offset)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))

                    if let photo = current, let caption = captionText(for: photo) {
                        VStack {
                            Spacer()
                            Text(caption)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.7))
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8)
                                .background(.black.opacity(0.35), in: Capsule())
                                .padding(.bottom, 24)
                        }
                        .allowsHitTesting(false)
                    }
                }
            }
            .navigationTitle(photos.isEmpty ? "" : "\(index + 1) / \(photos.count)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                if canDelete, !photos.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(role: .destructive) {
                            showDeleteConfirm = true
                        } label: {
                            Image(systemName: "trash")
                        }
                    }
                }
            }
            .confirmationDialog("删除这张照片？", isPresented: $showDeleteConfirm) {
                Button("删除", role: .destructive) {
                    if let photo = current { onDelete?(photo) }
                    dismiss()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("会从相册移除，并删除仓库里的图片文件（若没有文章或其他相册在用）。")
            }
            .onAppear { prefetch(around: index) }
            .onChange(of: index) { _, newValue in prefetch(around: newValue) }
        }
        .preferredColorScheme(.dark)
    }

    private func page(_ photo: AlbumPhoto) -> some View {
        ZStack {
            ProgressView().tint(.white)
            // 直接看 1600px 预览图，手机上足够清晰，不再等几 MB 的原图；
            // 预览图缺失时（刚上传还没构建）才回退原图。
            AsyncImage(url: store.previewURL(for: photo.src)) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFit()
                } else if phase.error != nil {
                    AsyncImage(url: store.imageURL(for: photo.src)) { fallback in
                        if let image = fallback.image {
                            image.resizable().scaledToFit()
                        } else if fallback.error != nil {
                            Image(systemName: "photo")
                                .font(.system(size: 40, weight: .light))
                                .foregroundStyle(.white.opacity(0.4))
                        }
                    }
                }
            }
        }
        .padding(12)
    }

    private func prefetch(around index: Int) {
        for offset in [-1, 1] {
            let target = index + offset
            guard photos.indices.contains(target),
                  let url = store.imageURL(for: photos[target].src) else { continue }
            var request = URLRequest(url: url)
            request.cachePolicy = .returnCacheDataElseLoad
            URLSession.shared.dataTask(with: request).resume()
        }
    }

    private func captionText(for photo: AlbumPhoto) -> String? {
        var parts: [String] = []
        if !photo.date.isEmpty { parts.append(shortDate(photo.date)) }
        if !photo.caption.isEmpty { parts.append(photo.caption) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func shortDate(_ raw: String) -> String {
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.dateFormat = "yyyy-MM-dd"
        guard let date = parser.date(from: raw) else { return raw }

        let output = DateFormatter()
        output.dateFormat = "MM.dd"
        return output.string(from: date)
    }
}

/// 相册缩略图：优先加载 /thumbs 下的小图，加载失败时回退原图。
struct PhotoThumbnail: View {
    let src: String
    var contentMode: ContentMode = .fill

    @EnvironmentObject private var store: BlogStore
    @State private var useOriginal = false

    var body: some View {
        AsyncImage(url: useOriginal ? store.imageURL(for: src) : store.thumbnailURL(for: src)) { phase in
            if let image = phase.image {
                image.resizable().aspectRatio(contentMode: contentMode)
            } else if phase.error != nil, !useOriginal {
                Color.clear.onAppear { useOriginal = true }
            }
        }
    }
}

private struct AlbumCover: View {
    let src: String?
    let scheme: ColorScheme

    var body: some View {
        ZStack {
            Rectangle().fill(Theme.surface(scheme))
            Image(systemName: "photo")
                .font(.system(size: 18, weight: .light))
                .foregroundStyle(Theme.secondary(scheme))
            if let src {
                PhotoThumbnail(src: src, contentMode: .fill)
            }
        }
        .frame(width: 64, height: 64)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Theme.divider(scheme), lineWidth: 0.8)
        )
    }
}

extension BlogStore {
    static let articleAlbumID = "article-photos"
    static let noteAlbumID = "note-photos"
}
