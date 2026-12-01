import Foundation
import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    static let endpointKey = "catpaw.endpoint"
    static let cmsKey = "catpaw.cmsSites"

    @Published var endpointText: String = UserDefaults.standard.string(forKey: AppModel.endpointKey) ?? ""
    @Published var connected: Bool = false
    @Published var serverOnline: Bool = false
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
    private var serverSites: [Site] = []
    @Published var localSites: [Site] = []

    init() {
        loadLocalSites()
        if localSites.isEmpty { installBuiltins() }
        rebuildSites()
        if let site = localSites.first { selectedSite = site }
    }

    // MARK: - 内置接口

    /// 实测可直接播放的苹果CMS v10 采集接口
    static let builtins: [(String, String)] = [
        ("非凡", "https://api.ffzyapi.com/api.php/provide/vod/"),
        ("百度", "https://api.apibdzy.com/api.php/provide/vod/"),
        ("魔都", "https://www.mdzyapi.com/api.php/provide/vod/"),
        ("红牛", "https://www.hongniuzy2.com/api.php/provide/vod/"),
        ("光速", "https://api.guangsuapi.com/api.php/provide/vod/"),
        ("极速", "https://jszyapi.com/api.php/provide/vod/"),
        ("金鹰", "https://jyzyapi.com/api.php/provide/vod/"),
        ("虎牙", "https://www.huyaapi.com/api.php/provide/vod/"),
        ("无尽", "https://api.wujinapi.me/api.php/provide/vod/")
    ]

    /// 第一次打开时铺上推荐接口，省得手动一个个加
    func installBuiltins() {
        for (name, api) in AppModel.builtins {
            let key = "cms_\(name)"
            if let idx = localSites.firstIndex(where: { $0.api == api }) {
                localSites[idx] = Site(key: key, name: name, api: api, type: "1")
            } else {
                localSites.append(Site(key: key, name: name, api: api, type: "1"))
            }
        }
        saveLocalSites()
        rebuildSites()
        if selectedSite == nil { selectedSite = localSites.first }
    }

    // MARK: - 地址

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

    // MARK: - 苹果CMS 接口

    func addCMS(_ raw: String, name: String? = nil) async -> Bool {
        let api = CMSClient.base(raw)
        loading = true
        errorText = nil
        defer { loading = false }

        do {
            let cats = try await CMSClient.home(api)
            guard !cats.isEmpty else {
                errorText = "接口连上了，但没返回分类"
                return false
            }
            let title = (name?.isEmpty == false) ? name! : (URL(string: api)?.host ?? "苹果CMS")
            let key = "cms_" + (URL(string: api)?.host ?? UUID().uuidString)
            if let idx = localSites.firstIndex(where: { $0.api == api }) {
                localSites[idx] = Site(key: key, name: title, api: api, type: "1")
                rebuildSites()
                selectedSite = localSites[idx]
            } else {
                let site = Site(key: key, name: title, api: api, type: "1")
                localSites.append(site)
                saveLocalSites()
                rebuildSites()
                selectedSite = site
            }
            categories = cats
            connected = true
            if let site = selectedSite {
                await loadFirstCategory(site: site)
            }
            return true
        } catch {
            errorText = "接口连不上：\(error.localizedDescription)"
            return false
        }
    }

    func removeCMS(_ site: Site) {
        localSites.removeAll { $0.api == site.api }
        saveLocalSites()
        rebuildSites()
        if selectedSite?.api == site.api {
            selectedSite = sites.first
            categories = []
            items = []
        }
    }

    // MARK: - 服务端连接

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
                serverOnline = false
                return
            }
            client = api
            serverSites = list
            endpointText = url.absoluteString
            UserDefaults.standard.set(url.absoluteString, forKey: AppModel.endpointKey)
            serverOnline = true
            rebuildSites()
            let preferred = list.first { $0.key.contains("wanou") }
                ?? list.first { $0.key.contains("muou") }
                ?? list[0]
            selectedSite = preferred
            await loadFirstCategory(site: preferred)
        } catch {
            serverOnline = false
            connected = !sites.isEmpty
            errorText = "连接失败：\(error.localizedDescription)"
        }
    }

    func disconnectServer() {
        client = nil
        serverSites = []
        serverOnline = false
        UserDefaults.standard.removeObject(forKey: AppModel.endpointKey)
        rebuildSites()
        if let first = sites.first {
            selectedSite = first
            Task { await loadFirstCategory(site: first) }
        } else {
            selectedSite = nil
            categories = []
            items = []
        }
    }

    // MARK: - 站点与列表

    private func rebuildSites() {
        sites = serverSites + localSites
        connected = !sites.isEmpty
    }

    private func saveLocalSites() {
        let arr = localSites.map { ["key": $0.key, "name": $0.name, "api": $0.api] }
        UserDefaults.standard.set(arr, forKey: AppModel.cmsKey)
    }

    private func loadLocalSites() {
        guard let arr = UserDefaults.standard.array(forKey: AppModel.cmsKey) as? [[String: String]] else { return }
        localSites = arr.compactMap { d in
            guard let api = d["api"], let name = d["name"], let key = d["key"] else { return nil }
            return Site(key: key, name: name, api: api, type: "1")
        }
    }

    func select(site: Site) async {
        selectedSite = site
        await loadFirstCategory(site: site)
    }

    private func loadFirstCategory(site: Site) async {
        categories = []
        currentCategory = nil
        items = []
        page = 1
        pageCount = 1
        loading = true
        errorText = nil
        defer { loading = false }

        do {
            let cats = try await categories(for: site)
            categories = cats
            guard let first = cats.first else {
                errorText = "这个源没有分类"
                return
            }
            currentCategory = first
            let result = try await list(site: site, tid: first.id, page: 1)
            items = result.vods
            pageCount = result.pageCount
            if items.isEmpty { errorText = "该分类没有内容" }
        } catch {
            errorText = error.localizedDescription
        }
    }

    func loadCategory(_ cat: Category) async {
        guard let site = selectedSite else { return }
        currentCategory = cat
        items = []
        page = 1
        loading = true
        errorText = nil
        defer { loading = false }
        do {
            let result = try await list(site: site, tid: cat.id, page: 1)
            items = result.vods
            pageCount = result.pageCount
            if items.isEmpty { errorText = "该分类没有内容" }
        } catch {
            errorText = error.localizedDescription
        }
    }

    func loadMore() async {
        guard !loadingMore, let site = selectedSite, let cat = currentCategory else { return }
        guard page < pageCount else { return }
        loadingMore = true
        defer { loadingMore = false }
        let next = page + 1
        do {
            let result = try await list(site: site, tid: cat.id, page: next)
            let exist = Set(items.map { $0.id })
            items.append(contentsOf: result.vods.filter { !exist.contains($0.id) })
            page = next
            pageCount = max(result.pageCount, page)
        } catch {
            pageCount = page
        }
    }

    private func categories(for site: Site) async throws -> [Category] {
        switch site.kind {
        case .cms:
            return try await CMSClient.home(site.api)
        case .spider:
            guard let api = client else { throw CatError.badURL }
            let home = try await api.home(site: site)
            return home.class ?? []
        }
    }

    private func list(site: Site, tid: String, page p: Int) async throws -> (vods: [Vod], pageCount: Int) {
        switch site.kind {
        case .cms:
            return try await CMSClient.page(site.api, tid: tid, page: p)
        case .spider:
            guard let api = client else { throw CatError.badURL }
            let vods = try await api.category(site: site, id: tid, page: p)
            return (vods, vods.isEmpty ? 0 : 2)
        }
    }

    // MARK: - 详情 / 搜索 / 播放

    func detail(vod: Vod, site: Site) async throws -> Vod {
        switch site.kind {
        case .cms:
            if let full = try await CMSClient.detail(site.api, id: vod.id) { return full }
            return vod
        case .spider:
            guard let api = client else { throw CatError.badURL }
            if let full = try await api.detail(site: site, id: vod.id) { return full }
            return vod
        }
    }

    func search(_ keyword: String, site: Site) async throws -> [Vod] {
        switch site.kind {
        case .cms:
            return try await CMSClient.search(site.api, wd: keyword)
        case .spider:
            guard let api = client else { throw CatError.badURL }
            return try await api.search(site: site, keyword: keyword)
        }
    }

    /// 只有 spider 源需要二次解析；苹果CMS 的播放串本身就是直链
    func playUrl(site: Site, flag: String, id: String) async throws -> String {
        guard site.kind == .spider else { return id }
        guard let api = client else { throw CatError.badURL }
        let routes = try await api.play(site: site, flag: flag, id: id)
        let best = routes.first(where: { $0.name.contains("代理") })
            ?? routes.first(where: { $0.name.contains("原画") })
            ?? routes.first
        guard let pick = best else { throw CatError.empty }
        return pick.url
    }

    func image(_ raw: String?) -> URL? {
        guard var s = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        if s.hasPrefix("//") { s = "https:" + s }
        if s.lowercased().hasPrefix("http") { return URL(string: s) }
        if let base = client?.base {
            return URL(string: s, relativeTo: base)?.absoluteURL
        }
        return URL(string: s)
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

    var playable: Bool { Episode.isMediaURL(raw) }

    /// 判断一个地址是不是可以直接交给播放器的媒体地址
    static func isMediaURL(_ s: String) -> Bool {
        let l = s.lowercased()
        if l.contains(".m3u8") || l.contains(".mp4") || l.contains(".flv") { return true }
        return false
    }

    static func parse(_ detail: Vod) -> [(flag: String, episodes: [Episode])] {
        let flags = (detail.vod_play_from ?? "").components(separatedBy: "$$$")
        let groups = (detail.vod_play_url ?? "").components(separatedBy: "$$$")
        var out: [(flag: String, episodes: [Episode])] = []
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
        // 直接可播的线路排前面，解析页（share/html）靠后
        out.sort { a, b in
            let sa = a.episodes.filter { $0.playable }.count
            let sb = b.episodes.filter { $0.playable }.count
            if sa != sb { return sa > sb }
            return a.episodes.count > b.episodes.count
        }
        return out
    }
}
