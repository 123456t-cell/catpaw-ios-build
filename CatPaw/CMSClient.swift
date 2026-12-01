import Foundation

/// 苹果CMS（MacCMS v10）采集接口直连，不需要任何服务端
final class CMSClient {

    // MARK: - 地址归一化

    static func base(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return s }
        if !s.lowercased().hasPrefix("http") {
            s = "https://" + s
        }
        if let q = s.firstIndex(of: "?") {
            s = String(s[..<q])
        }
        while s.hasSuffix("/") { s.removeLast() }
        if s.lowercased().contains("api.php") {
            return s + "/"
        }
        return s + "/api.php/provide/vod/"
    }

    static func fallbackBase(_ raw: String) -> String {
        var s = base(raw)
        if s.hasPrefix("https://") {
            s = "http://" + String(s.dropFirst(8))
        }
        return s
    }

    // MARK: - 请求

    private static func fetch(_ base: String, _ params: [String: String]) async throws -> Data {
        guard var comps = URLComponents(string: base) else { throw CatError.badURL }
        comps.queryItems = params.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = comps.url else { throw CatError.badURL }
        var req = URLRequest(url: url)
        req.timeoutInterval = 20
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15",
                     forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw CatError.http(0) }
        let head = String(data: data.prefix(400), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // 一堆采集站挂在 Cloudflare 后面，带 wd 的搜索会被判成人机
        if http.statusCode == 403 || http.statusCode == 503 || head.hasPrefix("<") {
            if head.contains("Just a moment") || head.contains("cf-") || head.lowercased().contains("cloudflare") {
                throw CatError.decode("这个接口开了 Cloudflare 防护，拒绝了搜索请求。用下面的分类直接浏览，或换一个接口")
            }
            if head.hasPrefix("<") {
                throw CatError.decode("接口返回的是网页不是数据，地址可能填错了，或者这个源要解析器才能用")
            }
            throw CatError.http(http.statusCode)
        }
        guard (200..<300).contains(http.statusCode) else { throw CatError.http(http.statusCode) }
        return data
    }

    /// https 不通就退回 http 再试一次
    private static func fetchWithFallback(_ raw: String, _ params: [String: String]) async throws -> Data {
        let primary = base(raw)
        do {
            return try await fetch(primary, params)
        } catch {
            let alt = fallbackBase(raw)
            if alt != primary { return try await fetch(alt, params) }
            throw error
        }
    }

    // MARK: - 分类

    static func home(_ raw: String) async throws -> [Category] {
        let data = try await fetchWithFallback(raw, ["ac": "list"])
        if let obj = try? JSONDecoder().decode(HomeResponse.self, from: data),
           let cats = obj.class, !cats.isEmpty {
            return cats
        }
        // 部分站 ac=list 不回 class，用通用分类兜底
        return [
            Category.make("1", "电影"),
            Category.make("2", "连续剧"),
            Category.make("3", "综艺"),
            Category.make("4", "动漫")
        ]
    }

    // MARK: - 列表

    static func page(_ raw: String, tid: String, page: Int) async throws -> (vods: [Vod], pageCount: Int) {
        let data = try await fetchWithFallback(raw, ["ac": "videolist", "t": tid, "pg": String(page)])
        if let obj = try? JSONDecoder().decode(CategoryResponse.self, from: data) {
            return (obj.list ?? [], max(1, obj.pagecount?.value ?? 1))
        }
        if let list = try? JSONDecoder().decode([Vod].self, from: data) {
            return (list, 1)
        }
        throw CatError.decode("列表格式不识别")
    }

    // MARK: - 详情

    static func detail(_ raw: String, id: String) async throws -> Vod? {
        let data = try await fetchWithFallback(raw, ["ac": "detail", "ids": id])
        if let obj = try? JSONDecoder().decode(CategoryResponse.self, from: data), let first = obj.list?.first {
            return first
        }
        if let obj = try? JSONDecoder().decode(SearchResponse.self, from: data), let first = obj.list?.first {
            return first
        }
        return nil
    }

    // MARK: - 搜索

    static func search(_ raw: String, wd: String) async throws -> [Vod] {
        if let data = try? await fetchWithFallback(raw, ["ac": "videolist", "wd": wd]),
           let obj = try? JSONDecoder().decode(SearchResponse.self, from: data),
           let list = obj.list, !list.isEmpty {
            return list
        }
        let data = try await fetchWithFallback(raw, ["ac": "detail", "wd": wd])
        if let obj = try? JSONDecoder().decode(SearchResponse.self, from: data) {
            return obj.list ?? []
        }
        return []
    }
}

extension Category {
    static func make(_ id: String, _ name: String) -> Category {
        Category(rawId: id, rawName: name)
    }
}
