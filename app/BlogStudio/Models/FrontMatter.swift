import Foundation

/// Hugo 的 YAML front matter：保留字段顺序与原始值，避免编辑时丢失 minutes / words 等字段。
struct FrontMatter {
    struct Field: Codable, Hashable {
        var key: String
        var value: String
    }

    var fields: [Field] = []
    var body: String = ""

    init() {}

    init(fields: [Field], body: String) {
        self.fields = fields
        self.body = body
    }

    init(markdown: String) {
        let text = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = text.components(separatedBy: "\n")
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else {
            body = text
            return
        }
        guard let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) else {
            body = text
            return
        }

        var parsed: [Field] = []
        for line in lines[1..<end] {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
            let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty else { continue }
            parsed.append(Field(key: key, value: value))
        }
        fields = parsed
        body = lines[(end + 1)...].joined(separator: "\n").trimmingCharacters(in: .newlines)
    }

    func rawValue(_ key: String) -> String? {
        fields.first(where: { $0.key == key })?.value
    }

    func string(_ key: String) -> String {
        guard let raw = rawValue(key) else { return "" }
        return Self.unquote(raw)
    }

    func array(_ key: String) -> [String] {
        guard let raw = rawValue(key) else { return [] }
        if raw.hasPrefix("[") { return Self.parseInlineArray(raw) }
        return []
    }

    func bool(_ key: String) -> Bool {
        string(key).lowercased() == "true"
    }

    mutating func set(_ key: String, _ raw: String) {
        if let index = fields.firstIndex(where: { $0.key == key }) {
            fields[index].value = raw
        } else {
            fields.append(Field(key: key, value: raw))
        }
    }

    func rendered(with body: String) -> String {
        var output = "---\n"
        for field in fields {
            output += "\(field.key): \(field.value)\n"
        }
        output += "---\n\n"
        output += body.trimmingCharacters(in: .newlines)
        output += "\n"
        return output
    }

    // MARK: - 值处理

    static func quote(_ value: String) -> String {
        var escaped = value.replacingOccurrences(of: "\\", with: "\\\\")
        escaped = escaped.replacingOccurrences(of: "\"", with: "\\\"")
        escaped = escaped.replacingOccurrences(of: "\n", with: "\\n")
        return "\"\(escaped)\""
    }

    static func unquote(_ raw: String) -> String {
        let value = raw.trimmingCharacters(in: .whitespaces)
        if value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") {
            let inner = String(value.dropFirst().dropLast())
            var result = ""
            var escaped = false
            for character in inner {
                if escaped {
                    switch character {
                    case "n": result.append("\n")
                    case "t": result.append("\t")
                    case "r": result.append("\r")
                    case "\\": result.append("\\")
                    case "\"": result.append("\"")
                    default: result.append(character)
                    }
                    escaped = false
                } else if character == "\\" {
                    escaped = true
                } else {
                    result.append(character)
                }
            }
            if escaped { result.append("\\") }
            return result
        }
        if value.count >= 2, value.hasPrefix("'"), value.hasSuffix("'") {
            return String(value.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'")
        }
        return value
    }

    static func inlineArray(_ values: [String]) -> String {
        let items = values.map { quote($0) }.joined(separator: ", ")
        return "[\(items)]"
    }

    static func parseInlineArray(_ raw: String) -> [String] {
        var result: [String] = []
        var current = ""
        var inQuote = false
        var escaped = false
        var hasContent = false

        for character in raw.dropFirst() {
            if character == "]" { break }
            if escaped {
                current.append(character)
                escaped = false
                continue
            }
            if inQuote, character == "\\" {
                escaped = true
                continue
            }
            if character == "\"" {
                inQuote.toggle()
                hasContent = true
                continue
            }
            if character == ",", !inQuote {
                if hasContent {
                    result.append(current.trimmingCharacters(in: .whitespaces))
                }
                current = ""
                hasContent = false
                continue
            }
            if !inQuote, character == " " { continue }
            current.append(character)
            hasContent = true
        }

        if hasContent {
            let tail = current.trimmingCharacters(in: .whitespaces)
            if !tail.isEmpty { result.append(tail) }
        }
        return result.filter { !$0.isEmpty }
    }
}

enum PostDate {
    static let iso: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    static let dateOnly: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    static let output: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ssXXX"
        return formatter
    }()

    static let day: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    static func parse(_ raw: String) -> Date? {
        let value = raw.trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty else { return nil }
        if let date = iso.date(from: value) { return date }
        if let date = dateOnly.date(from: value) { return date }
        let fallback = DateFormatter()
        fallback.locale = Locale(identifier: "en_US_POSIX")
        fallback.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return fallback.date(from: value)
    }

    static func format(_ date: Date) -> String {
        output.string(from: date)
    }

    static func today() -> String {
        day.string(from: Date())
    }

    static func nowTime() -> String {
        clock.string(from: Date())
    }
}

// MARK: - 草稿 <-> Markdown

extension PostDraft {
    static let managedKeys: Set<String> = [
        "title", "subtitle", "slug", "date", "lang", "summary", "tags", "music", "draft"
    ]

    init(remotePath: String, sha: String, markdown: String) {
        let front = FrontMatter(markdown: markdown)
        self.init()
        title = front.string("title")
        subtitle = front.string("subtitle")
        slug = front.string("slug")
        date = PostDate.parse(front.string("date")) ?? Date()
        lang = front.string("lang").isEmpty ? "zh" : front.string("lang")
        summary = front.string("summary")
        tags = front.array("tags").joined(separator: ", ")
        music = front.string("music")
        body = front.body
        // 有的文章用 draft: true 标记草稿
        isHugoDraft = front.bool("draft")
        extras = front.fields.filter { !Self.managedKeys.contains($0.key) }
        self.remotePath = remotePath
        self.remoteSha = sha
    }

    var markdown: String {
        var front = FrontMatter()
        front.set("title", FrontMatter.quote(title))
        if !subtitle.trimmingCharacters(in: .whitespaces).isEmpty {
            front.set("subtitle", FrontMatter.quote(subtitle))
        }
        front.set("slug", FrontMatter.quote(slug))
        front.set("date", PostDate.format(date))
        front.set("lang", lang)
        front.set("summary", FrontMatter.quote(summary))
        front.set("tags", FrontMatter.inlineArray(tagList))
        if !music.isEmpty {
            front.set("music", FrontMatter.quote(music))
        }
        for field in extras where !Self.managedKeys.contains(field.key) {
            front.set(field.key, field.value)
        }
        if isHugoDraft {
            front.set("draft", "true")
        }
        return front.rendered(with: body)
    }
}
