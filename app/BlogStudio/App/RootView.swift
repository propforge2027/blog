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

            AlbumsView()
                .tabItem { Label("相册", systemImage: "photo.on.rectangle.angled") }
                .tag(2)

            NowView()
                .tabItem { Label("Now", systemImage: "hourglass") }
                .tag(3)

            SettingsView()
                .tabItem { Label("设置", systemImage: "gearshape") }
                .tag(4)
        }
        .tint(Color.accent)
        .task {
            guard !didLoad else { return }
            didLoad = true
            if store.isConfigured {
                await store.refreshAll()
            } else {
                selection = 4
            }
        }
    }
}
