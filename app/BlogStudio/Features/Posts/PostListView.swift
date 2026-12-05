import SwiftUI

struct PostListView: View {
    @EnvironmentObject private var store: BlogStore
    @Environment(\.colorScheme) private var scheme

    @State private var editing: PostDraft?
    @State private var deleteTarget: PostSummary?
    @State private var showDeleteConfirm = false
    @State private var opening = false

    var body: some View {
        NavigationStack {
            Group {
                if !store.isConfigured {
                    EmptyStateView(
                        icon: "key.horizontal",
                        title: "先配置 GitHub Token",
                        subtitle: "在「设置」里填入令牌，就能同步写文章了。"
                    )
                } else if store.posts.isEmpty && store.drafts.isEmpty {
                    EmptyStateView(
                        icon: "square.and.pencil",
                        title: "还没有文章",
                        subtitle: "点右上角开始写第一篇。"
                    )
                } else {
                    list
                }
            }
            .background(Theme.background(scheme).ignoresSafeArea())
            .navigationTitle("文章")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        editing = store.makeNewDraft()
                    } label: {
                        Image(systemName: "square.and.pencil")
                    }
                    .disabled(!store.isConfigured)
                }
            }
            .sheet(item: $editing) { draft in
                PostEditorView(draft: draft)
            }
            .confirmationDialog(
                "删除这篇文章？",
                isPresented: $showDeleteConfirm,
                presenting: deleteTarget
            ) { post in
                Button("删除《\(post.title)》", role: .destructive) {
                    Task { _ = await store.deletePost(post) }
                }
                Button("取消", role: .cancel) {}
            } message: { _ in
                Text("会从仓库删除文件并触发重新构建，无法撤销。")
            }
            .overlay {
                if opening {
                    BusyOverlay()
                }
            }
            .task {
                if store.isConfigured && store.posts.isEmpty {
                    await store.refreshPosts()
                }
            }
            .storeFeedback()
        }
    }

    private var list: some View {
        List {
            if !store.drafts.isEmpty {
                Section {
                    ForEach(store.drafts) { draft in
                        Button {
                            editing = draft
                        } label: {
                            draftRow(draft)
                        }
                        .buttonStyle(.plain)
                        .swipeActions {
                            Button(role: .destructive) {
                                store.deleteDraft(draft)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                } header: {
                    sectionHeader("本地草稿", count: store.drafts.count)
                }
            }

            Section {
                ForEach(store.posts) { post in
                    Button {
                        open(post)
                    } label: {
                        postRow(post)
                    }
                    .buttonStyle(.plain)
                    .swipeActions {
                        Button(role: .destructive) {
                            deleteTarget = post
                            showDeleteConfirm = true
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
                }
            } header: {
                sectionHeader("已发布", count: store.posts.count)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .refreshable {
            await store.refreshPosts()
        }
        .overlay {
            if store.busy && !opening {
                BusyOverlay()
            }
        }
    }

    private func open(_ post: PostSummary) {
        guard !opening else { return }
        opening = true
        Task {
            if let draft = await store.loadDraft(for: post) {
                editing = draft
            }
            opening = false
        }
    }

    private func postRow(_ post: PostSummary) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(post.title)
                    .font(.system(.headline, design: .serif))
                    .foregroundStyle(Theme.text(scheme))
                    .lineLimit(2)
                if post.isDraft {
                    badge("草稿")
                } else if post.lang == "en" {
                    badge("EN")
                }
            }
            if !post.subtitle.isEmpty {
                Text(post.subtitle)
                    .font(.system(.subheadline, design: .serif))
                    .foregroundStyle(Theme.secondary(scheme))
                    .lineLimit(1)
            }
            HStack(spacing: 8) {
                if let date = post.date {
                    Text(PostDate.day.string(from: date))
                }
                Text("·")
                Text(post.slug)
            }
            .font(.caption)
            .foregroundStyle(Theme.secondary(scheme))
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    private func draftRow(_ draft: PostDraft) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(draft.title.isEmpty ? "无标题草稿" : draft.title)
                    .font(.system(.headline, design: .serif))
                    .foregroundStyle(Theme.text(scheme))
                    .lineLimit(2)
                badge("未发布")
            }
            Text(draft.body.isEmpty ? "还没有写正文" : draft.body)
                .font(.footnote)
                .foregroundStyle(Theme.secondary(scheme))
                .lineLimit(2)
            Text("编辑于 \(draft.updatedAt.formatted(date: .abbreviated, time: .shortened))")
                .font(.caption2)
                .foregroundStyle(Theme.secondary(scheme))
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    private func badge(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.accent.opacity(0.1), in: Capsule())
            .foregroundStyle(Color.accent)
    }

    private func sectionHeader(_ title: String, count: Int) -> some View {
        HStack(spacing: 6) {
            Text(title)
            Text("\(count)")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(Theme.divider(scheme), in: Capsule())
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(Theme.secondary(scheme))
        .textCase(nil)
    }
}
