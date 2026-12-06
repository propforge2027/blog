import SwiftUI
import UniformTypeIdentifiers

struct NowView: View {
    @EnvironmentObject private var store: BlogStore
    @Environment(\.colorScheme) private var scheme

    @State private var info = NowInfo()
    @State private var homeDraft = ""
    @State private var showImporter = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("在听", text: $info.listening, axis: .vertical)
                    TextField("在读", text: $info.reading, axis: .vertical)
                    TextField("在折腾", text: $info.building, axis: .vertical)
                    TextField("周末", text: $info.weekends, axis: .vertical)
                } header: {
                    Text("Now")
                } footer: {
                    Text(info.updated.isEmpty ? "更新日期会在保存时自动填写。" : "上次更新：\(info.updated)")
                }

                Section {
                    Picker("背景音乐", selection: $homeDraft) {
                        Text("不播放").tag("")
                        ForEach(store.allTracks) { track in
                            Text(track.title).tag(track.id)
                        }
                    }
                    Button {
                        showImporter = true
                    } label: {
                        Label("添加音乐文件", systemImage: "music.note.list")
                    }
                    .disabled(store.busy)
                    if !store.pendingTracks.isEmpty {
                        ForEach(store.pendingTracks) { item in
                            Label(item.title, systemImage: "waveform")
                        }
                        .onDelete { indexSet in
                            let removed = indexSet.map { store.pendingTracks[$0].id }
                            if removed.contains(homeDraft) { homeDraft = "" }
                            store.removePendingTracks(ids: Set(removed))
                        }
                    }
                } header: {
                    Text("网站音乐")
                } footer: {
                    Text("可一次选择多个文件，点「保存」后与 Now、背景音乐一起提交一次。左滑可移除待上传的文件。")
                }

                Section {
                    Button {
                        Task {
                            _ = await store.saveNow(info, homeMusic: homeDraft)
                        }
                    } label: {
                        Label("保存", systemImage: "checkmark.circle")
                    }
                    .disabled(store.busy)
                } footer: {
                    Text("保存后约 1–2 分钟生效。")
                }
            }
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.background(scheme))
            .navigationTitle("Now")
            .task {
                if store.nowInfo.updated.isEmpty {
                    await store.loadNow()
                }
                await store.loadTracks()
                info = store.nowInfo
                homeDraft = store.homeMusic
            }
            .refreshable {
                await store.loadNow()
                await store.loadTracks()
                info = store.nowInfo
                homeDraft = store.homeMusic
            }
            .onChange(of: store.nowInfo) { _, newValue in
                info = newValue
            }
            .onChange(of: store.homeMusic) { _, newValue in
                homeDraft = newValue
            }
            .fileImporter(
                isPresented: $showImporter,
                allowedContentTypes: [.audio],
                allowsMultipleSelection: true
            ) { result in
                handleMusicFiles(result)
            }
            .overlay {
                if store.busy { BusyOverlay() }
            }
            .storeFeedback()
        }
    }

    private func handleMusicFiles(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            store.errorMessage = error.localizedDescription
        case .success(let urls):
            guard !urls.isEmpty else { return }
            var uploads: [TrackUpload] = []
            for url in urls {
                let accessing = url.startAccessingSecurityScopedResource()
                defer { if accessing { url.stopAccessingSecurityScopedResource() } }
                guard let data = try? Data(contentsOf: url) else {
                    store.errorMessage = "读取「\(url.lastPathComponent)」失败"
                    return
                }
                uploads.append(TrackUpload(data: data, fileName: url.lastPathComponent))
            }
            _ = store.stageTracks(uploads)
        }
    }
}
