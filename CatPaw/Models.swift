import Foundation

/// 兼容后端返回 String / Int / Double 的字符串字段
struct FlexString: Decodable, Hashable {
    let value: String

    init(_ v: String) { value = v }

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let s = try? c.decode(String.self) {
            value = s
        } else if let i = try? c.decode(Int.self) {
            value = String(i)
        } else if let d = try? c.decode(Double.self) {
            value = String(Int(d))
        } else {
            value = ""
        }
    }
}

struct FlexInt: Decodable, Hashable {
    let value: Int

    init(_ v: Int) { value = v }

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let i = try? c.decode(Int.self) {
            value = i
        } else if let d = try? c.decode(Double.self) {
            value = Int(d)
        } else if let s = try? c.decode(String.self) {
            value = Int(s) ?? 0
        } else {
            value = 0
        }
    }
}

// MARK: - 配置

struct ConfigResponse: Decodable {
    let video: VideoSection?
}

struct VideoSection: Decodable {
    let sites: [Site]?
}

struct Site: Decodable, Identifiable, Hashable {
    let key: String
    let name: String
    let api: String
    let type: FlexString?
    let searchable: FlexString?

    var id: String { key }

    /// 是否支持搜索（缺省视为支持）
    var canSearch: Bool {
        guard let s = searchable?.value, !s.isEmpty else { return true }
        return s != "0"
    }

    /// 苹果CMS 直连接口 / 需要服务端的 spider
    var kind: SiteKind {
        let t = type?.value ?? ""
        if t == "1" || t == "0" { return .cms }
        let lower = api.lowercased()
        if lower.contains("api.php") || lower.contains("provide/vod") { return .cms }
        return .spider
    }

    /// 内置的「文采|秒播」源，走 App 本地签名，不经过任何服务端
    var isWencai: Bool { api.hasPrefix("wencai://") }

    /// 内置「太奇|秒播」（AppV7 协议）
    var isMtq: Bool { api.hasPrefix("mtq://") }

    init(key: String, name: String, api: String, type: String = "1") {
        self.key = key
        self.name = name
        self.api = api
        self.type = FlexString(type)
        self.searchable = FlexString("1")
    }

    enum CodingKeys: String, CodingKey {
        case key, name, api, type, searchable
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = (try? c.decode(String.self, forKey: .key)) ?? ""
        name = (try? c.decode(String.self, forKey: .name)) ?? key
        api = (try? c.decode(String.self, forKey: .api)) ?? ""
        type = try? c.decode(FlexString.self, forKey: .type)
        searchable = try? c.decode(FlexString.self, forKey: .searchable)
    }
}

enum SiteKind: String, Codable {
    case cms
    case spider
}

// MARK: - 首页 / 分类

struct HomeResponse: Decodable {
    let `class`: [Category]?
    let filters: [String: [FilterGroup]]?
    let list: [Vod]?

    enum CodingKeys: String, CodingKey {
        case `class`, filters, list
    }
}

struct Category: Decodable, Identifiable, Hashable {
    let type_id: FlexString
    let type_name: String

    var id: String { type_id.value }
    var title: String { type_name.isEmpty ? "分类" : type_name }

    enum CodingKeys: String, CodingKey {
        case type_id, type_name
    }

    init(rawId: String, rawName: String) {
        type_id = FlexString(rawId)
        type_name = rawName
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type_id = (try? c.decode(FlexString.self, forKey: .type_id)) ?? FlexString("")
        type_name = (try? c.decode(String.self, forKey: .type_name)) ?? ""
    }
}

struct FilterGroup: Decodable {
    let key: String
    let name: String?
    let value: [FilterValue]?
}

struct FilterValue: Decodable {
    let n: String?
    let v: String?
}

struct CategoryResponse: Decodable {
    let page: FlexInt?
    let pagecount: FlexInt?
    let limit: FlexInt?
    let total: FlexInt?
    let list: [Vod]?
}

// MARK: - 条目

struct Vod: Decodable, Identifiable, Hashable {
    let vod_id: FlexString
    let vod_name: String
    let vod_pic: String?
    let vod_remarks: String?
    let vod_year: String?
    let vod_area: String?
    let vod_actor: String?
    let vod_director: String?
    let vod_content: String?
    let vod_play_from: String?
    let vod_play_url: String?

    var id: String { vod_id.value }

