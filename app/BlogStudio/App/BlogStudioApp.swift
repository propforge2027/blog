import SwiftUI

@main
struct BlogStudioApp: App {
    @StateObject private var store = BlogStore()

    init() {
        URLCache.shared = URLCache(
            memoryCapacity: 64 * 1024 * 1024,
            diskCapacity: 512 * 1024 * 1024,
            diskPath: "blog-image-cache"
        )
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .tint(Color.accent)
        }
    }
}
