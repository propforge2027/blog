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
    /// 已选择、尚未提交的音乐文件，点「保存」时与 Now、背景音乐一起提交。
    @Published var pendingTracks: [PendingTrack] = []
    @Published var albums: [Album] = []
    @Published var articlePhotos: [AlbumPhoto] = []
    @Published private(set) var albumsLoaded = false
    /// 最近一次读取相册失败的原因，用于空状态里提示和重试。
    @Published var albumsError: String?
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

    /// 库里已有的音乐 + 本次选中、还没提交的音乐，供背景音乐选择器使用。
    var allTracks: [Track] {
        tracks + pendingTracks.map { Track(id: $0.id, title: $0.title, src: "") }
    }

    /// 把选中的音乐暂存起来，等点「保存」时和其他改动一起提交。
    func stageTracks(_ uploads: [TrackUpload]) -> Bool {
        guard !uploads.isEmpty else { return false }
        let supported = ["mp3", "m4a", "aac", "wav", "ogg", "oga", "flac", "opus"]
        for upload in uploads {
            let ext = (upload.fileName as NSString).pathExtension.lowercased()
            guard supported.contains(ext) else {
                errorMessage = "暂不支持 .\(ext) 格式，请用 mp3、m4a、wav、ogg 或 flac"
                return false
            }
            guard !upload.data.isEmpty else {
                errorMessage = "「\(upload.fileName)」是空文件"
                return false
            }
        }
        for upload in uploads {
            let name = Self.musicFileName(upload.fileName)
            let title = (name as NSString).deletingPathExtension
            pendingTracks.append(PendingTrack(
                id: "pending:\(UUID().uuidString)",
                title: title,
                fileName: upload.fileName,
                data: upload.data
            ))
        }
        toast = "已选择 \(uploads.count) 首音乐，点「保存」后一起上传"
        return true
    }

    func removePendingTracks(ids: Set<String>) {
        pendingTracks.removeAll { ids.contains($0.id) }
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

    func addNote(text: String, lang: String, place: String, images: [PhotoUpload] = []) async -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !images.isEmpty else {
            errorMessage = "内容不能为空，至少写点字或选一张图"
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

        var changes: [String: Data?] = [:]
        var sources: [String] = []
        for upload in images {
            let name = Self.imageName(extension: upload.fileExtension)
            changes["static/img/notes/\(name)"] = upload.data
            sources.append("/img/notes/\(name)")
        }

        let content = YamlText.prependNote(
            date: today,
            time: time,
            lang: lang,
            place: place,
            text: trimmed,
            images: sources,
            to: notesRaw
        )
        changes["content/notes/notes.yaml"] = Data(content.utf8)

        do {
            let message = sources.isEmpty
                ? "note: \(today) \(time)"
                : "note: \(today) \(time)（\(sources.count) 张图）"
            try await client.commitFiles(changes, message: message)
            notesRaw = content
            notes = YamlText.parseNotes(content)
            await loadNotes()
            toast = sources.isEmpty ? "碎念已发布" : "碎念和 \(sources.count) 张图片已发布"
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
            guard let target = items.first(where: { $0.id == note.id }),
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

    /// 保存 Now、背景音乐和新选中的音乐：所有改动合并为一次提交，只触发一次构建。
    func saveNow(_ info: NowInfo, homeMusic selection: String) async -> Bool {
        guard let client else {
            errorMessage = GitHubError.missingToken.localizedDescription
            return false
        }
        begin()
        defer { end() }
        do {
            guard let nowFile = try await client.getFile("content/now.yaml") else {
                errorMessage = "content/now.yaml 不存在"
                return false
            }
            guard let musicFile = try await client.getFile("content/music.yaml") else {
                errorMessage = "content/music.yaml 不存在"
                return false
            }

            var changes: [String: Data?] = [:]
            var parts: [String] = []

            var updated = info
            updated.updated = PostDate.today()
            let nowContent = YamlText.applyNow(updated, to: nowFile.content)
            if nowContent != nowFile.content {
                changes["content/now.yaml"] = Data(nowContent.utf8)
                parts.append("更新近况")
            }

            var musicContent = musicFile.content
            var parsed = YamlText.parseTracks(musicContent)
            var resolvedHome = selection

            if !pendingTracks.isEmpty {
                let usedNames = Set(try await client.listDirectory("static/music").map(\.name))
                var takenNames = usedNames
                for pending in pendingTracks {
                    var name = Self.musicFileName(pending.fileName)
                    if takenNames.contains(name) {
                        let formatter = DateFormatter()
                        formatter.locale = Locale(identifier: "en_US_POSIX")
                        formatter.dateFormat = "yyyyMMdd-HHmmss"
                        let base = (name as NSString).deletingPathExtension
                        let ext = (name as NSString).pathExtension
                        let suffix = String(UUID().uuidString.prefix(4)).lowercased()
                        name = "\(base)-\(formatter.string(from: Date()))-\(suffix).\(ext)"
                    }
                    takenNames.insert(name)
                    changes["static/music/\(name)"] = pending.data

                    let base = (name as NSString).deletingPathExtension
                    var id = base
                    var suffix = 2
                    while parsed.contains(where: { $0.id == id }) {
                        id = "\(base)-\(suffix)"
                        suffix += 1
                    }
                    let track = Track(id: id, title: base, src: "/music/\(name)")
                    musicContent = YamlText.appendTrack(track, to: musicContent)
                    parsed.append(track)
                    if selection == pending.id { resolvedHome = id }
                }
                parts.append("上传 \(pendingTracks.count) 首音乐")
            }

            if resolvedHome.hasPrefix("pending:") { resolvedHome = "" }
            if resolvedHome != YamlText.parseHome(musicContent) {
                musicContent = YamlText.setHome(resolvedHome, in: musicContent)
                parts.append(resolvedHome.isEmpty ? "关闭背景音乐" : "更换背景音乐")
            }
            if musicContent != musicFile.content {
                changes["content/music.yaml"] = Data(musicContent.utf8)
            }

            guard !changes.isEmpty else {
                toast = "没有需要保存的改动"
                return true
            }

            try await client.commitFiles(
                changes,
                message: "now: " + parts.joined(separator: "、")
            )

            nowRaw = nowContent
            nowInfo = updated
            homeMusic = resolvedHome
            pendingTracks = []
            await loadTracks()
            toast = "已保存，约 1–2 分钟后生效"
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

    /// 「碎念的照片」由碎念配图自动汇总，只读。
    var noteAlbum: Album {
        var photos: [AlbumPhoto] = []
        var seen = Set<String>()
        for note in notes {
            for src in note.images where !seen.contains(src) {
                seen.insert(src)
                photos.append(AlbumPhoto(
                    src: src,
                    date: note.date,
                    caption: String(note.text.prefix(24))
                ))
            }
        }
        return Album(
            id: "note-photos",
            title: "碎念的照片",
            description: "碎念里用到的照片，自动汇总在这里。",
            photos: photos,
            isReadOnly: true
        )
    }

    var allAlbums: [Album] {
        var result: [Album] = []
        if !articlePhotos.isEmpty { result.append(articleAlbum) }
        if !noteAlbum.photos.isEmpty { result.append(noteAlbum) }
        return result + albums
    }

    func refreshAlbums() async {
        guard isConfigured else { return }
        await loadAlbums()
        if notes.isEmpty { await loadNotes() }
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
            albumsError = nil
        } catch {
            albumsError = message(for: error)
            errorMessage = albumsError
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

            var changes: [String: Data?] = ["content/albums/albums.yaml": Data(content.utf8)]
            var deleted = 0
            var kept = 0
            var handledPaths = Set<String>()

            // 清掉相册目录里的所有文件，包括已从相册移除但残留的图片
            let folder = "static/img/albums/\(album.id)"
            if let entries = try? await client.listDirectory(folder) {
                for entry in entries where entry.type == "file" {
                    let src = "/img/albums/\(album.id)/\(entry.name)"
                    guard let path = Self.repoImagePath(for: src) else { continue }
                    handledPaths.insert(path)
                    guard !isImageReferenced(src, in: list) else {
                        kept += 1
                        continue
                    }
                    changes[path] = nil
                    deleted += 1
                }
            }

            for photo in removedPhotos {
                guard let path = Self.repoImagePath(for: photo.src), !handledPaths.contains(path) else { continue }
                guard !isImageReferenced(photo.src, in: list) else {
                    kept += 1
                    continue
                }
                if (try? await client.getFile(path)) != nil {
                    changes[path] = nil
                }
                deleted += 1
            }

            try await client.commitFiles(changes, message: "album: 删除《\(removedTitle)》")
            albumsRaw = content
            albums = list

            if deleted == 0 && kept == 0 {
                toast = "相册已删除"
            } else if kept == 0 {
                toast = "相册和 \(deleted) 张照片已删除"
            } else {
                toast = "相册已删除；\(kept) 张照片仍被其他内容引用，文件保留"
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
            guard let file = try await client.getFile("content/albums/albums.yaml") else {
                errorMessage = "albums.yaml 不存在，请刷新后重试"
                return false
            }
            var list = YamlText.parseAlbums(file.content)
            guard let index = list.firstIndex(where: { $0.id == albumID }) else {
                errorMessage = "这本相册已经不存在了，请刷新"
                return false
            }

            var changes: [String: Data?] = [:]
            var added: [AlbumPhoto] = []
            for upload in uploads {
                let name = Self.imageName(extension: upload.fileExtension)
                let path = "static/img/albums/\(albumID)/\(name)"
                changes[path] = upload.data
                added.append(AlbumPhoto(src: "/img/albums/\(albumID)/\(name)", date: PostDate.today(), caption: ""))
            }

            list[index].photos.insert(contentsOf: added, at: 0)
            let content = YamlText.renderAlbums(list, in: file.content)
            changes["content/albums/albums.yaml"] = Data(content.utf8)

            try await client.commitFiles(
                changes,
                message: "album: 向《\(list[index].title)》添加 \(added.count) 张照片"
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

            var changes: [String: Data?] = ["content/albums/albums.yaml": Data(content.utf8)]
            var deleted = 0
            var kept = 0
            for photo in targets {
                guard !isImageReferenced(photo.src, in: list) else {
                    kept += 1
                    continue
                }
                guard let path = Self.repoImagePath(for: photo.src) else {
                    kept += 1
                    continue
                }
                if (try? await client.getFile(path)) != nil {
                    changes[path] = nil
                }
                deleted += 1
            }

            try await client.commitFiles(
                changes,
                message: "album: 从《\(list[index].title)》删除 \(removedCount) 张照片"
            )
            albumsRaw = content
            albums = list

            let unit = removedCount == 1 ? "照片" : "\(removedCount) 张照片"
            if kept == 0 {
                toast = removedCount == 1 ? "照片已删除" : "已删除 \(removedCount) 张照片"
            } else {
                toast = "\(unit)已从相册移除；\(kept) 张仍被其他内容引用，文件保留"
            }
            return true
        } catch {
            errorMessage = message(for: error)
            return false
        }
    }

    /// 图片是否还被文章或其他相册引用。
    private func isImageReferenced(_ src: String, in albumsList: [Album]) -> Bool {
        if articlePhotos.contains(where: { $0.src == src }) { return true }
        return albumsList.contains { $0.photos.contains { $0.src == src } }
    }

    private static func repoImagePath(for src: String) -> String? {
        guard src.hasPrefix("/img/") else { return nil }
        let raw = "static" + src
        return raw.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? raw
    }

    func imageURL(for src: String) -> URL? {
        let relative = src.hasPrefix("/") ? String(src.dropFirst()) : src
        return siteURL(for: relative)
    }

    /// 网格/封面用的小图：构建时由 scripts/thumbnails.sh 生成到 /thumbs，路径与 /img 一一对应。
    func thumbnailURL(for src: String) -> URL? {
        guard src.hasPrefix("/img/") else { return imageURL(for: src) }
        let relative = String(src.dropFirst("/img/".count))
        let base = (relative as NSString).deletingPathExtension
        return siteURL(for: "thumbs/\(base).jpg")
    }

    /// 大图查看用的中等尺寸：构建时生成到 /previews，比原图小很多，手机上足够清晰。
    func previewURL(for src: String) -> URL? {
        guard src.hasPrefix("/img/") else { return imageURL(for: src) }
        let relative = String(src.dropFirst("/img/".count))
        let base = (relative as NSString).deletingPathExtension
        return siteURL(for: "previews/\(base).jpg")
    }

    private func siteURL(for relativePath: String) -> URL? {
        let encoded = relativePath.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? relativePath
        let base = settings.siteBase.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = base.isEmpty
            ? "https://\(settings.owner).github.io/\(settings.repo)/"
            : (base.hasSuffix("/") ? base : base + "/")
        return URL(string: prefix + encoded)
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
