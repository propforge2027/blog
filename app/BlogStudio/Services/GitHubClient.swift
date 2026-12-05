import Foundation

struct GitHubFile {
    let path: String
    let sha: String
    let content: String
}

struct GitHubEntry: Decodable {
    let name: String
    let path: String
    let sha: String
    let type: String
}

struct RepoPermissions: Decodable {
    let push: Bool?
}

struct RepoInfo: Decodable {
    let fullName: String
    let isPrivate: Bool
    let permissions: RepoPermissions?

    enum CodingKeys: String, CodingKey {
        case fullName = "full_name"
        case isPrivate = "private"
        case permissions
    }
}

enum GitHubError: LocalizedError {
    case missingToken
    case unauthorized
    case notFound
    case conflict(String)
    case rateLimited
    case server(Int, String)
    case invalidData

    var errorDescription: String? {
        switch self {
        case .missingToken:
            return "还没有填写 GitHub Token"
        case .unauthorized:
            return "Token 无效，或没有该仓库的读写权限"
        case .notFound:
            return "仓库或文件不存在"
        case .conflict(let message):
            return message
        case .rateLimited:
            return "GitHub 接口调用过于频繁，请稍后再试"
        case .server(let code, let message):
            return "GitHub 返回 \(code)：\(message)"
        case .invalidData:
            return "GitHub 返回的数据无法解析"
        }
    }
}

/// 只用 Contents API：读写单个文件即可完成所有博客操作。
struct GitHubClient {
    let token: String
    let owner: String
    let repo: String
    let branch: String

    private let base = "https://api.github.com"

    private var repoPath: String {
        "/repos/\(owner)/\(repo)"
    }

    // MARK: - 基础请求

    private func send(_ path: String, method: String = "GET", body: [String: Any]? = nil) async throws -> Data {
        guard !token.isEmpty else { throw GitHubError.missingToken }
        guard let url = URL(string: base + path) else { throw GitHubError.invalidData }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 30
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("BlogStudio/1.0", forHTTPHeaderField: "User-Agent")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw GitHubError.invalidData }

        switch http.statusCode {
        case 200...299:
            return data
        case 401:
            throw GitHubError.unauthorized
        case 403:
            if http.value(forHTTPHeaderField: "x-ratelimit-remaining") == "0" {
                throw GitHubError.rateLimited
            }
            throw GitHubError.unauthorized
        case 404:
            throw GitHubError.notFound
        case 409:
            throw GitHubError.conflict("远端文件刚被修改过，请刷新后重试")
        case 422:
            let message = Self.message(from: data)
            if message.lowercased().contains("sha") {
                throw GitHubError.conflict("同名文件已存在，请更换 slug，或从列表打开原文再编辑")
            }
            throw GitHubError.server(422, message)
        default:
            throw GitHubError.server(http.statusCode, Self.message(from: data))
        }
    }

    // MARK: - 文件

    func getFile(_ path: String) async throws -> GitHubFile? {
        do {
            let data = try await send("\(repoPath)/contents/\(path)?ref=\(branch)")
            guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  object["type"] as? String == "file" else { return nil }

            let sha = object["sha"] as? String ?? ""
            var content = ""
            if let encoded = object["content"] as? String,
               object["encoding"] as? String == "base64" {
                let cleaned = encoded.replacingOccurrences(of: "\n", with: "")
                if let raw = Data(base64Encoded: cleaned) {
                    content = String(data: raw, encoding: .utf8) ?? ""
                }
            }
            return GitHubFile(path: path, sha: sha, content: content)
        } catch GitHubError.notFound {
            return nil
        }
    }

    func listDirectory(_ path: String) async throws -> [GitHubEntry] {
        do {
            let data = try await send("\(repoPath)/contents/\(path)?ref=\(branch)")
            return try JSONDecoder().decode([GitHubEntry].self, from: data)
        } catch GitHubError.notFound {
            return []
        }
    }

    /// 返回提交后的新 sha。
    @discardableResult
    func putFile(path: String, data: Data, message: String, sha: String?) async throws -> String {
        var body: [String: Any] = [
            "message": message,
            "content": data.base64EncodedString(),
            "branch": branch
        ]
        if let sha { body["sha"] = sha }

        let response = try await send("\(repoPath)/contents/\(path)", method: "PUT", body: body)
        return Self.contentSHA(from: response) ?? sha ?? ""
    }

    func deleteFile(path: String, sha: String, message: String) async throws {
        let body: [String: Any] = [
            "message": message,
            "sha": sha,
            "branch": branch
        ]
        _ = try await send("\(repoPath)/contents/\(path)", method: "DELETE", body: body)
    }

    func repoInfo() async throws -> RepoInfo {
        let data = try await send(repoPath)
        return try JSONDecoder().decode(RepoInfo.self, from: data)
    }

    // MARK: - 解析

    private static func message(from data: Data) -> String {
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let message = object["message"] as? String {
            return message
        }
        let text = String(data: data, encoding: .utf8) ?? ""
        return text.isEmpty ? "未知错误" : String(text.prefix(200))
    }

    private static func contentSHA(from data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let content = object["content"] as? [String: Any] else { return nil }
        return content["sha"] as? String
    }
}
