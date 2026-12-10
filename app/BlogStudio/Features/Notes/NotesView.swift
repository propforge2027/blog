import SwiftUI
import Combine
import PhotosUI

struct NotesView: View {
    @EnvironmentObject private var store: BlogStore
    @Environment(\.colorScheme) private var scheme

    @State private var composing = false
    @State private var deleteTarget: NoteItem?
    @State private var showDeleteConfirm = false
    @State private var viewer: NoteViewerTarget?

    private struct NoteViewerTarget: Identifiable {
        let id = UUID()
        let photos: [AlbumPhoto]
        let index: Int
    }

    var body: some View {
        NavigationStack {
            Group {
                if store.notes.isEmpty {
                    EmptyStateView(
                        icon: "text.bubble",
                        title: "还没有碎念",
                        subtitle: "点右上角，记一条此刻的想法。"
                    )
                } else {
                    List {
                        ForEach(groups) { group in
                            Section {
                                ForEach(group.items) { note in
                                    noteRow(note)
                                        .swipeActions {
                                            Button(role: .destructive) {
                                                deleteTarget = note
                                                showDeleteConfirm = true
                                            } label: {
                                                Label("删除", systemImage: "trash")
                                            }
                                        }
                                }
                            } header: {
                                Text(group.title)
                                    .textCase(nil)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Theme.secondary(scheme))
                            }
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .refreshable { await store.loadNotes() }
                    .overlay {
                        if store.busy { BusyOverlay() }
                    }
                }
            }
            .background(Theme.background(scheme).ignoresSafeArea())
            .navigationTitle("碎念")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        composing = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .disabled(!store.isConfigured)
                }
            }
            .sheet(isPresented: $composing) {
                NoteComposerView()
            }
            .sheet(item: $viewer) { target in
                PhotoViewerView(photos: target.photos, initialIndex: target.index, canDelete: false)
            }
            .confirmationDialog(
                "删除这条碎念？",
                isPresented: $showDeleteConfirm,
                presenting: deleteTarget
            ) { note in
                Button("删除", role: .destructive) {
                    Task { _ = await store.deleteNote(note) }
                }
                Button("取消", role: .cancel) {}
            } message: { _ in
                Text("会从 notes.yaml 中移除这一条，并触发重新构建。")
            }
            .task {
                if store.isConfigured && store.notes.isEmpty {
                    await store.loadNotes()
                }
            }
            .storeFeedback()
        }
    }

    private struct NoteGroup: Identifiable {
        let id: String
        let title: String
        let items: [NoteItem]
    }

    private var groups: [NoteGroup] {
        let parse = DateFormatter()
        parse.locale = Locale(identifier: "en_US_POSIX")
        parse.dateFormat = "yyyy-MM-dd"

        let display = DateFormatter()
        display.locale = Locale(identifier: "zh_CN")
        display.dateFormat = "yyyy · MM"

        var order: [String] = []
        var buckets: [String: [NoteItem]] = [:]
        for note in store.notes {
            let key: String
            if let date = parse.date(from: note.date) {
                key = display.string(from: date)
            } else {
                key = note.date.isEmpty ? "更早" : note.date
            }
            if buckets[key] == nil {
                buckets[key] = []
                order.append(key)
            }
            buckets[key]?.append(note)
        }
        return order.map { NoteGroup(id: $0, title: $0, items: buckets[$0] ?? []) }
    }

    private func noteRow(_ note: NoteItem) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(dayLabel(note.date))
                if !note.time.isEmpty {
                    Text(note.time)
                        .opacity(0.7)
                }
            }
            .font(.system(.caption, design: .monospaced))
            .foregroundStyle(Theme.secondary(scheme))
            .frame(width: 46, alignment: .leading)
            .padding(.top, 4)

            VStack(alignment: .leading, spacing: 6) {
                if !note.text.isEmpty {
                    Text(note.text)
                        .font(.system(.body, design: .serif))
                        .foregroundStyle(Theme.text(scheme))
                        .lineSpacing(3)
                }
                HStack(spacing: 8) {
                    if note.lang == "en" {
                        Text("EN")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color.accent)
                    }
                    if !note.place.isEmpty {
                        HStack(spacing: 4) {
                            Image(systemName: "location")
                                .font(.system(size: 9))
                            Text(note.place)
                                .font(.caption2)
                        }
                        .foregroundStyle(Theme.secondary(scheme))
                    }
                }
                if !note.images.isEmpty {
                    notePhotoGrid(note)
                        .padding(.top, 4)
                }
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    /// 碎念配图：单张按原始比例显示，多张按三列九宫格排列。
    @ViewBuilder
    private func notePhotoGrid(_ note: NoteItem) -> some View {
        let photos = note.images.map { AlbumPhoto(src: $0, date: note.date, caption: "") }
        if let photo = photos.first, photos.count == 1 {
            Button {
                viewer = NoteViewerTarget(photos: photos, index: 0)
            } label: {
                PhotoThumbnail(src: photo.src, contentMode: .fit)
                    .frame(maxWidth: 190, maxHeight: 260, alignment: .leading)
                    .background(Theme.surface(scheme))
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
        } else {
            // 与 Web 一致：2 张和 4 张两列，其余三列
            let columnCount = (photos.count == 2 || photos.count == 4) ? 2 : 3
            let cellHeight: CGFloat = columnCount == 2 ? 84 : 68
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: columnCount),
                spacing: 4
            ) {
                ForEach(Array(photos.enumerated()), id: \.offset) { offset, photo in
                    Button {
                        viewer = NoteViewerTarget(photos: photos, index: offset)
                    } label: {
                        PhotoThumbnail(src: photo.src, contentMode: .fill)
                            .frame(height: cellHeight)
                            .frame(maxWidth: .infinity)
                            .background(Theme.surface(scheme))
                            .clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: columnCount == 2 ? 172 : 220, alignment: .leading)
        }
    }

    private func dayLabel(_ raw: String) -> String {
        let parse = DateFormatter()
        parse.locale = Locale(identifier: "en_US_POSIX")
        parse.dateFormat = "yyyy-MM-dd"
        guard let date = parse.date(from: raw) else { return raw }

        let output = DateFormatter()
        output.dateFormat = "MM.dd"
        return output.string(from: date)
    }
}

