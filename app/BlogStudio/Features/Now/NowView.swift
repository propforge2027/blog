import SwiftUI
import UniformTypeIdentifiers

struct NowView: View {
    @EnvironmentObject private var store: BlogStore
    @Environment(\.colorScheme) private var scheme

    @State private var info = NowInfo()
    @State private var homeDraft = ""
    @State private var showImporter = false
    @State private var uploadingMusic = false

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
                        ForEach(store.tracks) { track in
                            Text(track.title).tag(track.id)
                        }
                    }
                    Button {
                        showImporter = true
                    } label: {
                        if uploadingMusic {
                            Label("正在上传…", systemImage: "arrow.up.circle")
                        } else {
                            Label("添加音乐文件", systemImage: "music.note.list")
                        }
                    }
                    .disabled(store.busy || uploadingMusic)
                } header: {
                    Text("网站音乐")
                } footer: {
                    Text("选中的音乐作为全站默认背景音乐；上传后约 1–2 分钟可播放。")
                }

                Section {
                    Button {
                        Task {
                            if homeDraft != store.homeMusic {
                                _ = await store.setHomeMusic(homeDraft)
                            }
                            _ = await store.saveNow(info)
                        }
                    } label: {
                        Label("保存", systemImage: "checkmark.circle")
                    }
                    .disabled(store.busy)
                } footer: {
                    Text("保存后约 1–2 分钟首页生效。")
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
                allowsMultipleSelection: false
            ) { result in
                handleMusicFile(result)
            }
            .overlay {
                if store.busy { BusyOverlay() }
            }
            .storeFeedback()
        }
    }

    private func handleMusicFile(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            store.errorMessage = error.localizedDescription
        case .success(let urls):
            guard let url = urls.first else { return }
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else {
                store.errorMessage = "读取音频文件失败"
                return
            }
            uploadingMusic = true
            Task {
                _ = await store.uploadTrack(data: data, fileName: url.lastPathComponent)
                uploadingMusic = false
            }
        }
    }
}
