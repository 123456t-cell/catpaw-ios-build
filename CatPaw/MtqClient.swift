import Foundation
import Network

enum MtqError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        if case .message(let m) = self { return m }
        return nil
    }
}

/// 「太奇|秒播」（AppV7 / 蒙太奇）源：明文先由 crypto.php 加密，业务响应再由 crypto.php 解密，全部在客户端完成。
enum MtqClient {
    static let apiTag = "mtq://builtin"

    private static let cryptoURL = "http://103.36.222.35:9595/wexfnwshinidie/appv7/crypto.php"
    private static let keyId = "AppV7Mtq"

    struct Cfg {
        var host = ""
        var version = ""
        var versionNumber = ""
        var pkId = ""
        var buildTime = ""
        var platform = "android"
        var platformVersion = ""
        var userAgent = "okhttp/4.12.0"
        var signMd5 = ""
        var apkLength = ""
    }

    private static var cfg: Cfg?
    private static var parseByFlag: [String: String] = [:]

    // MARK: - 网络

    private static func send(_ url: String, body: Data?, headers: [String: String] = [:]) async throws -> String {
        guard let u = URL(string: url) else { throw MtqError.message("地址不合法") }
        var req = URLRequest(url: u)
        req.timeoutInterval = 25
        if let body = body {
            req.httpMethod = "POST"
            req.httpBody = body
        }
        var h = headers
        if h["User-Agent"] == nil { h["User-Agent"] = "okhttp/4.12.0" }
        for (k, v) in h { req.setValue(v, forHTTPHeaderField: k) }
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
            guard (200...399).contains(code) else { throw MtqError.message("服务器返回 \(code)") }
            return String(data: data, encoding: .utf8) ?? ""
        } catch let e as URLError where e.code == .appTransportSecurityRequiresSecureConnection {
            // ATS 拦住明文 http：绕开系统 HTTP 栈，裸 TCP 自己发 HTTP/1.1
            guard u.scheme?.lowercased() == "http" else { throw e }
            let data = try await rawHTTP(url: url, method: req.httpMethod ?? "GET",
                                         body: req.httpBody, headers: h)
            return String(data: data, encoding: .utf8) ?? ""
        }
    }

    // MARK: - 裸 TCP 发 HTTP/1.1（ATS 管不到这条路径）

    private static func rawHTTP(url: String, method: String, body: Data?,
                                headers: [String: String]) async throws -> Data {
        guard let comps = URLComponents(string: url), let host = comps.host else {
            throw MtqError.message("地址不合法")
        }
        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(comps.port ?? 80)) else {
            throw MtqError.message("端口不合法")
        }
        var path = comps.percentEncodedPath
        if path.isEmpty { path = "/" }
        if let q = comps.percentEncodedQuery, !q.isEmpty { path += "?" + q }

        var head = "\(method) \(path) HTTP/1.1\r\nHost: \(host)\r\nAccept: */*\r\nConnection: close\r\n"
        for (k, v) in headers where k.lowercased() != "content-length" {
            head += "\(k): \(v)\r\n"
        }
        if let body = body { head += "Content-Length: \(body.count)\r\n" }
        head += "\r\n"
        var packet = Data(head.utf8)
        if let body = body { packet.append(body) }

        let conn = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
        let queue = DispatchQueue(label: "mtq.raw.http")

        let raw: Data = try await withCheckedThrowingContinuation { cont in
            var buf = Data()
            var settled = false
            func settle(_ r: Result<Data, Error>) {
                guard !settled else { return }
                settled = true
                conn.cancel()
                cont.resume(with: r)
            }
            func drain() {
                conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, isComplete, err in
                    if let err = err { settle(.failure(err)); return }
                    if let data = data, !data.isEmpty { buf.append(data) }
                    if isComplete { settle(.success(buf)) } else { drain() }
                }
            }
            conn.stateUpdateHandler = { st in
                switch st {
                case .ready:
                    conn.send(content: packet, completion: .contentProcessed { err in
                        if let err = err { settle(.failure(err)) } else { drain() }
                    })
                case .failed(let err):
                    settle(.failure(err))
                default:
                    break
                }
            }
            conn.start(queue: queue)
            queue.asyncAfter(deadline: .now() + 20) {
                settle(.failure(MtqError.message("网络超时")))
            }
        }
        return stripHTTP(raw)
    }

    /// 去掉响应头，处理 chunked
    private static func stripHTTP(_ raw: Data) -> Data {
        guard let sep = raw.range(of: Data("\r\n\r\n".utf8)) else { return raw }
        let head = String(decoding: raw[..<sep.lowerBound], as: UTF8.self).lowercased()
        let body = raw[sep.upperBound...]
        guard head.contains("transfer-encoding: chunked") else { return Data(body) }

        var out = Data()
        var idx = body.startIndex
        while idx < body.endIndex {
            guard let lineEnd = body[idx...].firstIndex(of: 13) else { break }
            let line = String(decoding: body[idx..<lineEnd], as: UTF8.self)
                .trimmingCharacters(in: .whitespaces)
            guard let size = Int(line, radix: 16), size > 0 else { break }
            var start = body.index(after: lineEnd)
            if start < body.endIndex, body[start] == 10 { start = body.index(after: start) }
            guard let end = body.index(start, offsetBy: size, limitedBy: body.endIndex) else { break }
            out.append(body[start..<end])
            idx = end
            if idx < body.endIndex, body[idx] == 13 { idx = body.index(after: idx) }
            if idx < body.endIndex, body[idx] == 10 { idx = body.index(after: idx) }
        }
        return out
    }

    private static func config() async throws -> Cfg {
        if let c = cfg { return c }
        let txt = try await send(cryptoURL + "?action=config&key=" + keyId, body: nil)
        guard let root = try? JSONSerialization.jsonObject(with: Data(txt.utf8)) as? [String: Any],
              let d = root["data"] as? [String: Any] else {
            throw MtqError.message("太奇配置为空")
        }
        var c = Cfg()
        c.host = d["host"] as? String ?? ""
        c.version = d["version"] as? String ?? ""
        c.versionNumber = d["version_number"] as? String ?? ""
        c.pkId = d["pk_id"] as? String ?? ""
        c.buildTime = d["build_time"] as? String ?? ""
        c.platform = d["platform"] as? String ?? "android"
        c.platformVersion = d["platform_version"] as? String ?? ""
        c.userAgent = d["user_agent"] as? String ?? "okhttp/4.12.0"
        c.signMd5 = d["sign_md5"] as? String ?? ""
        c.apkLength = d["apk_length"] as? String ?? ""
        guard !c.host.isEmpty else { throw MtqError.message("太奇配置缺少 host") }
        cfg = c
        return c
    }

    private static func crypt(_ action: String, _ raw: String) async throws -> String {
        let payload: [String: Any] = ["key": keyId, "raw": raw]
        let body = try JSONSerialization.data(withJSONObject: payload)
        let txt = try await send(cryptoURL + "?action=" + action, body: body,
                                 headers: ["Content-Type": "application/json"])
        if let o = try? JSONSerialization.jsonObject(with: Data(txt.utf8)) as? [String: Any] {
            if let b = o["body"] as? String, !b.isEmpty { return b }
            if let t = o["text"] as? String, !t.isEmpty { return t }
        }
        return txt
    }

    private static func call(_ method: String, _ data: [String: Any]) async throws -> [String: Any] {
        let c = try await config()
        let plain: [String: Any] = [
            "method": method,
            "data": data,
            "csrf": Int(Date().timeIntervalSince1970 * 1000)
        ]
        let json = try JSONSerialization.data(withJSONObject: plain)
        let plainText = String(data: json, encoding: .utf8) ?? "{}"
        let cipher = try await crypt("encrypt", plainText)
        let headers: [String: String] = [
            "User-Agent": c.userAgent.isEmpty ? "okhttp/4.12.0" : c.userAgent,
            "version": c.version,
            "version-number": c.versionNumber,
            "pk-id": c.pkId,
            "build-time": c.buildTime,
            "platform": c.platform,
            "platform-version": c.platformVersion,
            "Content-Type": "text/plain; charset=utf-8"
        ]
        let resp = try await send(c.host + "/v7/logs", body: Data(cipher.utf8), headers: headers)
        let text = try await crypt("decrypt", resp)
        guard let o = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else {
            throw MtqError.message("太奇返回解析失败")
        }
        return o
    }

    // MARK: - 数据转换

    private static func decodeVod(_ dict: [String: Any]) -> Vod? {
        guard let data = try? JSONSerialization.data(withJSONObject: dict) else { return nil }
        return try? JSONDecoder().decode(Vod.self, from: data)
    }

    private static func vodDict(_ o: [String: Any]) -> [String: Any] {
        var d: [String: Any] = [:]
        if let n = o["vod_id"] as? Int {
            d["vod_id"] = String(n)
        } else if let n = o["vod_id"] as? Double {
            d["vod_id"] = String(Int(n))
        } else if let s = o["vod_id"] as? String {
            d["vod_id"] = s
        } else {
            d["vod_id"] = "0"
        }
        d["vod_name"] = o["vod_name"] as? String ?? "未命名"
        for k in ["vod_pic", "vod_remarks", "vod_year", "vod_area", "vod_actor", "vod_director"] {
            if let v = o[k] as? String, !v.isEmpty { d[k] = v }
        }
        let blurb = (o["vod_blurb"] as? String) ?? ""
        let content = (o["vod_content"] as? String) ?? ""
        if !blurb.isEmpty { d["vod_content"] = blurb } else if !content.isEmpty { d["vod_content"] = content }
        return d
    }

    private static func splitEps(_ raw: String) -> [(String, String)] {
        raw.components(separatedBy: "#").compactMap { seg in
            let s = seg.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !s.isEmpty else { return nil }
            if let r = s.range(of: "$") {
                let title = String(s[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
                let url = String(s[r.upperBound...]).trimmingCharacters(in: .whitespaces)
                guard !url.isEmpty else { return nil }
                return (title.isEmpty ? "正片" : title, url)
            }
            return ("正片", s)
        }
    }

    // MARK: - 接口

    static func home() async throws -> [Category] {
        [
            Category(rawId: "1", rawName: "电影"),
            Category(rawId: "2", rawName: "电视剧"),
            Category(rawId: "3", rawName: "动漫"),
            Category(rawId: "4", rawName: "综艺")
        ]
    }

    static func page(tid: String, page p: Int) async throws -> ([Vod], Int) {
        let r = try await call("video_list", [
            "token": "", "pg": p, "tid": Int(tid) ?? 1,
            "class": "", "area": "", "lang": "", "year": "", "order": "最新"
        ])
        let arr = r["data"] as? [[String: Any]] ?? []
        let vods = arr.compactMap { decodeVod(vodDict($0)) }.filter { $0.id != "0" }
        let pageCount = (r["pagecount"] as? Int) ?? (r["pagecount"] as? String).flatMap { Int($0) } ?? 1
        return (vods, max(pageCount, 1))
    }

    static func search(_ keyword: String) async throws -> [Vod] {
        let r = try await call("search", ["token": "", "pg": 1, "text": keyword])
        let arr = r["data"] as? [[String: Any]] ?? []
        return arr.compactMap { decodeVod(vodDict($0)) }.filter { $0.id != "0" }
    }

    private static func flagKey(_ s: String) -> String {
        s.replacingOccurrences(of: "\u{200B}", with: "")
            .replacingOccurrences(of: "\u{FEFF}", with: "")
            .replacingOccurrences(of: "\u{00A0}", with: "")
            .components(separatedBy: .whitespacesAndNewlines)
            .joined()
    }

    /// 太奇内置 4K（zijianm3u8）的解析器，配置里没带 parse_api 时兜底
    static let kZiJian = "https://vip1.123jx.vip/api/?key=d7e005928b3744a494a75f0259d83de5&url="

    static func detail(id: String) async throws -> Vod {
        let c = try await config()
        let apkPath = "/data/app/~~mLGfF_Nezy4R4TqUevJVlg==/" + c.pkId + "-NlNuzFF6p4657CBJv-ue4Q==/base.apk"
        let r = try await call("video_detail", [
            "token": "", "id": Int(id) ?? 0, "sign_md5": c.signMd5,
            "apk_path": apkPath, "apk_length": c.apkLength
        ])
        let info = (r["data"] as? [String: Any])?["vod_info"] as? [String: Any] ?? [:]

        // 每条线路是「第N集$地址#第N集$地址」，拼成 vod_play_from / vod_play_url 交给现成的解析器
        let players = info["vod_url_with_player"] as? [[String: Any]] ?? []
        var sentinel: [String] = []
        var groups: [String] = []
        var usedKeys = Set<String>()
        parseByFlag.removeAll()
        for p in players {
            let code = p["code"] as? String ?? ""
            let name = (p["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            var flag = name.isEmpty ? code : name
            guard !flag.isEmpty else { continue }
            let eps = splitEps(p["url"] as? String ?? "")
            guard !eps.isEmpty else { continue }

            // 同一个名字可能出现两次，撞名时补序号，保证 vod_play_from 与解析地址一一对应
            if usedKeys.contains(flagKey(flag)) {
                var n = 2
                while usedKeys.contains(flagKey("\(flag)#\(n)")) { n += 1 }
                flag = "\(flag)#\(n)"
            }
            usedKeys.insert(flagKey(flag))

            var parse = (p["parse_api"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if parse.isEmpty {
                parse = (p["extra_parse_api"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if parse.isEmpty && code.lowercased().contains("zijian") { parse = kZiJian }
            if !parse.isEmpty { parseByFlag[flagKey(flag)] = parse }

            // 解析器前缀直接编进每集地址（分隔符 \u{1F}），播放时无需查全局表
            let tag = parse.isEmpty ? "" : parse + "\u{1F}"
            sentinel.append(flag)
            groups.append(eps.map { "\($0.0)$\(tag)\($0.1)" }.joined(separator: "#"))
        }
        let flags = sentinel

        var d = vodDict(info)
        d["vod_id"] = id
        d["vod_play_from"] = flags.joined(separator: "$$$")
        d["vod_play_url"] = groups.joined(separator: "$$$")
        if let v = decodeVod(d) { return v }
        return decodeVod(["vod_id": id, "vod_name": info["vod_name"] as? String ?? "未命名"])
            ?? decodeVod(["vod_id": id, "vod_name": "未命名"])!
    }

    /// 把某集的原始地址换出真正能播的 m3u8
    static func play(raw: String, flag: String) async throws -> String {
        var u = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var inlineParse: String?
        if let sep = u.range(of: "\u{1F}") {
            inlineParse = String(u[..<sep.lowerBound])
            u = String(u[sep.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let lower = u.lowercased()
        if lower.hasPrefix("http") && (lower.contains(".m3u8") || lower.contains(".mp4")) { return u }

        // 4K（zijian 密文）直接用内置解析器，不被缓存/命名差异影响
        var parse: String?
        if lower.contains("zijian") { parse = kZiJian }
        if parse == nil, let ip = inlineParse, !ip.isEmpty { parse = ip }
        if parse == nil { parse = parseByFlag[flagKey(flag)] }
        if parse == nil {
            let k = flagKey(flag)
            parse = parseByFlag.first { $0.key == k || $0.key.contains(k) || k.contains($0.key) }?.value
        }
        guard let p = parse, !p.isEmpty else {
            let keys = parseByFlag.keys.sorted().joined(separator: ",")
            throw MtqError.message("这一集没有可用线路 [flag=\(flag) keys=\(keys) raw=\(String(u.prefix(20)))]")
        }
        var endpoint = p
        if !endpoint.contains("url=") && !endpoint.hasSuffix("=") {
            endpoint += endpoint.contains("?") ? "&url=" : "?url="
        }
        var detailMsg = ""
        var link: String?
        var candidates = [endpoint + u]
        if (endpoint + u).hasPrefix("https://") {
            candidates.append("http://" + String((endpoint + u).dropFirst(8)))
        }
        candLoop: for cand in candidates {
            for attempt in 0..<2 {
                do {
                    let txt: String
                    if cand.hasPrefix("http://") {
                        let d = try await rawHTTP(url: cand, method: "GET", body: nil,
                                                  headers: ["User-Agent": "okhttp/4.12.0", "Accept": "*/*"])
                        txt = String(decoding: d, as: UTF8.self)
                    } else {
                        txt = try await send(cand, body: nil)
                    }
                    let body = txt.trimmingCharacters(in: .whitespacesAndNewlines)
                    if let o = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any] {
                        if let out = o["url"] as? String, !out.isEmpty { link = out; break candLoop }
                        if let out = (o["data"] as? [String: Any])?["url"] as? String, !out.isEmpty { link = out; break candLoop }
                        detailMsg = (o["msg"] as? String) ?? (o["message"] as? String) ?? ""
                    }
                    if body.hasPrefix("http") { link = body; break candLoop }
                    if detailMsg.isEmpty { detailMsg = String(body.prefix(80)) }
                } catch {
                    detailMsg = error.localizedDescription
                }
                if attempt == 0 { try? await Task.sleep(nanoseconds: 700_000_000) }
            }
        }
        if let link = link { return link }
        throw MtqError.message("解析失败：\(detailMsg.isEmpty ? "无响应" : detailMsg)")
    }
}
