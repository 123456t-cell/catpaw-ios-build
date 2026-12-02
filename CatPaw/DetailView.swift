import SwiftUI
import AVKit

struct DetailView: View {
    let vod: Vod
    let site: Site?
    @EnvironmentObject var model: AppModel

    @State private var full: Vod?
    @State private var lines: [(flag: String, episodes: [Episode])] = []
    @State private var lineIndex = 0
    @State private var loading = true
    @State private var errorText: String?

    // 内嵌播放器
    @State private var player: AVPlayer?
    @State private var currentURL: URL?
    @State private var current: Double = 0
    @State private var duration: Double = 0
    @State private var playing = false
    @State private var seeking = false
    @State private var currentEp: Episode?
    @State private var starting = false
    @State private var tip: String?
    @State private var danmakus: [Danmaku] = []
    @State private var dmOn = true
    @State private var fullItem: PlayItem?
    @State private var lastSave: Double = 0

    @AppStorage("dm.size") private var dmSize: Double = 16
    @AppStorage("dm.alpha") private var dmAlpha: Double = 0.92
    @AppStorage("dm.speed") private var dmSpeed: Double = 9
    @AppStorage("dm.area") private var dmArea: Double = 0.55
    @AppStorage("dm.gap") private var dmGap: Double = 1.9
    @AppStorage("dm.density") private var dmDensity: Double = 60

    private let ticker = Timer.publish(every: 0.4, on: .main, in: .common).autoconnect()

    private var display: Vod { full ?? vod }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                screen

