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

// MARK: - 弹幕（LogVar 弹幕 API，DanDanPlay 兼容协议）

final class DanmakuClient {
    static let base = "https://dm3.hamapi.shop/87654321"

    private static func get(_ path: String, timeout: Double = 30) async throws -> Data {
        guard let url = URL(string: base + path) else { throw CatError.badURL }
        var req = URLRequest(url: url)
        req.timeoutInterval = timeout
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15",
                     forHTTPHeaderField: "User-Agent")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw CatError.http(0) }
        guard (200..<300).contains(http.statusCode) else { throw CatError.http(http.statusCode) }
        return data
    }

    private static func enc(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? s
    }

    /// 按剧名搜动漫/剧集条目
    static func search(_ keyword: String) async throws -> [DanmakuAnime] {
        let data = try await get("/api/v2/search/anime?keyword=\(enc(keyword))")
        return (try? JSONDecoder().decode(DanmakuAnimeList.self, from: data))?.animes ?? []
    }

    /// 按剧名搜集数分组
    static func episodes(_ keyword: String) async throws -> [DanmakuAnimeEpisodes] {
        let path = "/api/v2/search/episodes?anime=\(enc(keyword))"
        do {
            let data = try await get(path)
            return (try? JSONDecoder().decode(DanmakuEpisodeList.self, from: data))?.animes ?? []
        } catch {
            // 这个接口偶尔握手超时，再给一次机会
            let data = try await get(path, timeout: 45)
            return (try? JSONDecoder().decode(DanmakuEpisodeList.self, from: data))?.animes ?? []
        }
    }

    /// 拉某一集的全部弹幕
    static func comments(_ episodeId: Int) async throws -> [Danmaku] {
        let path = "/api/v2/comment/\(episodeId)?withRelated=true&chConvert=1"
        var data: Data
        do {
            data = try await get(path, timeout: 90)
        } catch {
            data = try await get(path, timeout: 90)
        }
        let raws = (try? JSONDecoder().decode(DanmakuRawList.self, from: data))?.comments ?? []
        return raws.compactMap { Danmaku.make(from: $0) }.sorted { $0.time < $1.time }
    }

    /// 把「十万狂花入梦来(2026)【国产剧】from youku」洗成「十万狂花入梦来」
    static func cleanTitle(_ s: String) -> String {
        var t = s
        if let r = t.range(of: "(?i)\\s*from\\s+\\S+", options: .regularExpression) {
            t = String(t[..<r.lowerBound])
        }
        t = t.replacingOccurrences(of: "【[^】]*】", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\s*\\(\\d{4}\\)", with: "", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespaces)
    }

    /// 从「剧名·第01集」这类标题里拆出剧名和集号
    static func guess(_ raw: String) -> (name: String, episode: Int?) {
        var s = raw
        var ep: Int? = nil
        if let r = s.range(of: "[第第]\\s*\\d+\\s*[集话話]", options: .regularExpression) {
            let digits = s[r].filter { $0.isNumber }
            ep = Int(digits)
            s = String(s[..<r.lowerBound])
        } else if let r = s.range(of: "(?:·|—|-|_|：|:)\\s*(?:EP|ep|E|e)?\\d{1,4}\\s*$",
                                  options: .regularExpression) {
            // 「宝珠 · 1」「名侦探柯南 · 1024」这类只有集号、没有“第…集”的标题
            let digits = s[r].filter { $0.isNumber }
            ep = Int(digits)
            s = String(s[..<r.lowerBound])
        }
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: " ·-—_【】[]()（）"))
        if s.isEmpty { s = raw }
        return (s, ep)
    }

    /// 一集弹幕：先挑最贴近剧名的一组，再按集号精确取那一集
    static func resolve(_ groups: [DanmakuAnimeEpisodes], episode: Int?,
                        name: String? = nil) async -> [Danmaku] {
        guard !groups.isEmpty else { return [] }
        let want = max(episode ?? 1, 1)

        // 同名不同版本的组很多，先按剧名接近度排一遍
        let ranked = groups.sorted { titleScore($0.title, name) > titleScore($1.title, name) }
        let best = ranked.first { $0.count >= want && titleScore($0.title, name) >= 1 }
            ?? groups.first { $0.count >= want }
            ?? groups[0]

        let eps = best.list
        guard !eps.isEmpty else { return [] }

        // 弹幕库的集标题一般带「第N集」，按它匹配比按下标准确
        // —— 库里常有预告、花絮、第0集，纯序号会整体错一位
        if let idx = eps.firstIndex(where: { epNumber($0.title) == want }) {
            return (try? await comments(eps[idx].episodeId)) ?? []
        }
        let idx = min(max(want - 1, 0), eps.count - 1)
        return (try? await comments(eps[idx].episodeId)) ?? []
    }

    /// 集标题里的集号：「【youku】 第12集」→ 12
    static func epNumber(_ s: String) -> Int? {
        guard let r = s.range(of: "\\d+", options: .regularExpression) else { return nil }
        return Int(s[r])
    }

    private static func titleScore(_ title: String, _ name: String?) -> Int {
        guard let name = name, !name.isEmpty else { return 0 }
        let t = cleanTitle(title)
        if t == name { return 3 }
        if t.contains(name) { return 2 }
        if name.contains(t) { return 1 }
        return 0
    }

    /// 播放时自动匹配弹幕；episodeHint 是当前播的集号，优先于标题猜测
    static func autoLoad(title: String, episodeHint: Int? = nil) async -> [Danmaku] {
        let (name, guessed) = guess(title)
        let ep = episodeHint ?? guessed

        // 直接用剧名搜剧集——注意不能拿带年份/来源的完整标题去搜，那样一条都搜不到
        if let groups = try? await episodes(name), !groups.isEmpty {
            return await resolve(groups, episode: ep, name: name)
        }

        // 兜底：先搜条目，把标题洗干净再搜剧集
        if let animes = try? await search(name), let first = animes.first {
            let clean = cleanTitle(first.animeTitle)
            if let groups = try? await episodes(clean), !groups.isEmpty {
                return await resolve(groups, episode: ep, name: name)
            }
        }
        return []
    }
}
