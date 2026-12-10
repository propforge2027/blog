import Foundation

/// 针对本站两个 YAML 文件的轻量读写：只做定点修改，不整体重排，避免破坏注释与格式。
enum YamlText {

    // MARK: - 碎念

    static func parseNotes(_ content: String) -> [NoteItem] {
        let lines = content.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var starts: [Int] = []
        for (index, line) in lines.enumerated() {
            if line.hasPrefix("- ") || line.trimmingCharacters(in: .whitespaces) == "-" {
                starts.append(index)
            }
        }
        guard !starts.isEmpty else { return [] }

        var items: [NoteItem] = []
        for (position, start) in starts.enumerated() {
            let end = position + 1 < starts.count ? starts[position + 1] : lines.count
            let block = Array(lines[start..<end])

            var date = ""
            var time = ""
            var lang = "zh"
            var place = ""
            var text = ""
            var images: [String] = []
            var index = 0

            while index < block.count {
                var line = block[index]
                if index == 0, line.hasPrefix("- ") { line = String(line.dropFirst(2)) }
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard let colon = trimmed.firstIndex(of: ":") else {
                    index += 1
                    continue
                }
                let key = String(trimmed[..<colon]).trimmingCharacters(in: .whitespaces)
                let value = String(trimmed[trimmed.index(after: colon)...]).trimmingCharacters(in: .whitespaces)

                switch key {
                case "date":
                    date = FrontMatter.unquote(value)
                    index += 1
                case "time":
                    time = FrontMatter.unquote(value)
                    index += 1
                case "place":
                    place = FrontMatter.unquote(value)
                    index += 1
                case "lang":
                    lang = FrontMatter.unquote(value)
                    index += 1
                case "text":
                    if value.hasPrefix("|") || value.hasPrefix(">") {
                        let folded = value.hasPrefix(">")
                        var blockLines: [String] = []
                        var cursor = index + 1
                        while cursor < block.count {
                            let candidate = block[cursor]
                            if candidate.trimmingCharacters(in: .whitespaces).isEmpty {
                                blockLines.append("")
                                cursor += 1
                                continue
                            }
                            if candidate.hasPrefix(" ") || candidate.hasPrefix("\t") {
                                if candidate.trimmingCharacters(in: .whitespaces).hasPrefix("images:") { break }
                                blockLines.append(candidate)
                                cursor += 1
                                continue
                            }
                            break
                        }
                        let indent = blockLines
                            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                            .map { line -> Int in
                                line.prefix(while: { $0 == " " || $0 == "\t" }).count
                            }
                            .min() ?? 0
                        let dedented = blockLines.map { line -> String in
                            line.count >= indent ? String(line.dropFirst(indent)) : line
                        }
                        text = folded
                            ? dedented.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                            : dedented.joined(separator: "\n").trimmingCharacters(in: .newlines)
                        index = cursor
                    } else {
                        text = FrontMatter.unquote(value)
                        index += 1
                    }
                case "images":
                    var cursor = index + 1
                    var list: [String] = []
                    while cursor < block.count {
                        let candidate = block[cursor].trimmingCharacters(in: .whitespaces)
                        guard candidate.hasPrefix("- ") else { break }
                        list.append(FrontMatter.unquote(String(candidate.dropFirst(2))))
                        cursor += 1
                    }
                    images = list
                    index = cursor
                default:
                    index += 1
                }
            }

            let id = "\(start)-\(date)-\(time)-\(text.prefix(24))"
            items.append(NoteItem(
                id: id,
                date: date,
                time: time,
                lang: lang,
                place: place,
                text: text,
                images: images,
                lineRange: start..<end
            ))
        }
        return items
    }