                VStack(alignment: .leading, spacing: 14) {
                    titleRow
                    episodeSection
                    introText
                }
                .padding(.top, 12)
            }
            .padding(.bottom, 120)
        }
        .background(Color.black.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(item: $fullItem) { item in
            PlayerView(item: item)
        }
        .onReceive(ticker) { _ in sync() }
        .task { await load() }
        .onDisappear {
            player?.pause()
        }
        .alert("播放失败", isPresented: .init(get: { tip != nil }, set: { if !$0 { tip = nil } })) {
            Button("好", role: .cancel) { tip = nil }
        } message: {
            Text(tip ?? "")
        }
    }

    // MARK: - 上半屏播放器

    private var screen: some View {
        ZStack {
            Color.black

            if let p = player {
                PlayerLayerView(player: p)
                if dmOn, !danmakus.isEmpty {
                    DanmakuLayer(player: p, comments: danmakus, enabled: dmOn,
                                 fontSize: CGFloat(dmSize), alpha: CGFloat(dmAlpha),
                                 speed: dmSpeed, area: CGFloat(dmArea),
                                 laneGap: CGFloat(dmGap), density: Int(dmDensity))
                }
            } else {
                Color.white.opacity(0.05)
                VStack(spacing: 10) {
                    if starting {
                        ProgressView().tint(.white.opacity(0.7))
                        Text("正在起播…")
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.6))
                    } else {
                        Image(systemName: "play.circle")
                            .font(.system(size: 34, weight: .light))
                            .foregroundColor(.white.opacity(0.5))
                        Text("选一集开始")
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.5))
                    }
                }
            }

            if let p = player, !playing {
                Button {
                    toggle()
                } label: {
                    Image(systemName: "play.fill")
                        .font(.system(size: 26))
                        .foregroundColor(.white)
                        .frame(width: 58, height: 58)
                        .background(Circle().fill(Color.black.opacity(0.42)))
                }
                .buttonStyle(.plain)
            }

            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    if let ep = currentEp {
                        Text(ep.title)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.white.opacity(0.9))
                            .lineLimit(1)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(Color.black.opacity(0.45)))
                    }
                    Spacer()
                    controlButton(dmOn ? "text.bubble.fill" : "text.bubble") { dmOn.toggle() }
                    controlButton("arrow.up.left.and.arrow.down.right") { openFull() }
                }
                .padding(8)

                Spacer()

                bottomBar
            }
        }
        .aspectRatio(16.0 / 9.0, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .clipped()
        .background(Color.black)
    }

    private func controlButton(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.white.opacity(0.9))
                .frame(width: 28, height: 28)
                .background(Circle().fill(Color.black.opacity(0.45)))
        }
        .buttonStyle(.plain)
    }

    private var bottomBar: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black.opacity(0.6)],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: 10)
            HStack(spacing: 6) {
                Text(fmt(current))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(.white.opacity(0.7))
                    .frame(width: 34, alignment: .leading)

                Slider(
                    value: Binding(get: { current }, set: { current = $0 }),
                    in: 0...max(duration, 1),
                    onEditingChanged: { editing in
                        seeking = editing
                        if !editing, let p = player {
                            p.seek(to: CMTime(seconds: current, preferredTimescale: 600))
                            lastSave = current
                        }
                    }
                )
                .tint(.white)

                Text(fmt(duration))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(.white.opacity(0.7))
                    .frame(width: 34, alignment: .trailing)
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 6)
        }
        .background(
            LinearGradient(colors: [.clear, .black.opacity(0.5)],
                           startPoint: .top, endPoint: .bottom)
                .padding(.top, -34)
        )
    }

    // MARK: - 标题行

    private var titleRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(display.vod_name)
                    .font(.system(size: 18, weight: .bold))
                    .foregroundColor(.white)
                    .lineLimit(2)
                if let remark = display.vod_remarks, !remark.isEmpty {
                    Text(remark)
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.55))
                        .lineLimit(1)
                }
                Spacer()
            }
            .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(metaChips, id: \.self) { chip in
                        Text(chip)
                            .font(.system(size: 11.5))
                            .foregroundColor(.white.opacity(0.75))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(Color.white.opacity(0.1)))
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private var metaChips: [String] {
        var out: [String] = []
        if let y = display.vod_year, !y.isEmpty { out.append(y) }
        if let a = display.vod_area, !a.isEmpty { out.append(a) }
        if let d = display.vod_director, !d.isEmpty { out.append("导演 " + d) }
        if let ac = display.vod_actor, !ac.isEmpty { out.append("主演 " + String(ac.prefix(30))) }
        return out
    }

    // MARK: - 选集

    @ViewBuilder
    private var episodeSection: some View {
        if loading {
            ProgressView().tint(.white.opacity(0.5)).padding(.horizontal, 16)
        } else if lines.isEmpty {
            StateBlock(icon: "exclamationmark.triangle", title: "没有播放地址", detail: errorText)
                .frame(height: 140)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(lines.indices, id: \.self) { i in
                            ChipButton(title: lines[i].flag, active: i == lineIndex) {
                                switchLine(to: i)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                }

                let eps = lines[lineIndex].episodes
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8),
                                    GridItem(.flexible(), spacing: 8),
                                    GridItem(.flexible(), spacing: 8),
                                    GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(eps) { ep in
                        let active = currentEp?.title == ep.title
                        Button {
                            Task { await start(at: ep) }
                        } label: {
                            Text(ep.title.count > 14 ? String(ep.title.prefix(12)) + "…" : ep.title)
                                .font(.system(size: 12, weight: active ? .bold : .regular))
                                .lineLimit(1)
                                .foregroundColor(active ? .black : .white)
                                .frame(maxWidth: .infinity)
                                .frame(height: 36)
                                .background(
                                    RoundedRectangle(cornerRadius: 7)
                                        .fill(active ? Color.white : Color.white.opacity(0.11))
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
                .opacity(starting ? 0.6 : 1)
            }
        }
    }

    private var introText: some View {
        Group {
            if let intro = display.vod_content, !intro.isEmpty {
                Text(intro)
                    .font(.system(size: 13.5))
                    .foregroundColor(.white.opacity(0.72))
                    .lineSpacing(4)
                    .padding(.horizontal, 16)
            }
        }
    }

    // MARK: - 加载与播放

    private func load() async {
        guard let site = site else { loading = false; return }
        AudioSession.prepare()
        do {
            let detail = try await model.detail(vod: vod, site: site)
            full = detail
            lines = Episode.parse(detail)
            if lines.isEmpty { errorText = "该资源没有剧集信息" }
        } catch {
            errorText = error.localizedDescription
        }
        loading = false
        // 进详情页直接起播第一集
        if let first = lines.first?.episodes.first {
            await start(at: first)
        }
    }

    private func switchLine(to i: Int) {
        guard i != lineIndex, i < lines.count else { return }
        lineIndex = i
        if let first = lines[i].episodes.first {
            Task { await start(at: first) }
        }
    }

    private func start(at ep: Episode) async {
        guard let site = site else { return }
        if site.key.hasPrefix("cms_"), !Episode.isMediaURL(ep.raw) {
            tip = "这条线路给的是网页解析地址，不是视频直链，换上面标 m3u8 的线路试试"
            return
        }
        starting = true
        defer { starting = false }
        do {
            let flag = lineIndex < lines.count ? lines[lineIndex].flag : ""
            let url = try await model.playUrl(site: site, flag: flag, id: ep.raw)
            guard let link = URL(string: url) else { throw CatError.badURL }
            install(link: link, ep: ep)
        } catch {
            tip = error.localizedDescription
        }
    }

    private func install(link: URL, ep: Episode) {
        player?.pause()
        let item = AVPlayerItem(url: link)
        if let p = player {
            p.replaceCurrentItem(with: item)
            p.play()
        } else {
            let p = AVPlayer(playerItem: item)
            p.play()
            player = p
        }
        currentURL = link
        currentEp = ep
        current = 0
        duration = 0
        playing = true
        lastSave = 0
        danmakus = []

        WatchStore.upsert(HistoryEntry(vodId: display.id,
                                       vodName: display.vod_name,
                                       vodPic: display.vod_pic ?? "",
                                       siteAPI: site?.api ?? "",
                                       siteName: site?.name ?? "",
                                       episode: ep.title,
                                       progress: 0,
                                       duration: 0,
                                       updated: Date()))

        let title = "\(display.vod_name) · \(ep.title)"
        Task {
            let list = await DanmakuClient.autoLoad(title: title)
            danmakus = list
        }
    }

    private func toggle() {
        guard let p = player else { return }
        if p.rate > 0 {
            p.pause()
        } else {
            p.play()
        }
        playing = p.rate > 0
    }

    private func openFull() {
        guard let ep = currentEp, let link = currentURL else { return }
        fullItem = PlayItem(url: link,
                            title: "\(display.vod_name) · \(ep.title)",
                            vodId: display.id,
                            vodName: display.vod_name,
                            vodPic: display.vod_pic,
                            siteAPI: site?.api ?? "",
                            siteName: site?.name ?? "",
                            episode: ep.title,
                            startAt: current)
    }

    private func sync() {
        guard let p = player, let it = p.currentItem else { return }
        let d = it.duration.seconds
        if d.isFinite, d > 0 { duration = d }
        if !seeking {
            let t = p.currentTime().seconds
            if t.isFinite, t >= 0 { current = t }
        }
        playing = p.timeControlStatus == .playing

        if duration > 0, currentEp != nil, abs(current - lastSave) >= 5 {
            lastSave = current
            WatchStore.update(vodId: display.id,
                              siteAPI: site?.api ?? "",
                              episode: currentEp?.title,
                              progress: current,
                              duration: duration)
        }
    }

    private func fmt(_ s: Double) -> String {
        guard s.isFinite, s > 0 else { return "0:00" }
        let t = Int(s)
        let h = t / 3600, m = (t % 3600) / 60, sec = t % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, sec) }
        return String(format: "%d:%02d", m, sec)
    }
}

struct PlayItem: Identifiable {
    let id = UUID()
    let url: URL
    let title: String
    var vodId: String = ""
    var vodName: String = ""
    var vodPic: String?
    var siteAPI: String = ""
    var siteName: String = ""
    var episode: String = ""
    var startAt: Double = 0
}

/// 详情页和全屏播放器共用的音频会话
enum AudioSession {
    static func prepare() {
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback, mode: .moviePlayback, options: [])
        try? s.setActive(true)
    }
}
