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
    @Published var homeMusic = ""
    @Published var albums: [Album] = []
    @Published var articlePhotos: [AlbumPhoto] = []
    @Published private(set) var albumsLoaded = false
    @Published var busy = false
    @Published var errorMessage: String?
    @Published var toast: String?
    @Published var connectionStatus: String?

    private var notesRaw = ""
    private var notesSha = ""
    private var nowRaw = ""
    private var nowSha = ""
    private var albumsRaw = ""
    private var albumsSha = ""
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
            homeMusic = YamlText.parseHome(file.content)
        } catch {
            errorMessage = message(for: error)
        }
    }

    func uploadTrack(data: Data, fileName: String) async -> Bool {
        guard let client else {
            errorMessage = GitHubError.missingToken.localizedDescription
            return false
        }
        guard !data.isEmpty else {
            errorMessage = "音频文件是空的"
            return false
        }
        let ext = (fileName as NSString).pathExtension.lowercased()
        let supported = ["mp3", "m4a", "aac", "wav", "ogg", "oga", "flac", "opus"]
        guard supported.contains(ext) else {
            errorMessage = "暂不支持 .\(ext) 格式，请用 mp3、m4a、wav、ogg 或 flac"
            return false
        }

        begin()
        defer { end() }
        do {
            var name = Self.musicFileName(fileName)
            var apiPath = Self.encodedRepoPath("static/music/\(name)")
            if try await client.getFile(apiPath) != nil {
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.dateFormat = "yyyyMMdd-HHmmss"
                let suffix = String(UUID().uuidString.prefix(4)).lowercased()
                let base = (name as NSString).deletingPathExtension
                name = "\(base)-\(formatter.string(from: Date()))-\(suffix).\(ext)"
                apiPath = Self.encodedRepoPath("static/music/\(name)")
            }
            _ = try await client.putFile(
                path: apiPath,
                data: data,
                message: "music: 上传 \(name)",
                sha: nil
            )

            let base = (name as NSString).deletingPathExtension
            var id = base
            var suffix = 2
            while tracks.contains(where: { $0.id == id }) {
                id = "\(base)-\(suffix)"
                suffix += 1
            }
            let track = Track(id: id, title: base, src: "/music/\(name)")

            guard let file = try await client.getFile("content/music.yaml") else {
                errorMessage = "音频已上传，但 content/music.yaml 不存在"
                return false
            }
            let content = YamlText.appendTrack(track, to: file.content)
            _ = try await client.putFile(
                path: "content/music.yaml",
                data: Data(content.utf8),
                message: "music: 添加《\(base)》",
                sha: file.sha
            )
            await loadTracks()
            toast = "已添加《\(base)》，约 1–2 分钟后可播放"
            return true
        } catch {
            errorMessage = message(for: error)
            return false
        }
    }

    func setHomeMusic(_ id: String) async -> Bool {
        guard let client else {
            errorMessage = GitHubError.missingToken.localizedDescription
            return false
        }
        begin()
        defer { end() }
        do {
            guard let file = try await client.getFile("content/music.yaml") else {
                errorMessage = "content/music.yaml 不存在"
                return false
            }
            let content = YamlText.setHome(id, in: file.content)
            _ = try await client.putFile(
                path: "content/music.yaml",
                data: Data(content.utf8),
                message: id.isEmpty ? "music: 关闭网站背景音乐" : "music: 设置网站背景音乐",
                sha: file.sha
            )
            homeMusic = id
            toast = id.isEmpty ? "已关闭网站背景音乐" : "网站背景音乐已更新"
            return true
        } catch {
            errorMessage = message(for: error)
            return false
        }
    }

    private static func musicFileName(_ original: String) -> String {
        let ns = original as NSString
        let ext = ns.pathExtension.lowercased()
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        var stem = ns.deletingPathExtension
            .components(separatedBy: allowed.inverted)
            .joined(separator: "-")
        while stem.contains("--") {
            stem = stem.replacingOccurrences(of: "--", with: "-")
        }
        stem = stem.trimmingCharacters(in: CharacterSet(charactersIn: "-."))
        if stem.isEmpty { stem = "track" }
        return "\(stem).\(ext)"
    }

    private static func encodedRepoPath(_ path: String) -> String {
        path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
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

    // MARK: - 相册

    var articleAlbum: Album {
        Album(
            id: "article-photos",
            title: "文章的照片",
            description: "文章里用到的图片，自动汇总在这里。",
            photos: articlePhotos,
            isReadOnly: true
        )
    }

    var allAlbums: [Album] {
        (articlePhotos.isEmpty ? [] : [articleAlbum]) + albums
    }

    func refreshAlbums() async {
        guard isConfigured else { return }
        await loadAlbums()
        await loadArticlePhotos()
    }

    func loadAlbums() async {
        guard let client else { return }
        begin()
        defer { end() }
        do {
            if let file = try await client.getFile("content/albums/albums.yaml") {
                albumsRaw = file.content
                albumsSha = file.sha
                albums = YamlText.parseAlbums(file.content)
            } else {
                albumsRaw = ""
                albumsSha = ""
                albums = []
            }
            albumsLoaded = true
        } catch {
            errorMessage = message(for: error)
        }
    }

    /// 汇总文章里用 figure 或 Markdown 引用的图片，对应站点的「文章的照片」。
    func loadArticlePhotos() async {
        guard let client else { return }
        if posts.isEmpty {
            await loadPosts()
        }
        begin()
        defer { end() }

        var photos: [AlbumPhoto] = []
        var seen = Set<String>()
        for post in posts where !post.isDraft {
            guard let file = try? await client.getFile(post.path) else { continue }
            let body = FrontMatter(markdown: file.content).body
            for src in Self.imageSources(in: body) where src.hasPrefix("/") && !seen.contains(src) {
                seen.insert(src)
                photos.append(AlbumPhoto(
                    src: src,
                    date: post.date.map { PostDate.day.string(from: $0) } ?? "",
                    caption: post.title
                ))
            }
        }
        photos.sort { $0.date > $1.date }
        articlePhotos = photos
        albumsLoaded = true
    }

    func createAlbum(title: String, albumID: String, description: String) async -> Bool {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            errorMessage = "相册名不能为空"
            return false
        }
        let id = sanitizeSlug(albumID)
        guard !id.isEmpty else {
            errorMessage = "目录名只能用英文、数字和连字符"
            return false
        }
        guard !albums.contains(where: { $0.id == id }) else {
            errorMessage = "已经有目录名为 \(id) 的相册了"
            return false
        }
        guard let client else {
            errorMessage = GitHubError.missingToken.localizedDescription
            return false
        }

        begin()
        defer { end() }
        do {
            let file = try await client.getFile("content/albums/albums.yaml")
            let raw = file?.content ?? "albums: []\n"
            var list = YamlText.parseAlbums(raw)
            guard !list.contains(where: { $0.id == id }) else {
                errorMessage = "已经有目录名为 \(id) 的相册了"
                return false
            }
            list.append(Album(
                id: id,
                title: trimmedTitle,
                description: description.trimmingCharacters(in: .whitespacesAndNewlines),
                photos: []
            ))
            let content = YamlText.renderAlbums(list, in: raw)
            _ = try await client.putFile(
                path: "content/albums/albums.yaml",
                data: Data(content.utf8),
                message: "album: 新增《\(trimmedTitle)》",
                sha: file?.sha
            )
            albumsRaw = content
            albums = list
            albumsLoaded = true
            toast = "相册已创建"
            return true
        } catch {
            errorMessage = message(for: error)
            return false
        }
    }

    func deleteAlbum(_ album: Album) async -> Bool {
        guard !album.isReadOnly else {
            errorMessage = "「文章的照片」由文章自动汇总，不能删除"
            return false
        }
        guard let client else {
            errorMessage = GitHubError.missingToken.localizedDescription
            return false
        }
        begin()
        defer { end() }
        do {
            guard let file = try await client.getFile("content/albums/albums.yaml") else {
                errorMessage = "albums.yaml 不存在，请刷新后重试"
                return false
            }
            var list = YamlText.parseAlbums(file.content)
            guard let index = list.firstIndex(where: { $0.id == album.id }) else {
                errorMessage = "这本相册已经不在文件里了，请刷新"
                return false
            }
            let removedPhotos = list[index].photos
            let removedTitle = list[index].title
            list.removeAll { $0.id == album.id }
            let content = YamlText.renderAlbums(list, in: file.content)
            _ = try await client.putFile(
                path: "content/albums/albums.yaml",
                data: Data(content.utf8),
                message: "album: 删除《\(removedTitle)》",
                sha: file.sha
            )
            albumsRaw = content
            albums = list

            var deleted = 0
            var kept = 0
            var failed = 0
            var handledPaths = Set<String>()

            // 先清掉相册目录里的所有文件（包括已从相册移除但残留的图片）
            let folder = "static/img/albums/\(album.id)"
            if let entries = try? await client.listDirectory(folder) {
                for entry in entries where entry.type == "file" {
                    let src = "/img/albums/\(album.id)/\(entry.name)"
                    guard let path = Self.repoImagePath(for: src) else { continue }
                    handledPaths.insert(path)
                    guard !isImageReferenced(src) else {
                        kept += 1
                        continue
                    }
                    do {
                        try await client.deleteFile(
                            path: path,
                            sha: entry.sha,
                            message: "img: 删除 \(src)"
                        )
                        deleted += 1
                    } catch {
                        failed += 1
                    }
                }
            }

            for photo in removedPhotos {
                if let path = Self.repoImagePath(for: photo.src), handledPaths.contains(path) {
                    continue
                }
                switch await deletePhotoFileIfUnused(photo) {
                case .deleted: deleted += 1
                case .kept: kept += 1
                case .failed: failed += 1
                }
            }

            if deleted == 0 && kept == 0 && failed == 0 {
                toast = "相册已删除"
            } else if failed == 0 && kept == 0 {
                toast = "相册和 \(deleted) 张照片已删除"
            } else if failed == 0 {
                toast = "相册已删除；\(kept) 张照片仍被其他内容引用，文件保留"
            } else {
                toast = "相册已删除，\(failed) 张照片文件删除失败，可稍后重试"
            }
            return true
        } catch {
            errorMessage = message(for: error)
            return false
        }
    }

    func addPhotos(_ uploads: [PhotoUpload], to albumID: String) async -> Bool {
        guard !uploads.isEmpty else { return false }
        guard let client else {
            errorMessage = GitHubError.missingToken.localizedDescription
            return false
        }
        begin()
        defer { end() }

        do {
            var added: [AlbumPhoto] = []
            for upload in uploads {
                let name = Self.imageName(extension: upload.fileExtension)
                let path = "static/img/albums/\(albumID)/\(name)"
                _ = try await client.putFile(
                    path: path,
                    data: upload.data,
                    message: "img: albums/\(albumID)/\(name)",
                    sha: nil
                )
                added.append(AlbumPhoto(src: "/img/albums/\(albumID)/\(name)", date: PostDate.today(), caption: ""))
            }

            guard let file = try await client.getFile("content/albums/albums.yaml") else {
                errorMessage = "albums.yaml 不存在，照片已上传但未加入相册"
                return false
            }
            var list = YamlText.parseAlbums(file.content)
            guard let index = list.firstIndex(where: { $0.id == albumID }) else {
                errorMessage = "这本相册已经不存在了，照片已上传但未加入相册"
                return false
            }
            list[index].photos.insert(contentsOf: added, at: 0)
            let content = YamlText.renderAlbums(list, in: file.content)
            _ = try await client.putFile(
                path: "content/albums/albums.yaml",
                data: Data(content.utf8),
                message: "album: 上传 \(added.count) 张照片到《\(list[index].title)》",
                sha: file.sha
            )
            albumsRaw = content
            albums = list
            toast = "已上传 \(added.count) 张照片，约 1–2 分钟后显示"
            return true
        } catch {
            errorMessage = message(for: error)
            return false
        }
    }

    func removePhoto(_ photo: AlbumPhoto, from albumID: String) async -> Bool {
        await removePhotos([photo], from: albumID)
    }

    func removePhotos(_ targets: [AlbumPhoto], from albumID: String) async -> Bool {
        guard !targets.isEmpty else { return false }
        guard let client else {
            errorMessage = GitHubError.missingToken.localizedDescription
            return false
        }
        begin()
        defer { end() }
        do {
            guard let file = try await client.getFile("content/albums/albums.yaml") else { return false }
            var list = YamlText.parseAlbums(file.content)
            guard let index = list.firstIndex(where: { $0.id == albumID }) else {
                errorMessage = "这本相册已经不存在了，请刷新"
                return false
            }
            let ids = Set(targets.map(\.id))
            let before = list[index].photos.count
            list[index].photos.removeAll { ids.contains($0.id) }
            let removedCount = before - list[index].photos.count
            guard removedCount > 0 else {
                errorMessage = "这些照片已经不在相册里了，请刷新"
                return false
            }
            let content = YamlText.renderAlbums(list, in: file.content)
            _ = try await client.putFile(
                path: "content/albums/albums.yaml",
                data: Data(content.utf8),
                message: "album: 从《\(list[index].title)》删除 \(removedCount) 张照片",
                sha: file.sha
            )
            albumsRaw = content
            albums = list

            var deleted = 0
            var kept = 0
            var failed = 0
            for photo in targets {
                switch await deletePhotoFileIfUnused(photo) {
                case .deleted: deleted += 1
                case .kept: kept += 1
                case .failed: failed += 1
                }
            }

            let unit = removedCount == 1 ? "照片" : "\(removedCount) 张照片"
            if failed == 0 && kept == 0 {
                toast = removedCount == 1 ? "照片已删除" : "已删除 \(removedCount) 张照片"
            } else if failed == 0 {
                toast = "\(unit)已从相册移除；\(kept) 张仍被其他内容引用，文件保留"
            } else if kept == 0 {
                toast = "\(unit)已从相册移除，\(failed) 张文件删除失败，可稍后重试"
            } else {
                toast = "\(unit)已从相册移除；\(kept) 张被引用保留，\(failed) 张删除失败"
            }
            return true
        } catch {
            errorMessage = message(for: error)
            return false
        }
    }

    private enum PhotoFileDeletion {
        case deleted
        case kept
        case failed
    }

    /// 图片是否还被文章或其他相册引用。
    private func isImageReferenced(_ src: String) -> Bool {
        if articlePhotos.contains(where: { $0.src == src }) { return true }
        return albums.contains { $0.photos.contains { $0.src == src } }
    }

    /// 照片从相册移除后，如果没有被其他相册或文章引用，就真正删除仓库里的文件。
    private func deletePhotoFileIfUnused(_ photo: AlbumPhoto) async -> PhotoFileDeletion {
        guard let client else { return .failed }
        guard !isImageReferenced(photo.src) else { return .kept }
        guard let path = Self.repoImagePath(for: photo.src) else { return .kept }
        do {
            guard let file = try await client.getFile(path) else { return .deleted }
            try await client.deleteFile(
                path: path,
                sha: file.sha,
                message: "img: 删除 \(photo.src)"
            )
            return .deleted
        } catch {
            return .failed
        }
    }

    private static func repoImagePath(for src: String) -> String? {
        guard src.hasPrefix("/img/") else { return nil }
        let raw = "static" + src
        return raw.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? raw
    }

    func imageURL(for src: String) -> URL? {
        let relative = src.hasPrefix("/") ? String(src.dropFirst()) : src
        let encoded = relative.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? relative
        return URL(string: "https://\(settings.owner).github.io/\(settings.repo)/\(encoded)")
    }

    private static func imageName(extension ext: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let suffix = String(UUID().uuidString.prefix(4)).lowercased()
        let cleaned = ext.isEmpty ? "jpg" : ext.lowercased()
        return "\(formatter.string(from: Date()))-\(suffix).\(cleaned)"
    }

    private static func imageSources(in body: String) -> [String] {
        var sources: [String] = []
        let text = body as NSString
        let full = NSRange(location: 0, length: text.length)

        let figurePattern = #"\{\{<\s*figure\s+[^}]*>\}\}"#
        if let figure = try? NSRegularExpression(pattern: figurePattern),
           let srcPattern = try? NSRegularExpression(pattern: #"src="([^"]+)""#) {
            for match in figure.matches(in: body, range: full) {
                guard let block = Range(match.range, in: body) else { continue }
                let snippet = String(body[block])
                let snippetRange = NSRange(location: 0, length: (snippet as NSString).length)
                if let srcMatch = srcPattern.firstMatch(in: snippet, range: snippetRange),
                   let srcRange = Range(srcMatch.range(at: 1), in: snippet) {
                    sources.append(String(snippet[srcRange]))
                }
            }
        }

        let markdownPattern = #"!\[[^\]]*\]\(([^)]+)\)"#
        if let markdown = try? NSRegularExpression(pattern: markdownPattern) {
            for match in markdown.matches(in: body, range: full) {
                guard let range = Range(match.range(at: 1), in: body) else { continue }
                sources.append(String(body[range]).trimmingCharacters(in: .whitespaces))
            }
        }
        return sources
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