    enum CodingKeys: String, CodingKey {
        case vod_id, vod_name, vod_pic, vod_remarks, vod_year, vod_area
        case vod_actor, vod_director, vod_content, vod_play_from, vod_play_url
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        vod_id = (try? c.decode(FlexString.self, forKey: .vod_id)) ?? FlexString("")
        vod_name = (try? c.decode(String.self, forKey: .vod_name)) ?? "未命名"
        vod_pic = try? c.decode(String.self, forKey: .vod_pic)
        vod_remarks = try? c.decode(String.self, forKey: .vod_remarks)
        vod_year = try? c.decode(String.self, forKey: .vod_year)
        vod_area = try? c.decode(String.self, forKey: .vod_area)
        vod_actor = try? c.decode(String.self, forKey: .vod_actor)
        vod_director = try? c.decode(String.self, forKey: .vod_director)
        vod_content = try? c.decode(String.self, forKey: .vod_content)
        vod_play_from = try? c.decode(String.self, forKey: .vod_play_from)
        vod_play_url = try? c.decode(String.self, forKey: .vod_play_url)
    }
}

struct SearchResponse: Decodable {
    let list: [Vod]?
}

// MARK: - 播放

struct PlayResponse: Decodable {
    let parse: FlexInt?
    let url: PlayURL?
    let header: [String: String]?
}

/// url 可能是字符串，也可能是 [名称, 地址, 名称, 地址...]
struct PlayURL: Decodable {
    let items: [String]

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let s = try? c.decode(String.self) {
            items = [s]
        } else if let arr = try? c.decode([String].self) {
            items = arr
        } else {
            items = []
        }
    }

    /// 拆成 (线路名, 地址)
    var routes: [(name: String, url: String)] {
        guard !items.isEmpty else { return [] }
        if items.count % 2 == 0 {
            var out: [(String, String)] = []
            var i = 0
            while i + 1 < items.count {
                out.append((items[i], items[i + 1]))
                i += 2
            }
            return out
        }
        return items.map { ("线路", $0) }
    }
}

// MARK: - 错误

enum CatError: LocalizedError {
    case badURL
    case http(Int)
    case decode(String)
    case empty

    var errorDescription: String? {
        switch self {
        case .badURL: return "配置地址格式不对"
        case .http(let c): return "服务器返回 \(c)"
        case .decode(let m): return "数据解析失败：\(m)"
        case .empty: return "没有拿到播放地址"
        }
    }
}

// MARK: - 弹幕

struct DanmakuAnime: Decodable, Identifiable {
    let animeId: Int
    let animeTitle: String
    let typeDescription: String?
    let episodeCount: Int?

    var id: Int { animeId }

    var subtitle: String {
        var parts: [String] = []
        if let t = typeDescription, !t.isEmpty { parts.append(t) }
        if let c = episodeCount, c > 0 { parts.append("\(c) 集") }
        return parts.joined(separator: " · ")
    }
}

struct DanmakuEpisode: Decodable, Identifiable {
    let episodeId: Int
    let episodeTitle: String?

    var id: Int { episodeId }
    var title: String { episodeTitle ?? "第 \(episodeId) 集" }
}

struct DanmakuAnimeEpisodes: Decodable, Identifiable {
    let animeId: Int?
    let animeTitle: String?
    let episodes: [DanmakuEpisode]?

    var id: Int { animeId ?? 0 }
    var title: String { animeTitle ?? "未命名" }
    var list: [DanmakuEpisode] { episodes ?? [] }
    var count: Int { list.count }
}

struct DanmakuAnimeList: Decodable {
    let animes: [DanmakuAnime]?
}

struct DanmakuEpisodeList: Decodable {
    let animes: [DanmakuAnimeEpisodes]?
}

struct DanmakuRaw: Decodable {
    let cid: Int
    let p: String
    let m: String
}

struct DanmakuRawList: Decodable {
    let comments: [DanmakuRaw]?
}

/// 解析后的单条弹幕
struct Danmaku: Identifiable {
    let id: Int
    let time: Double
    let mode: Int
    let colorHex: Int
    let text: String

    /// p 字段格式：时间,模式,颜色,用户ID
    static func make(from raw: DanmakuRaw) -> Danmaku? {
        let parts = raw.p.split(separator: ",")
        let time = parts.count > 0 ? (Double(parts[0]) ?? 0) : 0
        let mode = parts.count > 1 ? (Int(parts[1]) ?? 1) : 1
        let color = parts.count > 2 ? (Int(parts[2]) ?? 0xFFFFFF) : 0xFFFFFF
        let text = raw.m.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        return Danmaku(id: raw.cid, time: time, mode: mode, colorHex: color, text: text)
    }
}
