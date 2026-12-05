import Foundation

enum DraftStore {
    private static var directory: URL {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Drafts", isDirectory: true)
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        return url
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    static func load() -> [PostDraft] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        )) ?? []
        let drafts = urls
            .filter { $0.pathExtension == "json" }
            .compactMap { url -> PostDraft? in
                guard let data = try? Data(contentsOf: url) else { return nil }
                return try? decoder.decode(PostDraft.self, from: data)
            }
        return drafts.sorted { $0.updatedAt > $1.updatedAt }
    }

    static func save(_ draft: PostDraft) {
        var copy = draft
        copy.updatedAt = Date()
        guard let data = try? encoder.encode(copy) else { return }
        try? data.write(
            to: directory.appendingPathComponent("\(copy.id.uuidString).json"),
            options: .atomic
        )
    }

    static func delete(_ id: UUID) {
        try? FileManager.default.removeItem(
            at: directory.appendingPathComponent("\(id.uuidString).json")
        )
    }
}
