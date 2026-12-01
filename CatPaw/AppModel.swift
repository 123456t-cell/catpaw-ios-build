import Foundation
import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    static let endpointKey = "catpaw.endpoint"

    @Published var endpointText: String = UserDefaults.standard.string(forKey: AppModel.endpointKey) ?? ""
    @Published var connected: Bool = false
    @Published var sites: [Site] = []
    @Published var selectedSite: Site?
    @Published var categories: [Category] = []
    @Published var currentCategory: Category?
    @Published var items: [Vod] = []
    @Published var loading: Bool = false
    @Published var loadingMore: Bool = false
    @Published var errorText: String?
    @Published var page: Int = 1
    @Published var pageCount: Int = 1

    private var client: APIClient?

    // MARK: - 地址处理

    static func makeBaseURL(_ raw: String) -> URL? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if !s.lowercased().hasPrefix("http") { s = "http://" + s }
        while s.hasSuffix("/") { s.removeLast() }
        for suffix in ["/config", "/config.json", "/website", "/index.html"] where s.hasSuffix(suffix) {
            s = String(s.dropLast(suffix.count))
        }
        while s.hasSuffix("/") { s.removeLast() }
        guard let url = URL(string: s), url.host != nil else { return nil }
        return url
    }

    var baseURL: URL? { client?.base }

    // MARK: - 连接

    func connect(_ text: String? = nil) async {
        let raw = text ?? endpointText
        guard let url = AppModel.makeBaseURL(raw) else {
            errorText = "地址不对，例如 192.168.0.105:2333"
            return
        }
        loading = true
        errorText = nil
        defer { loading = false }

        let api = APIClient(base: url)
        do {
            let cfg = try await api.config()
            let list = (cfg.video?.sites ?? []).filter { !$0.api.isEmpty }
            guard !list.isEmpty else {
                errorText = "连上了，但没读到站点列表"
                connected = false
                return
            }
            client = api
            sites = list
            endpointText = url.absoluteString
            UserDefaults.standard.set(url.absoluteString, forKey: AppModel.endpointKey)
            connected = true
            // 优先带「荐」/豆瓣这类有内容的源
            let preferred = list.first { $0.key.contains("wanou") }
                ?? list.first { $0.key.contains("muou") }
                ?? list.first { $0.key.contains("douban") }
                ?? list[0]
            await select(site: preferred)
        } catch {
            connected = false
            errorText = "连接失败：\(error.localizedDescription)"
        }
    }

    func disconnect() {
        client = nil
        connected = false
        sites = []
        selectedSite = nil
        categories = []
        items = []
        UserDefaults.standard.removeObject(forKey: AppModel.endpointKey)
    }

    // MARK: - 站点与列表

    func select(site: Site) async {
        selectedSite = site
        categories = []
        currentCategory = nil
        items = []
        page = 1
        pageCount = 1
        loading = true
        errorText = nil
        defer { loading = false }

        guard let api = client else { return }
        do {
            let home = try await api.home(site: site)
            categories = home.class ?? []
            if let preload = home.list, !preload.isEmpty {
                items = preload
            }
            if let first = categories.first {
                currentCategory = first
                let firstPage = try await api.category(site: site, id: first.id, page: 1)
                if !firstPage.isEmpty { items = firstPage }
            }
            if items.isEmpty {
                errorText = "这个站点暂时没有内容，换个站点试试"
            }
        } catch {
            errorText = error.localizedDescription
        }
    }

    func loadCategory(_ cat: Category) async {
        guard let site = selectedSite, let api = client else { return }
        currentCategory = cat
        page = 1
        items = []
        loading = true
        errorText = nil
        defer { loading = false }
        do {
            items = try await api.category(site: site, id: cat.id, page: 1)
            if items.isEmpty { errorText = "该分类没有内容" }
        } catch {
            errorText = error.localizedDescription
        }
    }

    func loadMore() async {
        guard !loadingMore, let site = selectedSite, let cat = currentCategory, let api = client else { return }
        guard page < pageCount || pageCount == 1 else { return }
        loadingMore = true
        defer { loadingMore = false }
        let next = page + 1
        do {
            let list = try await api.category(site: site, id: cat.id, page: next)
            if list.isEmpty {
                pageCount = page
                return
            }
            // 去掉重复
            let exist = Set(items.map { $0.id })
            items.append(contentsOf: list.filter { !exist.contains($0.id) })
            page = next
            pageCount = max(page, pageCount)
            if next >= 8 { pageCount = min(pageCount, next) }
        } catch {
            pageCount = page
        }
    }

    // MARK: - 详情 / 搜索 / 播放

    func detail(vod: Vod, site: Site) async throws -> Vod {
        guard let api = client else { throw CatError.badURL }
        if let full = try await api.detail(site: site, id: vod.id) {
            return full
        }
        return vod
    }

    func search(_ keyword: String, site: Site) async throws -> [Vod] {
        guard let api = client else { throw CatError.badURL }
        return try await api.search(site: site, keyword: keyword)
    }

    func playUrl(site: Site, flag: String, id: String) async throws -> String {
        guard let api = client else { throw CatError.badURL }
        let routes = try await api.play(site: site, flag: flag, id: id)
        // 优先直链（网盘 CDN 直连，不占服务器带宽）；失败再退服务端代理
        let best = routes.first(where: { $0.name.contains("原画") || $0.name.contains("高清") })
            ?? routes.first(where: { $0.name.contains("代理") })
            ?? routes.first
        guard let pick = best else { throw CatError.empty }
        return pick.url
    }

    func image(_ raw: String?) -> URL? {
        client?.imageURL(raw)
    }

    func site(forKey key: String) -> Site? {
        sites.first { $0.key == key }
    }
}

// MARK: - 播放串解析

struct Episode: Identifiable, Hashable {
    let id = UUID()
    let title: String
    let raw: String

    static func parse(_ detail: Vod) -> [(flag: String, episodes: [Episode])] {
        let flags = (detail.vod_play_from ?? "").components(separatedBy: "$$$")
        let groups = (detail.vod_play_url ?? "").components(separatedBy: "$$$")
        var out: [(String, [Episode])] = []
        for (i, group) in groups.enumerated() {
            let flag = i < flags.count ? flags[i] : "线路\(i + 1)"
            let eps = group.components(separatedBy: "#").compactMap { piece -> Episode? in
                let trimmed = piece.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return nil }
                if let r = trimmed.range(of: "$") {
                    let title = String(trimmed[..<r.lowerBound])
                    let link = String(trimmed[r.upperBound...])
                    return Episode(title: title.isEmpty ? "正片" : title, raw: link)
                }
                return Episode(title: trimmed, raw: trimmed)
            }
            if !eps.isEmpty { out.append((flag, eps)) }
        }
        return out
    }
}
