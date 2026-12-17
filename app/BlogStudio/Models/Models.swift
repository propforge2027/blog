import Foundation

struct PostSummary: Identifiable, Hashable {
    let path: String
    let slug: String
    let title: String
    let subtitle: String
    let date: Date?
    let lang: String
    let summary: String
    let sha: String
    let isDraft: Bool

    var id: String { path }
}

struct Track: Identifiable, Hashable {
    let id: String
    let title: String
    let src: String
}

struct NoteItem: Identifiable, Hashable {
    let id: String
    var date: String
    var time: String
    var lang: String
    var place: String
    var text: String
    /// 配图，仓库内路径，如 /img/notes/xxx.jpg
    var images: [String] = []
    /// 在 notes.yaml 中所占的行区间（0 基，不含末尾）
    var lineRange: Range<Int>?
}

struct AlbumPhoto: Identifiable, Hashable {
    var src: String
    var date: String
    var caption: String

    var id: String { "\(src)|\(date)" }
}

struct Album: Identifiable, Hashable {
    var id: String
    var title: String
    var description: String
    var photos: [AlbumPhoto]
    /// 「文章的照片」由文章内容自动汇总，只读
    var isReadOnly = false
}

/// 上传照片时携带的原始字节，不做任何压缩或转码。
struct PhotoUpload {
    let data: Data
    let fileExtension: String
}

/// 上传音乐时携带的原始字节与原始文件名。
struct TrackUpload {
    let data: Data
    let fileName: String
}

/// 已选中、等待随「保存」一起提交的音乐文件。
struct PendingTrack: Identifiable {
    let id: String
    let title: String
    let fileName: String
    let data: Data
}

struct NowInfo: Codable, Equatable {
    var updated = ""
    var listening = ""
    var reading = ""
    var building = ""
    var weekends = ""
}

struct AppSettings: Codable, Equatable {
    var owner = "propforge2027"
    var repo = "blog"
    var branch = "main"
    /// 站点地址，用于拼接图片 URL；留空时回退到 owner.github.io/repo
    var siteBase = "https://myownisle.com"

    init(owner: String = "propforge2027", repo: String = "blog", branch: String = "main", siteBase: String = "https://myownisle.com") {
        self.owner = owner
        self.repo = repo
        self.branch = branch
        self.siteBase = siteBase
    }

    // 旧版本存下来的设置没有 siteBase，缺字段时用默认值补齐
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = AppSettings()
        owner = try container.decodeIfPresent(String.self, forKey: .owner) ?? fallback.owner
        repo = try container.decodeIfPresent(String.self, forKey: .repo) ?? fallback.repo
        branch = try container.decodeIfPresent(String.self, forKey: .branch) ?? fallback.branch
        siteBase = try container.decodeIfPresent(String.self, forKey: .siteBase) ?? fallback.siteBase
    }
}

/// 编辑器里的完整文章状态，同时用于本地草稿持久化。
struct PostDraft: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var title = ""
    var subtitle = ""
    var slug = ""
    var date = Date()
    var lang = "zh"
    var summary = ""
    /// 逗号分隔，编辑时逐项拆分
    var tags = ""
    var music = ""
    var body = ""
    /// 推送时带上 Hugo 的 draft: true
    var isHugoDraft = false
    var remotePath: String?
    var remoteSha: String?
    /// 原文件中不属于编辑表单的字段（minutes / words 等），发布时原样保留
    var extras: [FrontMatter.Field] = []
    var updatedAt = Date()

    var tagList: [String] {
        tags.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    var isNew: Bool { remotePath == nil }

    var wordCount: Int {
        var count = 0
        for scalar in body.unicodeScalars where !CharacterSet.whitespacesAndNewlines.contains(scalar) {
            count += 1
        }
        return count
    }
}
