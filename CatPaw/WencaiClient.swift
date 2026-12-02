import Foundation
import CryptoKit

/// 「文采|秒播」内置源
///
/// 原接口在 https://www.sizhengxt.com 下，走的是私有 API：
///   列表  /api/mw-movie/anonymous/video/list
///   搜索  /api/mw-movie/anonymous/video/searchByWord
///   详情  /api/mw-movie/anonymous/video/detail
///   取播  /api/mw-movie/anonymous/v2/video/episode/url
/// 每次请求要带 md5+sha1 双重签名，这里在本地算，不依赖任何服务端。
enum WencaiClient {
    static let base = "https://www.sizhengxt.com"
    static let secretKey = "cb808529bae6b6be45ecfab29a4889bc"
    static let userAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/118.0.0.0 Safari/537.36"

    static let categoriesList: [Category] = [
        Category(rawId: "1", rawName: "电影"),
        Category(rawId: "2", rawName: "电视剧"),
        Category(rawId: "3", rawName: "综艺"),
        Category(rawId: "4", rawName: "动漫")
    ]

    static let lineNames = ["文采1080", "文采720", "文采480"]

    /// 同一集 5 分钟内复用，避免来回切线路重复请求
    private static var cache: [String: (at: Date, url: String)] = [:]

    // MARK: - 签名