struct NoteComposerView: View {
    @EnvironmentObject private var store: BlogStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    @State private var text = ""
    @State private var lang = "zh"
    @State private var place = ""
    @State private var autoFilledPlace = false
    @StateObject private var locator = LocationProvider()
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var images: [PhotoUpload] = []
    @State private var loadingImages = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $text)
                        .font(.system(.body, design: .serif))
                        .frame(minHeight: 180)
                } header: {
                    Text("内容 · \(text.count) 字")
                } footer: {
                    Text("新碎念会插到 notes.yaml 最上面，提交后约 1–2 分钟上线。")
                }

                Section {
                    if !images.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(Array(images.enumerated()), id: \.offset) { offset, upload in
                                    imageCell(upload, at: offset)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                    PhotosPicker(
                        selection: $pickerItems,
                        maxSelectionCount: max(1, 9 - images.count),
                        matching: .images
                    ) {
                        Label(images.isEmpty ? "添加图片" : "继续添加", systemImage: "photo.on.rectangle")
                    }
                    .disabled(images.count >= 9 || loadingImages)
                    if loadingImages {
                        ProgressView()
                    }
                } header: {
                    Text("图片 · \(images.count)/9")
                } footer: {
                    Text("最多 9 张，和碎念一起一次提交。")
                }

                Section {
                    Picker("语言", selection: $lang) {
                        Text("中文").tag("zh")
                        Text("English").tag("en")
                    }
                }

                Section {
                    HStack {
                        TextField("地点（可手动填写）", text: $place)
                            .textInputAutocapitalization(.never)
                        Button {
                            locator.requestLocation()
                        } label: {
                            if locator.isLocating {
                                ProgressView()
                            } else {
                                Image(systemName: "location")
                            }
                        }
                        .buttonStyle(.borderless)
                        .disabled(locator.isLocating)
                    }
                    if !locator.message.isEmpty {
                        Text(locator.message)
                            .font(.caption)
                            .foregroundStyle(Theme.secondary(scheme))
                    }
                } header: {
                    Text("地点")
                } footer: {
                    Text("发布时会自动带上当前时间；地点可自动定位，也可手动修改。")
                }
            }
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.background(scheme))
            .navigationTitle("新碎念")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("发布") {
                        Task {
                            if await store.addNote(text: text, lang: lang, place: place, images: images) {
                                dismiss()
                            }
                        }
                    }
                    .disabled(
                        (text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && images.isEmpty)
                        || store.busy || loadingImages
                    )
                }
            }
            .overlay {
                if store.busy { BusyOverlay() }
            }
            .task {
                locator.requestLocation()
            }
            .onReceive(locator.$place) { value in
                guard !value.isEmpty else { return }
                if place.isEmpty || autoFilledPlace {
                    place = value
                    autoFilledPlace = true
                }
            }
            .onChange(of: pickerItems) { _, items in
                loadPicked(items)
            }
            .storeFeedback()
        }
    }

    private func imageCell(_ upload: PhotoUpload, at offset: Int) -> some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if let ui = UIImage(data: upload.data) {
                    Image(uiImage: ui).resizable().scaledToFill()
                } else {
                    Theme.surface(scheme)
                }
            }
            .frame(width: 74, height: 74)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            Button {
                images.remove(at: offset)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(.white, .black.opacity(0.5))
            }
            .padding(3)
        }
    }

    @MainActor
    private func loadPicked(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        loadingImages = true
        Task {
            var loaded: [PhotoUpload] = []
            for item in items {
                guard let data = try? await item.loadTransferable(type: Data.self) else { continue }
                loaded.append(PhotoUpload(data: data, fileExtension: photoExtension(for: item, data: data)))
            }
            let room = max(0, 9 - images.count)
            images.append(contentsOf: loaded.prefix(room))
            pickerItems = []
            loadingImages = false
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