    static func prependNote(
        date: String,
        time: String,
        lang: String,
        place: String,
        text: String,
        images: [String] = [],
        to content: String
    ) -> String {
        var entry = "- date: \(FrontMatter.quote(date))\n"
        if !time.isEmpty {
            entry += "  time: \(FrontMatter.quote(time))\n"
        }
        entry += "  lang: \(lang)\n"
        let trimmedPlace = place.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedPlace.isEmpty {
            entry += "  place: \(FrontMatter.quote(trimmedPlace))\n"
        }
        entry += "  text: \(FrontMatter.quote(text))\n"
        if !images.isEmpty {
            entry += "  images:\n"
            for src in images {
                entry += "    - \(FrontMatter.quote(src))\n"
            }
        }

        if content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return entry }
        var normalized = content
        if !normalized.hasSuffix("\n") { normalized += "\n" }
        return entry + normalized
    }

    static func deleteLines(_ content: String, range: Range<Int>) -> String {
        var lines = content.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        let lower = max(0, min(range.lowerBound, lines.count))
        let upper = max(lower, min(range.upperBound, lines.count))
        lines.removeSubrange(lower..<upper)
        return lines.joined(separator: "\n")
    }

    // MARK: - Now

    static func parseNow(_ content: String) -> NowInfo {
        var info = NowInfo()
        for line in content.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            guard !line.hasPrefix(" "), !line.hasPrefix("\t"), !line.hasPrefix("#"),
                  let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
            let value = FrontMatter.unquote(String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces))
            switch key {
            case "updated": info.updated = value
            case "listening": info.listening = value
            case "reading": info.reading = value
            case "building": info.building = value
            case "weekends": info.weekends = value
            default: break
            }
        }
        return info
    }

    static func applyNow(_ info: NowInfo, to content: String) -> String {
        var lines = content.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        while lines.last == "" { lines.removeLast() }

        let values: [(String, String)] = [
            ("updated", info.updated),
            ("listening", info.listening),
            ("reading", info.reading),
            ("building", info.building),
            ("weekends", info.weekends)
        ]

        for (key, value) in values {
            let newLine = "\(key): \(FrontMatter.quote(value))"
            let match = lines.firstIndex { line in
                guard let colon = line.firstIndex(of: ":") else { return false }
                return String(line[..<colon]).trimmingCharacters(in: .whitespaces) == key
            }
            if let index = match {
                lines[index] = newLine
            } else {
                lines.append(newLine)
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: - 音乐

    static func parseHome(_ content: String) -> String {
        for line in content.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            guard !line.hasPrefix(" "), !line.hasPrefix("\t"), !line.hasPrefix("#"),
                  let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
            guard key == "home" else { continue }
            return FrontMatter.unquote(String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces))
        }
        return ""
    }

    static func setHome(_ id: String, in content: String) -> String {
        var lines = content.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        let newLine = "home: \(FrontMatter.quote(id))"
        let match = lines.firstIndex { line in
            guard let colon = line.firstIndex(of: ":") else { return false }
            return String(line[..<colon]).trimmingCharacters(in: .whitespaces) == "home"
        }
        if let index = match {
            lines[index] = newLine
        } else {
            lines.insert(newLine, at: 0)
        }
        return lines.joined(separator: "\n")
    }

    static func appendTrack(_ track: Track, to content: String) -> String {
        var lines = content.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        let entry = [
            "  - id: \(FrontMatter.quote(track.id))",
            "    title: \(FrontMatter.quote(track.title))",
            "    src: \(FrontMatter.quote(track.src))"
        ]

        guard let tracksIndex = lines.firstIndex(where: { line in
            guard !line.hasPrefix(" "), !line.hasPrefix("\t") else { return false }
            return line.trimmingCharacters(in: .whitespaces).hasPrefix("tracks:")
        }) else {
            if lines.last == "" { lines.removeLast() }
            lines.append("tracks:")
            lines.append(contentsOf: entry)
            return lines.joined(separator: "\n") + "\n"
        }

        var insertAt = tracksIndex + 1
        var index = tracksIndex + 1
        while index < lines.count {
            let raw = lines[index]
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") {
                index += 1
                continue
            }
            let indent = raw.prefix(while: { $0 == " " || $0 == "\t" }).count
            if indent == 0 { break }
            insertAt = index + 1
            index += 1
        }
        lines.insert(contentsOf: entry, at: insertAt)
        return lines.joined(separator: "\n")
    }

    static func parseTracks(_ content: String) -> [Track] {
        var tracks: [Track] = []
        var current: [String: String] = [:]

        func flush() {
            if let id = current["id"], !id.isEmpty {
                let src = current["src"] ?? ""
                if !src.isEmpty {
                    tracks.append(Track(id: id, title: current["title"] ?? id, src: src))
                }
            }
            current = [:]
        }

        for rawLine in content.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }

            if line.hasPrefix("- ") {
                flush()
                let rest = String(line.dropFirst(2))
                if let colon = rest.firstIndex(of: ":") {
                    let key = String(rest[..<colon]).trimmingCharacters(in: .whitespaces)
                    let value = String(rest[rest.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                    current[key] = FrontMatter.unquote(value)
                }
            } else if let colon = line.firstIndex(of: ":") {
                let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
                let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                if ["id", "title", "src"].contains(key) {
                    current[key] = FrontMatter.unquote(value)
                }
            }
        }
        flush()
        return tracks
    }

    // MARK: - 相册

    static func parseAlbums(_ content: String) -> [Album] {
        let lines = content.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        guard let start = lines.firstIndex(where: {
            $0.trimmingCharacters(in: .whitespaces).hasPrefix("albums:")
        }) else { return [] }

        let root = String(lines[start].trimmingCharacters(in: .whitespaces).dropFirst("albums:".count))
            .trimmingCharacters(in: .whitespaces)
        if root.hasPrefix("[") { return [] }

        var albums: [Album] = []
        var current: Album?
        var photo: AlbumPhoto?
        var inPhotos = false
        var albumIndent = -1

        func flushPhoto() {
            if let photo, !photo.src.isEmpty { current?.photos.append(photo) }
            photo = nil
        }
        func flushAlbum() {
            flushPhoto()
            if let current, !current.id.isEmpty { albums.append(current) }
            current = nil
        }

        var index = start + 1
        while index < lines.count {
            let line = lines[index]
            index += 1
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }

            let indent = line.prefix(while: { $0 == " " || $0 == "\t" }).count
            if indent == 0 && !trimmed.hasPrefix("- ") { break }

            if trimmed.hasPrefix("- ") {
                let rest = String(trimmed.dropFirst(2))
                if albumIndent < 0 || indent <= albumIndent {
                    flushAlbum()
                    var album = Album(id: "", title: "", description: "", photos: [])
                    applyAlbumField(rest, to: &album)
                    current = album
                    inPhotos = false
                    albumIndent = indent
                } else {
                    flushPhoto()
                    var item = AlbumPhoto(src: "", date: "", caption: "")
                    applyPhotoField(rest, to: &item)
                    photo = item
                }
                continue
            }

            guard let colon = trimmed.firstIndex(of: ":") else { continue }
            let key = String(trimmed[..<colon]).trimmingCharacters(in: .whitespaces)
            let value = String(trimmed[trimmed.index(after: colon)...]).trimmingCharacters(in: .whitespaces)

            if key == "photos" {
                inPhotos = true
                continue
            }
            if inPhotos, var item = photo {
                applyPhotoField("\(key): \(value)", to: &item)
                photo = item
            } else if var album = current {
                applyAlbumField("\(key): \(value)", to: &album)
                current = album
            }
        }

        flushAlbum()
        return albums
    }

    private static func applyAlbumField(_ raw: String, to album: inout Album) {
        guard let (key, value) = fieldPair(raw) else { return }
        switch key {
        case "id": album.id = value
        case "title": album.title = value
        case "description": album.description = value
        default: break
        }
    }

    private static func applyPhotoField(_ raw: String, to photo: inout AlbumPhoto) {
        guard let (key, value) = fieldPair(raw) else { return }
        switch key {
        case "src": photo.src = value
        case "date": photo.date = value
        case "caption": photo.caption = value
        default: break
        }
    }

    private static func fieldPair(_ raw: String) -> (String, String)? {
        guard let colon = raw.firstIndex(of: ":") else { return nil }
        let key = String(raw[..<colon]).trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty else { return nil }
        let value = String(raw[raw.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
        return (key, FrontMatter.unquote(value))
    }

    /// 重写 albums.yaml：保留文件顶部的说明注释，只替换 albums 数据块。
    static func renderAlbums(_ albums: [Album], in content: String) -> String {
        let lines = content.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var header: [String] = []
        if let start = lines.firstIndex(where: {
            $0.trimmingCharacters(in: .whitespaces).hasPrefix("albums:")
        }) {
            header = Array(lines[0..<start])
        }
        while let last = header.last, last.trimmingCharacters(in: .whitespaces).isEmpty {
            header.removeLast()
        }

        var output = header.isEmpty ? "" : header.joined(separator: "\n") + "\n"
        if albums.isEmpty {
            output += "albums: []\n"
            return output
        }

        output += "albums:\n"
        for album in albums {
            output += "  - id: \(FrontMatter.quote(album.id))\n"
            output += "    title: \(FrontMatter.quote(album.title))\n"
            if !album.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                output += "    description: \(FrontMatter.quote(album.description))\n"
            }
            if album.photos.isEmpty {
                output += "    photos: []\n"
            } else {
                output += "    photos:\n"
                for photo in album.photos {
                    output += "      - src: \(FrontMatter.quote(photo.src))\n"
                    output += "        date: \(FrontMatter.quote(photo.date))\n"
                    if !photo.caption.isEmpty {
                        output += "        caption: \(FrontMatter.quote(photo.caption))\n"
                    }
                }
            }
        }
        return output
    }
}