    private static func md5Hex(_ s: String) -> String {
        Insecure.MD5.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func sha1Hex(_ s: String) -> String {
        Insecure.SHA1.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// 与源端一致：按 key 从小到大、丢掉空值、值不做 URL 编码
    private static func rawQuery(_ params: [String: String]) -> String {
        params.keys.sorted()
            .filter { k in
                let v = params[k] ?? ""
                return !v.isEmpty && v != "undefined" && v != "null"
            }
            .map { "\($0)=\(params[$0]!)" }
            .joined(separator: "&")
    }

    private static func makeSign(_ params: [String: String], t: String) -> String {
        let raw = rawQuery(params)
        let payload = (raw.isEmpty ? "" : raw + "&") + "key=\(secretKey)&t=\(t)"
        return sha1Hex(md5Hex(payload))
    }

    // MARK: - 请求

    private static func call(_ path: String, _ params: [String: String] = [:]) async throws -> Data {
        let t = String(Int(Date().timeIntervalSince1970 * 1000))
        var comp = URLComponents(string: base + path)
        comp?.queryItems = params.keys.sorted()
            .filter { !(params[$0] ?? "").isEmpty }
            .map { URLQueryItem(name: $0, value: params[$0]) }
        guard let url = comp?.url else { throw CatError.badURL }

        var req = URLRequest(url: url)
        req.timeoutInterval = 16
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        req.setValue("1", forHTTPHeaderField: "client-type")
        req.setValue("", forHTTPHeaderField: "authorization")
        req.setValue(UUID().uuidString, forHTTPHeaderField: "deviceId")
        req.setValue(t, forHTTPHeaderField: "t")
        req.setValue(makeSign(params, t: t), forHTTPHeaderField: "sign")
        req.setValue(base + "/", forHTTPHeaderField: "Referer")

        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, http.statusCode >= 400 {
            throw CatError.http(http.statusCode)
        }
        return data
    }

    // MARK: - 对外

    static func home() async throws -> [Category] {
        categoriesList
    }

    static func page(tid: String, page: Int) async throws -> (vods: [Vod], pageCount: Int) {
        var params: [String: String] = ["pageNum": String(page)]
        if !tid.isEmpty { params["type1"] = tid }
        let data = try await call("/api/mw-movie/anonymous/video/list", params)
        let resp = try JSONDecoder().decode(WencaiListResp.self, from: data)
        let items = resp.data?.list ?? []
        let vods = items.compactMap { makeVod($0.dict) }
        let pageCount = items.count >= 20 ? page + 1 : page
        return (vods, pageCount)
    }

    static func search(_ keyword: String) async throws -> [Vod] {
        let data = try await call("/api/mw-movie/anonymous/video/searchByWord",
                                  ["keyword": keyword, "pageNum": "1", "pageSize": "8"])
        let resp = try JSONDecoder().decode(WencaiSearchResp.self, from: data)
        return (resp.data?.result?.list ?? []).compactMap { makeVod($0.dict) }
    }

    static func detail(id: String) async throws -> Vod {
        let data = try await call("/api/mw-movie/anonymous/video/detail", ["id": id])
        let resp = try JSONDecoder().decode(WencaiDetailResp.self, from: data)
        guard let d = resp.data else { throw CatError.empty }

        var dict: [String: Any] = ["vod_id": id]
        dict["vod_name"] = d.vodName ?? "未命名"
        dict["vod_pic"] = d.vodPic ?? ""
        dict["vod_remarks"] = d.vodRemarks ?? ""
        dict["vod_year"] = d.vodYear ?? ""
        dict["vod_area"] = d.vodArea ?? ""
        dict["vod_actor"] = d.vodActor ?? ""
        dict["vod_director"] = d.vodDirector ?? ""
        dict["vod_content"] = d.vodBlurb ?? ""

        // 三条线路对应三档清晰度，播的时候才去换直链（auth_key 会过期，不能提前存）
        let eps = (d.episodeList ?? []).filter { ($0.nid?.value ?? 0) > 0 }
        let from = lineNames.joined(separator: "$$$")
        let urls = lineNames.map { _ in
            eps.enumerated().map { idx, ep -> String in
                let rawName = (ep.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let title = rawName.isEmpty ? "第\(idx + 1)集" : rawName
                return "\(title)$\(ep.nid!.value)|||\(id)"
            }.joined(separator: "#")
        }.joined(separator: "$$$")

        dict["vod_play_from"] = from
        dict["vod_play_url"] = urls
        guard let vod = makeVod(dict) else { throw CatError.decode("详情解析失败") }
        return vod
    }

    /// raw 形如 "episodeNid|||vodId"
    static func play(raw: String, quality: String) async throws -> String {
        let parts = raw.components(separatedBy: "|||")
        guard parts.count >= 2 else { throw CatError.badURL }
        let nid = parts[0].trimmingCharacters(in: .whitespaces)
        let vid = parts[1].trimmingCharacters(in: .whitespaces)

        let cacheKey = "\(vid):\(nid)"
        if let hit = cache[cacheKey], Date().timeIntervalSince(hit.at) < 300 {
            return hit.url
        }

        let data = try await call("/api/mw-movie/anonymous/v2/video/episode/url",
                                  ["id": vid, "nid": nid])
        let resp = try JSONDecoder().decode(WencaiPlayResp.self, from: data)
        let list = (resp.data?.list ?? []).filter { !(($0.url ?? "").isEmpty) }

        let wanted: Int? = quality.contains("1080") ? 1080 : (quality.contains("720") ? 720 : (quality.contains("480") ? 480 : nil))
        if let w = wanted, let hit = list.first(where: { ($0.resolution?.value ?? 0) == w }), let u = hit.url {
            cache[cacheKey] = (Date(), u)
            return u
        }

        let free = list.filter { $0.needLogin != true }
        let pool = free.isEmpty ? list : free
        guard let best = pool.max(by: { ($0.resolution?.value ?? 0) < ($1.resolution?.value ?? 0) }),
              let url = best.url, !url.isEmpty else { throw CatError.empty }
        cache[cacheKey] = (Date(), url)
        return url
    }

    // MARK: - 转成 App 自己的模型

    private static func makeVod(_ dict: [String: Any]) -> Vod? {
        guard let data = try? JSONSerialization.data(withJSONObject: dict),
              let vod = try? JSONDecoder().decode(Vod.self, from: data) else { return nil }
        return vod
    }
}

// MARK: - 解码结构

private struct WencaiListResp: Decodable {
    struct Data: Decodable { let list: [WencaiItem]? }
    let code: Int?
    let data: Data?
}

private struct WencaiSearchResp: Decodable {
    struct Result: Decodable { let list: [WencaiItem]? }
    struct Data: Decodable { let result: Result? }
    let code: Int?
    let data: Data?
}

private struct WencaiItem: Decodable {
    let vodId: FlexInt?
    let vodName: String?
    let vodPic: String?
    let vodRemarks: String?
    let vodYear: String?
    let vodArea: String?
    let vodActor: String?
    let vodDirector: String?
    let vodBlurb: String?
    let typeName: String?

    var dict: [String: Any] {
        var d: [String: Any] = [:]
        d["vod_id"] = vodId.map { String($0.value) } ?? "0"
        d["vod_name"] = vodName ?? "未命名"
        d["vod_pic"] = vodPic ?? ""
        d["vod_remarks"] = vodRemarks ?? ""
        d["vod_year"] = vodYear ?? ""
        d["vod_area"] = vodArea ?? ""
        d["vod_actor"] = vodActor ?? ""
        d["vod_director"] = vodDirector ?? ""
        d["vod_content"] = vodBlurb ?? ""
        return d
    }
}

private struct WencaiDetailResp: Decodable {
    struct Ep: Decodable {
        let nid: FlexInt?
        let name: String?
    }
    struct Data: Decodable {
        let vodName: String?
        let vodPic: String?
        let vodRemarks: String?
        let vodYear: String?
        let vodArea: String?
        let vodActor: String?
        let vodDirector: String?
        let vodBlurb: String?
        let episodeList: [Ep]?
    }
    let code: Int?
    let data: Data?
}

private struct WencaiPlayResp: Decodable {
    struct Item: Decodable {
        let resolution: FlexInt?
        let url: String?
        let needLogin: Bool?
    }
    struct Data: Decodable { let list: [Item]? }
    let code: Int?
    let data: Data?
}
