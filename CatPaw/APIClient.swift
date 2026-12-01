import Foundation

/// 与 TVBox 兼容的猫爪服务端通信层
final class APIClient {
    let base: URL

    init(base: URL) {
        self.base = base
    }

    // MARK: - 地址拼接

    func absolute(_ api: String) -> URL? {
        if api.lowercased().hasPrefix("http") {
            return URL(string: api)
        }
        guard let u = URL(string: api, relativeTo: base) else { return nil }
        return u.absoluteURL
    }

    /// 把服务端返回的 127.0.0.1 / 0.0.0.0 代理地址换成本机可达的 host
    func normalizeStreamURL(_ raw: String) -> String {
        guard !raw.isEmpty else { return raw }
        if raw.hasPrefix("http") {
            var s = raw
            if let host = base.host {
                for loop in ["127.0.0.1", "0.0.0.0", "localhost", "::1"] {
                    s = s.replacingOccurrences(of: "http://\(loop):", with: "http://\(host):")
                }
            }
            if s.hasPrefix("//") {
                s = (base.scheme ?? "http") + ":" + s
            }
            return s
        }
        if raw.hasPrefix("/") {
            let origin = "\(base.scheme ?? "http")://\(base.host ?? "")\(base.port.map { ":\($0)" } ?? "")"
            return origin + raw
        }
        return raw
    }

    // MARK: - 底层请求

    private func request(_ url: URL, body: [String: Any]? = nil, timeout: TimeInterval = 25) async throws -> Data {
        var req = URLRequest(url: url)
        req.timeoutInterval = timeout
        req.setValue("CatPaw/1.0 (iPhone; iOS)", forHTTPHeaderField: "User-Agent")
        if let body = body {
            req.httpMethod = "POST"
            req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body, options: [])
        }

        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw CatError.http(0) }
        guard (200..<300).contains(http.statusCode) else { throw CatError.http(http.statusCode) }
        return data
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw CatError.decode(error.localizedDescription)
        }
    }

    // MARK: - 接口

    func config() async throws -> ConfigResponse {
        let url = base.appendingPathComponent("config")
        let data = try await request(url)
        return try decode(ConfigResponse.self, from: data)
    }

    func home(site: Site) async throws -> HomeResponse {
        guard let url = absolute(site.api)?.appendingPathComponent("home") else { throw CatError.badURL }
        let data = try await request(url, body: [:])
        return try decode(HomeResponse.self, from: data)
    }

    func category(site: Site, id: String, page: Int, filters: [String: String]? = nil) async throws -> [Vod] {
        guard let url = absolute(site.api)?.appendingPathComponent("category") else { throw CatError.badURL }
        var body: [String: Any] = ["id": id, "page": page, "filter": false]
        if let filters = filters, !filters.isEmpty {
            body["filter"] = true
            body["filters"] = filters
        }
        let data = try await request(url, body: body)
        // 不同源偶尔直接返回数组
        if let list = try? JSONDecoder().decode([Vod].self, from: data) {
            return list
        }
        return try decode(CategoryResponse.self, from: data).list ?? []
    }

    func detail(site: Site, id: String) async throws -> Vod? {
        guard let url = absolute(site.api)?.appendingPathComponent("detail") else { throw CatError.badURL }
        var data = try await request(url, body: ["id": id])
        if data.isEmpty {
            data = try await request(url, body: ["ids": id])
        }
        if let obj = try? JSONDecoder().decode(CategoryResponse.self, from: data), let first = obj.list?.first {
            return first
        }
        if let arr = try? JSONDecoder().decode([Vod].self, from: data), let first = arr.first {
            return first
        }
        return nil
    }

    func search(site: Site, keyword: String) async throws -> [Vod] {
        guard let url = absolute(site.api)?.appendingPathComponent("search") else { throw CatError.badURL }
        let data = try await request(url, body: ["wd": keyword, "quick": false])
        if let list = try? JSONDecoder().decode([Vod].self, from: data) {
            return list
        }
        return try decode(SearchResponse.self, from: data).list ?? []
    }

    func play(site: Site, flag: String, id: String) async throws -> [(name: String, url: String)] {
        guard let url = absolute(site.api)?.appendingPathComponent("play") else { throw CatError.badURL }
        let data = try await request(url, body: ["flag": flag, "id": id], timeout: 40)
        let resp = try decode(PlayResponse.self, from: data)
        let raw = resp.url?.routes ?? []
        return raw.map { ($0.name, normalizeStreamURL($0.url)) }
            .filter { !$0.url.isEmpty }
    }

    /// 图片地址也做一次规范（部分源用相对路径）
    func imageURL(_ raw: String?) -> URL? {
        guard var s = raw, !s.isEmpty else { return nil }
        s = normalizeStreamURL(s)
        return URL(string: s)
    }
}
