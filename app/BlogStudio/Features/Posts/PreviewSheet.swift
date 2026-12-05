import SwiftUI
import WebKit

struct PreviewSheet: View {
    let draft: PostDraft
    let baseURL: URL

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            MarkdownPreview(draft: draft, baseURL: baseURL, dark: scheme == .dark)
                .background(Theme.background(scheme))
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle("预览")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { dismiss() }
                    }
                }
        }
    }
}

struct MarkdownPreview: UIViewRepresentable {
    let draft: PostDraft
    let baseURL: URL
    let dark: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(dark: dark)
    }

    func makeUIView(context: Context) -> WKWebView {
        let webView = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        load(webView, context: context)
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        if context.coordinator.dark != dark {
            context.coordinator.dark = dark
            load(webView, context: context)
        }
    }

    private func load(_ webView: WKWebView, context: Context) {
        let html = MarkdownRenderer.html(for: draft, dark: dark)
        webView.loadHTMLString(html, baseURL: baseURL)
    }

    final class Coordinator {
        var dark: Bool

        init(dark: Bool) {
            self.dark = dark
        }
    }
}
