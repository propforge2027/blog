import SwiftUI

struct RootView: View {
    @EnvironmentObject private var store: BlogStore
    @State private var selection = 0
    @State private var didLoad = false

    var body: some View {
        TabView(selection: $selection) {
            PostListView()
                .tabItem { Label("文章", systemImage: "doc.text") }
                .tag(0)

            NotesView()
                .tabItem { Label("碎念", systemImage: "text.bubble") }
                .tag(1)

            NowView()
                .tabItem { Label("Now", systemImage: "hourglass") }
                .tag(2)

            SettingsView()
                .tabItem { Label("设置", systemImage: "gearshape") }
                .tag(3)
        }
        .tint(Color.accent)
        .task {
            guard !didLoad else { return }
            didLoad = true
            if store.isConfigured {
                await store.refreshAll()
            } else {
                selection = 3
            }
        }
    }
}
