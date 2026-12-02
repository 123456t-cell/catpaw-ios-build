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
    static let wencaiKey = "wencai_秒播"
    static let wencaiAPI = "wencai://builtin"
    static let mtqKey = "mtq_太奇"
    static let mtqAPI = "mtq://builtin"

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
        // 只保留量子，清掉以前内置过的其他采集源（用户自己加的源不动）
        let dropped = localSites.count
        localSites.removeAll { site in
            AppModel.stale.contains { site.api.contains($0) }
        }
        if localSites.count != dropped { saveLocalSites() }
        installWencai()
        installMtq()
        rebuildSites()
        if let site = localSites.first { selectedSite = site }
    }

    /// 内置「太奇秒播」，AppV7 私有协议，带独立 4K 线路
    private func installMtq() {
        let site = Site(key: AppModel.mtqKey, name: "太奇秒播", api: AppModel.mtqAPI, type: "3")
        localSites.removeAll { $0.api == AppModel.mtqAPI }
        let idx = localSites.firstIndex { $0.isWencai } ?? 0
        localSites.insert(site, at: min(idx + 1, localSites.count))
        saveLocalSites()
    }

    /// 内置「文采秒播」，作为默认源放在第一位，纯 App 内请求，不需要电脑
    private func installWencai() {
        let site = Site(key: AppModel.wencaiKey, name: "文采秒播", api: AppModel.wencaiAPI, type: "3")
        localSites.removeAll { $0.api == AppModel.wencaiAPI }
        localSites.insert(site, at: 0)
        saveLocalSites()
    }

    /// 以前内置过、现在不再保留的源域名
    static let stale = [
        "ffzyapi.com", "apibdzy.com", "mdzyapi.com", "hongniuzy2.com",
        "guangsuapi.com", "jszyapi.com", "jyzyapi.com", "huyaapi.com", "wujinapi.me"
    ]

    /// 首页首次出现时把默认源的分类和第一页拉出来
    func bootstrap() async {
        guard categories.isEmpty, let site = selectedSite else { return }
        await select(site: site)
    }

    // MARK: - 内置接口

    /// 只留量子一个源
    static let builtins: [(String, String)] = [
        ("量子", "https://lzizy.net/api.php/provide/vod/")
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
            let cats: [Category]
            if site.isWencai {
                cats = try await WencaiClient.home()
            } else if site.isMtq {
                cats = try await MtqClient.home()
            } else {
                cats = try await CMSClient.home(site.api)
            }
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
        if site.isWencai { return try await WencaiClient.page(tid: tid, page: p) }
        if site.isMtq { return try await MtqClient.page(tid: tid, page: p) }
        return try await CMSClient.page(site.api, tid: tid, page: p)
    }

    // MARK: - 详情 / 搜索 / 播放

    func detail(vod: Vod, site: Site) async throws -> Vod {
        if site.isWencai { return try await WencaiClient.detail(id: vod.id) }
        if site.isMtq { return try await MtqClient.detail(id: vod.id) }
        if let full = try await CMSClient.detail(site.api, id: vod.id) { return full }
        return vod
    }

    func search(_ keyword: String, site: Site) async throws -> [Vod] {
        if site.isWencai { return try await WencaiClient.search(keyword) }
        if site.isMtq { return try await MtqClient.search(keyword) }
        return try await CMSClient.search(site.api, wd: keyword)
    }

    /// 苹果CMS 的播放串本身就是直链，不需要二次解析
    /// 文采源的播放串是「nid|||vodId」，要在这里换出带 auth_key 的实时直链
    func playUrl(site: Site, flag: String, id: String) async throws -> String {
        if site.isWencai { return try await WencaiClient.play(raw: id, quality: flag) }
        if site.isMtq { return try await MtqClient.play(raw: id, flag: flag) }
        return id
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
        // 直接可播的线路排前面，解析页（share/html）靠后；4K 线路永远排最前
        out.sort { a, b in
            let a4 = a.flag.uppercased().contains("4K")
            let b4 = b.flag.uppercased().contains("4K")
            if a4 != b4 { return a4 }
            let sa = a.episodes.filter { $0.playable }.count
            let sb = b.episodes.filter { $0.playable }.count
            if sa != sb { return sa > sb }
            return a.episodes.count > b.episodes.count
        }
        return out
    }
}

// MARK: - 观看记录 / 搜索记录

struct HistoryEntry: Codable, Identifiable, Hashable {
    var vodId: String
    var vodName: String
    var vodPic: String
    var siteAPI: String
    var siteName: String
    var episode: String
    var progress: Double
    var duration: Double
    var updated: Date

    var id: String { vodId + "@" + siteAPI }
    var percent: Double {
        guard duration > 0 else { return 0 }
        return min(max(progress / duration, 0), 1)
    }

    var vod: Vod { Vod.make(id: vodId, name: vodName, pic: vodPic) }
    var site: Site {
        // 注意别把太奇/文采当成普通 CMS：它们的 key 前缀会被当成“网页地址”站点逻辑处理
        let key = siteAPI.hasPrefix("wencai://") ? AppModel.wencaiKey
            : (siteAPI.hasPrefix("mtq://") ? AppModel.mtqKey : "cms_" + siteName)
        return Site(key: key, name: siteName, api: siteAPI, type: "1")
    }
}

enum WatchStore {
    private static let key = "catpaw.watchHistory"

    static func all() -> [HistoryEntry] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let list = try? JSONDecoder().decode([HistoryEntry].self, from: data) else { return [] }
        return list
    }

    static func save(_ list: [HistoryEntry]) {
        if let data = try? JSONEncoder().encode(list) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    static func upsert(_ e: HistoryEntry) {
        var list = all()
        list.removeAll { $0.id == e.id }
        list.insert(e, at: 0)
        if list.count > 60 { list = Array(list.prefix(60)) }
        save(list)
    }

    static func update(vodId: String, siteAPI: String, episode: String? = nil,
                       progress: Double? = nil, duration: Double? = nil) {
        var list = all()
        guard let i = list.firstIndex(where: { $0.vodId == vodId && $0.siteAPI == siteAPI }) else { return }
        if let ep = episode { list[i].episode = ep }
        if let p = progress { list[i].progress = p }
        if let d = duration { list[i].duration = d }
        list[i].updated = Date()
        save(list)
    }

    static func remove(_ id: String) {
        var list = all()
        list.removeAll { $0.id == id }
        save(list)
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}

enum SearchStore {
    private static let key = "catpaw.searchHistory"

    static func all() -> [String] {
        UserDefaults.standard.stringArray(forKey: key) ?? []
    }

    static func add(_ kw: String) {
        let t = kw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        var list = all()
        list.removeAll { $0 == t }
        list.insert(t, at: 0)
        if list.count > 30 { list = Array(list.prefix(30)) }
        UserDefaults.standard.set(list, forKey: key)
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}

extension Vod {
    /// 从观看记录里还原出一部片子（只需要 id、名字、封面就够进详情页）
    static func make(id: String, name: String, pic: String?) -> Vod {
        var dict: [String: Any] = ["vod_id": id, "vod_name": name]
        if let pic = pic, !pic.isEmpty { dict["vod_pic"] = pic }
        if let data = try? JSONSerialization.data(withJSONObject: dict),
           let v = try? JSONDecoder().decode(Vod.self, from: data) {
            return v
        }
        let fallback = Data(#"{"vod_id":"0","vod_name":"未知"}"#.utf8)
        return try! JSONDecoder().decode(Vod.self, from: fallback)
    }
}
