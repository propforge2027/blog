import SwiftUI

@main
struct BlogStudioApp: App {
    @StateObject private var store = BlogStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .tint(Color.accent)
        }
    }
}
