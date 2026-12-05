import Foundation
import SwiftUI

@MainActor
final class BlogStore: ObservableObject {
    @Published var settings = AppSettings()
    @Published var token = ""
    @Published var posts: [PostSummary] = []
    @Published var drafts: [PostDraft] = []
    @Published var notes: [NoteItem] = []
    @Published var nowInfo = NowInfo()
    @Published var tracks: [Track] = []
    @Published var busy = false
    @Published var errorMessage: String?
    @Published var toast: String?
    @Published var connectionStatus: String?

    private var notesRaw = ""
    private var notesSha = ""
    private var nowRaw = ""
    private var nowSha = ""
    private var busyDepth = 0

    private static let settingsKey = "app-settings"

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.settingsKey),
           let saved = try? JSONDecoder().decode(AppSettings.self, from: data) {
            settings = saved
        }
        token = Keychain.loadToken()
        drafts = DraftStore.load()
    }

    var isConfigured: Bool { !token.isEmpty }

    private var client: GitHubClient? {
        guard !token.isEmpty else { return nil }
        return GitHubClient(token: token, owner: settings.owner, repo: settings.repo, branch: settings.branch)
    }

    // MARK: - 设置

    func saveSettings() {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: Self.settingsKey)
        }
        connectionStatus = nil
    }

    func saveToken(_ value: String) {
        token = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if token.isEmpty {
            Keychain.deleteToken()
        } else {
            Keychain.saveToken(token)
        }
        connectionStatus = nil
    }

    func testConnection() async {
        guard let client else {
            errorMessage = GitHubError.missingToken.localizedDescription
            return
        }
        begin()
        defer { end() }
        do {
            let info = try await client.repoInfo()
            if info.permissions?.push == true {
                connectionStatus = "已连接 \(info.fullName)，可读写"
            } else {
                connectionStatus = "已连接 \(info.fullName)，但这个 Token 没有内容写权限"
            }
        } catch {
            connectionStatus = nil
            errorMessage = message(for: error)
        }
    }

    // MARK: - 加载

    func refreshAll() async {
        guard isConfigured else { return }
        begin()
        defer { end() }
        await loadPosts()
        await loadNotes()
        await loadNow()
        await loadTracks()
    }

    func refreshPosts() async {
        guard isConfigured else { return }
        begin()
        defer { end() }
        await loadPosts()
    }

    private func loadPosts() async {
        guard let client else { return }
        do {
            let entries = try await client.listDirectory("content/posts")
            var result: [PostSummary] = []
            for entry in entries where entry.type == "file" && entry.name.hasSuffix(".md") {
                guard let file = try await client.getFile(entry.path) else { continue }
                let front = FrontMatter(markdown: file.content)
                let fallbackSlug = (entry.name as NSString).deletingPathExtension
                let slug = front.string("slug").isEmpty ? fallbackSlug : front.string("slug")
                let title = front.string("title").isEmpty ? fallbackSlug : front.string("title")
                result.append(PostSummary(
                    path: entry.path,
                    slug: slug,
                    title: title,
                    subtitle: front.string("subtitle"),
                    date: PostDate.parse(front.string("date")),
                    lang: front.string("lang").isEmpty ? "zh" : front.string("lang"),
                    summary: front.string("summary"),
                    sha: entry.sha,
                    isDraft: front.bool("draft")
                ))
            }
            posts = result.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
        } catch {
            errorMessage = message(for: error)
        }
    }

    func loadNotes() async {
        guard let client else { return }
        begin()
        defer { end() }
        do {
            guard let file = try await client.getFile("content/notes/notes.yaml") else { return }
            notesRaw = file.content
            notesSha = file.sha
            notes = YamlText.parseNotes(file.content)
        } catch {
            errorMessage = message(for: error)
        }
    }

    func loadNow() async {
        guard let client else { return }
        begin()
        defer { end() }
        do {
            guard let file = try await client.getFile("content/now.yaml") else { return }
            nowRaw = file.content
            nowSha = file.sha
            nowInfo = YamlText.parseNow(file.content)
        } catch {
            errorMessage = message(for: error)
        }
    }

    func loadTracks() async {
        guard let client else { return }
        do {
            guard let file = try await client.getFile("content/music.yaml") else { return }
            tracks = YamlText.parseTracks(file.content)
        } catch {
            errorMessage = message(for: error)
        }
    }

    // MARK: - 文章

    func loadDraft(for post: PostSummary) async -> PostDraft? {
        guard let client else { return nil }
        begin()
        defer { end() }
        do {
            guard let file = try await client.getFile(post.path) else { return nil }
            return PostDraft(remotePath: post.path, sha: file.sha, markdown: file.content)
        } catch {
            errorMessage = message(for: error)
            return nil
        }
    }

    func makeNewDraft() -> PostDraft {
        var draft = PostDraft()
        draft.date = Date()
        draft.music = tracks.first(where: { $0.id == "小红花" })?.id ?? ""
        return draft
    }

    func saveDraft(_ draft: PostDraft, notify: Bool = true) {
        var copy = draft
        if copy.slug.trimmingCharacters(in: .whitespaces).isEmpty {
            copy.slug = Slug.make(
                from: copy.title,
                date: copy.date,
                existing: Set(posts.map(\.slug))
            )
        }
        DraftStore.save(copy)
        drafts = DraftStore.load()
        if notify { toast = "草稿已保存" }
    }

    func deleteDraft(_ draft: PostDraft) {
        DraftStore.delete(draft.id)
        drafts = DraftStore.load()
    }

    func publish(_ draft: PostDraft) async -> Bool {
        guard let client else {
            errorMessage = GitHubError.missingToken.localizedDescription
            return false
        }
        guard !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorMessage = "标题不能为空"
            return false
        }

        begin()
        defer { end() }

        var working = draft
        var slug = sanitizeSlug(working.slug)
        if slug.isEmpty {
            slug = Slug.make(from: working.title, date: working.date, existing: Set(posts.map(\.slug)))
        }
        working.slug = slug

        if working.remotePath == nil, posts.contains(where: { $0.slug == slug }) {
            errorMessage = "已经有一篇 slug 为 \(slug) 的文章，请换一个"
            return false
        }

        let path = working.remotePath ?? "content/posts/\(slug).md"
        let isUpdate = working.remotePath != nil
        let commitMessage = isUpdate ? "post: 更新《\(working.title)》" : "post: \(working.title)"

        do {
            _ = try await client.putFile(
                path: path,
                data: Data(working.markdown.utf8),
                message: commitMessage,
                sha: working.remoteSha
            )
            DraftStore.delete(working.id)
            drafts = DraftStore.load()
            await loadPosts()
            toast = working.isHugoDraft
                ? "已作为草稿推送，线上暂不显示"
                : "已提交，约 1–2 分钟后上线"
            return true
        } catch {
            errorMessage = message(for: error)
            return false
        }
    }

    func deletePost(_ post: PostSummary) async -> Bool {
        guard let client else {
            errorMessage = GitHubError.missingToken.localizedDescription
            return false
        }
        begin()
        defer { end() }
        let commitMessage = "post: 删除《\(post.title)》"
        do {
            do {
                try await client.deleteFile(path: post.path, sha: post.sha, message: commitMessage)
            } catch GitHubError.conflict {
                guard let file = try await client.getFile(post.path) else {
                    throw GitHubError.conflict("文件已经不存在，刷新列表即可")
                }
                try await client.deleteFile(path: post.path, sha: file.sha, message: commitMessage)
            }
            posts.removeAll { $0.path == post.path }
            toast = "文章已删除"
            return true
        } catch {
            errorMessage = message(for: error)
            return false
        }
    }

    // MARK: - 碎念

    func addNote(text: String, lang: String, place: String) async -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = "内容不能为空"
            return false
        }
        guard let client else {
            errorMessage = GitHubError.missingToken.localizedDescription
            return false
        }
        begin()
        defer { end() }

        let today = PostDate.today()
        let time = PostDate.nowTime()
        let content = YamlText.prependNote(
            date: today,
            time: time,
            lang: lang,
            place: place,
            text: trimmed,
            to: notesRaw
        )
        do {
            _ = try await client.putFile(
                path: "content/notes/notes.yaml",
                data: Data(content.utf8),
                message: "note: \(today) \(time)",
                sha: notesSha.isEmpty ? nil : notesSha
            )
            notesRaw = content
            notes = YamlText.parseNotes(content)
            await loadNotes()
            toast = "碎念已发布"
            return true
        } catch {
            errorMessage = message(for: error)
            return false
        }
    }

    func deleteNote(_ note: NoteItem) async -> Bool {
        guard let client else {
            errorMessage = GitHubError.missingToken.localizedDescription
            return false
        }
        begin()
        defer { end() }
        do {
            guard let file = try await client.getFile("content/notes/notes.yaml") else { return false }
            let items = YamlText.parseNotes(file.content)
            guard let target = items.first(where: { $0.date == note.date && $0.text == note.text }),
                  let range = target.lineRange else {
                errorMessage = "这条碎念已经不在文件里了，请刷新"
                return false
            }
            let content = YamlText.deleteLines(file.content, range: range)
            _ = try await client.putFile(
                path: "content/notes/notes.yaml",
                data: Data(content.utf8),
                message: "note: 删除一条",
                sha: file.sha
            )
            notesRaw = content
            notes = YamlText.parseNotes(content)
            await loadNotes()
            toast = "碎念已删除"
            return true
        } catch {
            errorMessage = message(for: error)
            return false
        }
    }

    // MARK: - Now

    func saveNow(_ info: NowInfo) async -> Bool {
        guard let client else {
            errorMessage = GitHubError.missingToken.localizedDescription
            return false
        }
        begin()
        defer { end() }

        var updated = info
        updated.updated = PostDate.today()
        do {
            let raw = nowRaw.isEmpty ? "updated: \"\"\n" : nowRaw
            let content = YamlText.applyNow(updated, to: raw)
            _ = try await client.putFile(
                path: "content/now.yaml",
                data: Data(content.utf8),
                message: "now: 更新近况",
                sha: nowSha.isEmpty ? nil : nowSha
            )
            nowRaw = content
            nowInfo = updated
            await loadNow()
            toast = "近况已更新"
            return true
        } catch {
            errorMessage = message(for: error)
            return false
        }
    }

    // MARK: - 图片

    func uploadImage(_ data: Data, fileExtension: String) async -> String? {
        guard let client else {
            errorMessage = GitHubError.missingToken.localizedDescription
            return nil
        }
        begin()
        defer { end() }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let suffix = String(UUID().uuidString.prefix(4)).lowercased()
        let ext = fileExtension.isEmpty ? "jpg" : fileExtension.lowercased()
        let name = "\(formatter.string(from: Date()))-\(suffix).\(ext)"

        do {
            _ = try await client.putFile(
                path: "static/img/\(name)",
                data: data,
                message: "img: \(name)",
                sha: nil
            )
            return "/img/\(name)"
        } catch {
            errorMessage = message(for: error)
            return nil
        }
    }

    // MARK: - 辅助

    private func sanitizeSlug(_ raw: String) -> String {
        let mapped = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines).map { character -> Character in
            let isASCII = character.unicodeScalars.allSatisfy { $0.isASCII }
            if isASCII, character.isLetter || character.isNumber || character == "-" {
                return character
            }
            return "-"
        }
        var slug = String(mapped)
        while slug.contains("--") {
            slug = slug.replacingOccurrences(of: "--", with: "-")
        }
        return slug.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }

    private func message(for error: Error) -> String {
        if let localized = error as? LocalizedError, let description = localized.errorDescription {
            return description
        }
        return error.localizedDescription
    }

    private func begin() {
        busyDepth += 1
        busy = true
    }

    private func end() {
        busyDepth = max(0, busyDepth - 1)
        busy = busyDepth > 0
    }
}
