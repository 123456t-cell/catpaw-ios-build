import Foundation
import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    static let cmsKey = "catpaw.cmsSites"

    @Published var connected = false
    @Published var sites: [Site] = []
    @Published var selectedSite: Site?
    @Published var categories: [Category] = []
    @Published var currentCategory: Category?
    @Published var items: [Vod] = []
    @Published var loading = false
    @Published var loadingMore = false
    @Published var errorText: String?
    @Published var page = 1
    @Published var pageCount = 1

    @Published var localSites: [Site] = []

    private static let lzKey = "catpaw.addedLzizy"
    private static let lzAPI = "https://lzizy.net/api.php/provide/vod/"

    init() {
        loadLocalSites()
        if localSites.isEmpty { installBuiltins() }
        // 老版本升级上来时补一次量子资源，并放到第一位当默认源
        if !UserDefaults.standard.bool(forKey: AppModel.lzKey) {
            if !localSites.contains(where: { $0.api == AppModel.lzAPI }) {
                localSites.insert(Site(key: "cms_量子", name: "量子", api: AppModel.lzAPI, type: "1"), at: 0)
                saveLocalSites()
            }
            UserDefaults.standard.set(true, forKey: AppModel.lzKey)
        }
        // 清掉搜索被 Cloudflare 挡、实际不可用的老源
        let dropped = localSites.count
        localSites.removeAll { site in AppModel.unusable.contains { site.api.contains($0) } }
        if localSites.count != dropped { saveLocalSites() }
        rebuildSites()
        if let site = localSites.first { selectedSite = site }
    }

    /// 这些源能浏览但搜索一律返回 Cloudflare 人机验证，留着重试没意义
    static let unusable = [
        "guangsuapi.com", "jszyapi.com", "jyzyapi.com", "huyaapi.com", "wujinapi.me"
    ]

    /// 首页首次出现时把默认源的分类和第一页拉出来
    func bootstrap() async {
        guard categories.isEmpty, let site = selectedSite else { return }
        await select(site: site)
    }

    // MARK: - 内置接口

    /// 实测能搜、能播的苹果CMS v10 采集接口（第一项为默认源，搜索全部可用）
    static let builtins: [(String, String)] = [
        ("量子", "https://lzizy.net/api.php/provide/vod/"),
        ("非凡", "https://api.ffzyapi.com/api.php/provide/vod/"),
        ("百度", "https://api.apibdzy.com/api.php/provide/vod/"),
        ("魔都", "https://www.mdzyapi.com/api.php/provide/vod/"),
        ("红牛", "https://www.hongniuzy2.com/api.php/provide/vod/")
    ]

    func installBuiltins() {
        for (name, api) in AppModel.builtins {
            let key = "cms_\(name)"
            if let idx = localSites.firstIndex(where: { $0.api == api }) {
                localSites[idx] = Site(key: key, name: name, api: api, type: "1")
            } else if api == AppModel.lzAPI {
                localSites.insert(Site(key: key, name: name, api: api, type: "1"), at: 0)
            } else {
                localSites.append(Site(key: key, name: name, api: api, type: "1"))
            }
        }
        UserDefaults.standard.set(true, forKey: AppModel.lzKey)
        saveLocalSites()
        rebuildSites()
        if selectedSite == nil { selectedSite = localSites.first }
    }

    // MARK: - 增删接口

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

    // MARK: - 站点与列表

    private func rebuildSites() {
        sites = localSites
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
            let cats = try await CMSClient.home(site.api)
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

    private func list(site: Site, tid: String, page p: Int) async throws -> (vods: [Vod], pageCount: Int) {
        try await CMSClient.page(site.api, tid: tid, page: p)
    }

    // MARK: - 详情 / 搜索 / 播放

    func detail(vod: Vod, site: Site) async throws -> Vod {
        if let full = try await CMSClient.detail(site.api, id: vod.id) { return full }
        return vod
    }

    func search(_ keyword: String, site: Site) async throws -> [Vod] {
        try await CMSClient.search(site.api, wd: keyword)
    }

    /// 苹果CMS 的播放串本身就是直链，不需要二次解析
    func playUrl(site: Site, flag: String, id: String) async throws -> String {
        id
    }

    func image(_ raw: String?) -> URL? {
        guard var s = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        if s.hasPrefix("//") { s = "https:" + s }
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