enum Slug {
    static func make(from title: String, date: Date, existing: Set<String>) -> String {
        let mapped = title.lowercased().map { character -> Character in
            let isASCII = character.unicodeScalars.allSatisfy { $0.isASCII }
            if isASCII, character.isLetter || character.isNumber {
                return character
            }
            return " "
        }
        let words = String(mapped).split(separator: " ").map(String.init)

        var base = words.joined(separator: "-")
        if base.isEmpty {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyyMMdd-HHmm"
            base = "post-" + formatter.string(from: date)
        }

        var candidate = base
        var suffix = 2
        while existing.contains(candidate) {
            candidate = "\(base)-\(suffix)"
            suffix += 1
        }
        return candidate
    }

    static func makeAlbum(from title: String, existing: Set<String>) -> String {
        let mapped = title.lowercased().map { character -> Character in
            let isASCII = character.unicodeScalars.allSatisfy { $0.isASCII }
            if isASCII, character.isLetter || character.isNumber {
                return character
            }
            return "-"
        }
        var base = String(mapped)
        while base.contains("--") {
            base = base.replacingOccurrences(of: "--", with: "-")
        }
        base = base.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        if base.isEmpty {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyyMMdd-HHmm"
            base = "album-" + formatter.string(from: Date())
        }

        var candidate = base
        var suffix = 2
        while existing.contains(candidate) {
            candidate = "\(base)-\(suffix)"
            suffix += 1
        }
        return candidate
    }
}
