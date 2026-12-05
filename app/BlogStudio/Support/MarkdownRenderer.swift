import Foundation

enum MarkdownRenderer {
    private static let css = load("style", "css")
    private static let marked = load("marked.min", "js")

    static func baseURL(owner: String, repo: String, branch: String) -> URL {
        URL(string: "https://raw.githubusercontent.com/\(owner)/\(repo)/\(branch)/static/")
            ?? URL(string: "https://github.com")!
    }

    static func html(for draft: PostDraft, dark: Bool) -> String {
        let source = convertFigures(draft.body)
        let literal = jsonLiteral(source)
        let title = escapeHTML(draft.title.isEmpty ? "无标题" : draft.title)
        let subtitleHTML = draft.subtitle.isEmpty
            ? ""
            : "<p class=\"pv-sub\">\(escapeHTML(draft.subtitle))</p>"

        var metaItems: [String] = []
        metaItems.append(PostDate.day.string(from: draft.date))
        metaItems.append(draft.lang == "en" ? "EN" : "ZH")
        if !draft.tagList.isEmpty {
            metaItems.append(draft.tagList.map { "#" + escapeHTML($0) }.joined(separator: " "))
        }
        metaItems.append("\(draft.wordCount) 字")
        let metaHTML = metaItems.map { "<span>\($0)</span>" }.joined()

        return """
        <!doctype html>
        <html data-theme="\(dark ? "dark" : "light")">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
        <style>
        \(css)
        </style>
        <style>
        html, body { background: var(--paper); }
        body {
          margin: 0;
          padding: max(24px, env(safe-area-inset-top)) 20px 64px;
          -webkit-text-size-adjust: 100%;
          overflow-wrap: break-word;
        }
        .pv-wrap { max-width: 720px; margin: 0 auto; }
        .pv-title {
          font-family: var(--serif);
          font-size: 30px;
          line-height: 1.28;
          font-weight: 600;
          margin: 6px 0 8px;
          color: var(--ink);
        }
        .pv-sub {
          font-family: var(--serif);
          font-size: 16px;
          color: var(--muted);
          margin: 0 0 4px;
        }
        .pv-meta {
          display: flex;
          flex-wrap: wrap;
          gap: 10px;
          font-size: 12.5px;
          color: var(--muted);
          margin: 16px 0 26px;
          padding-bottom: 18px;
          border-bottom: 1px solid var(--line);
        }
        .prose { font-size: 16.5px; line-height: 1.85; }
        .prose h2 { font-size: 21px; margin: 34px 0 12px; }
        .prose h3 { font-size: 18px; margin: 26px 0 10px; }
        .prose p { margin: 0 0 18px; }
        .prose img { max-width: 100%; height: auto; border-radius: 10px; }
        .prose figure { margin: 24px 0; }
        .prose figcaption {
          font-size: 12.5px;
          color: var(--muted);
          text-align: center;
          margin-top: 8px;
        }
        .prose pre { overflow-x: auto; border-radius: 10px; }
        .prose blockquote {
          margin: 22px 0;
          padding-left: 16px;
          border-left: 3px solid var(--accent);
          color: var(--ink-soft);
        }
        .prose table { display: block; overflow-x: auto; }
        </style>
        </head>
        <body>
        <div class="pv-wrap">
          <h1 class="pv-title">\(title)</h1>
          \(subtitleHTML)
          <div class="pv-meta">\(metaHTML)</div>
          <article class="prose" id="content"></article>
        </div>
        <script>
        \(marked)
        </script>
        <script>
        (function () {
          try {
            marked.setOptions({ gfm: true, breaks: false });
            document.getElementById('content').innerHTML = marked.parse(\(literal));
          } catch (error) {
            document.getElementById('content').textContent = \(literal);
          }
        })();
        </script>
        </body>
        </html>
        """
    }

    // MARK: - Hugo figure 短代码

    static func convertFigures(_ markdown: String) -> String {
        var output = ""
        var remaining = Substring(markdown)

        while let start = remaining.range(of: "{{<") {
            output += remaining[..<start.lowerBound]
            let afterStart = remaining[start.upperBound...]
            guard let close = afterStart.range(of: ">}}") else {
                output += remaining[start.lowerBound...]
                return output
            }
            let token = String(afterStart[..<close.lowerBound])
            output += figureHTML(from: token)
            remaining = afterStart[close.upperBound...]
        }
        output += remaining
        return output
    }

    private static func figureHTML(from token: String) -> String {
        let trimmed = token.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("figure") else { return "{{<\(token)>}}" }

        var attributes: [String: String] = [:]
        let pattern = #"(\w+)\s*=\s*"([^"]*)""#
        if let regex = try? NSRegularExpression(pattern: pattern) {
            let source = trimmed as NSString
            regex.enumerateMatches(in: trimmed, range: NSRange(location: 0, length: source.length)) { match, _, _ in
                guard let match, match.numberOfRanges >= 3 else { return }
                let key = source.substring(with: match.range(at: 1))
                let value = source.substring(with: match.range(at: 2))
                attributes[key] = value
            }
        }

        guard var src = attributes["src"], !src.isEmpty else { return "" }
        if src.hasPrefix("/") { src.removeFirst() }

        var html = "<figure><img src=\"\(escapeHTML(src))\" alt=\"\(escapeHTML(attributes["alt"] ?? ""))\" loading=\"lazy\">"
        if let caption = attributes["caption"], !caption.isEmpty {
            html += "<figcaption>\(escapeHTML(caption))</figcaption>"
        }
        html += "</figure>"
        return html
    }

    // MARK: - 工具

    private static func load(_ name: String, _ extensionName: String) -> String {
        guard let url = Bundle.main.url(forResource: name, withExtension: extensionName),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return text
    }

    private static func jsonLiteral(_ value: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [value]),
              let string = String(data: data, encoding: .utf8),
              string.hasPrefix("["), string.hasSuffix("]") else { return "\"\"" }
        let inner = String(string.dropFirst().dropLast())
        return inner.replacingOccurrences(of: "</", with: "<\\/")
    }

    private static func escapeHTML(_ value: String) -> String {
        var result = value
        result = result.replacingOccurrences(of: "&", with: "&amp;")
        result = result.replacingOccurrences(of: "<", with: "&lt;")
        result = result.replacingOccurrences(of: ">", with: "&gt;")
        result = result.replacingOccurrences(of: "\"", with: "&quot;")
        result = result.replacingOccurrences(of: "'", with: "&#39;")
        return result
    }
}
