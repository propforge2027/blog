import SwiftUI

struct NowView: View {
    @EnvironmentObject private var store: BlogStore
    @Environment(\.colorScheme) private var scheme

    @State private var info = NowInfo()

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
                    Button {
                        Task { _ = await store.saveNow(info) }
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
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { UIApplication.endEditing() }
                }
            }
            .task {
                if store.nowInfo.updated.isEmpty {
                    await store.loadNow()
                }
                info = store.nowInfo
            }
            .onChange(of: store.nowInfo) { _, newValue in
                info = newValue
            }
            .overlay {
                if store.busy { BusyOverlay() }
            }
            .storeFeedback()
        }
    }
}
