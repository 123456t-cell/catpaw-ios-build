import SwiftUI
import AVKit

struct PlayerView: View {
    let item: PlayItem
    @Environment(\.dismiss) private var dismiss

    @State private var player: AVPlayer?
    @State private var failed = false
    @State private var message: String?

    @State private var showControls = true
    @State private var current: Double = 0
    @State private var duration: Double = 0
    @State private var isPlaying = false
    @State private var landscape = false

    @State private var dragging = false
    @State private var dragSeconds: Double = 0

    @State private var danmakus: [Danmaku] = []
    @State private var danmakuOn = true
    @State private var danmakuStatus: String?
    @State private var showPicker = false

    private let ticker = Timer.publish(every: 0.4, on: .main, in: .common).autoconnect()
    private let swipeSpan: Double = 150   // 划满整屏 = 150 秒

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let player = player {
                PlayerLayerView(player: player)
                    .ignoresSafeArea()
            }

            // 弹幕层
            if danmakuOn, !danmakus.isEmpty {
                DanmakuLayer(player: player, comments: danmakus, enabled: danmakuOn)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }

            // 手势层：左右滑调进度，点一下开关控件
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture {
                    withAnimation(.easeInOut(duration: 0.2)) { showControls.toggle() }
                }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 30)
                        .onChanged { value in
                            guard duration > 0 else { return }
                            dragging = true
                            let w = max(UIScreen.main.bounds.width, 1)
                            dragSeconds = Double(value.translation.width) / Double(w) * swipeSpan
                        }
                        .onEnded { _ in
                            if dragging { seek(to: current + dragSeconds) }
                            dragging = false
                            dragSeconds = 0
                        }
                )

            if dragging {
                VStack(spacing: 6) {
                    Text(dragSeconds >= 0 ? "+\(Int(dragSeconds)) 秒" : "\(Int(dragSeconds)) 秒")
                        .font(.system(size: 22, weight: .bold))
                    Text(fmt(current + dragSeconds) + " / " + fmt(duration))
                        .font(.system(size: 13))
                        .foregroundColor(.white.opacity(0.75))
                }
                .foregroundColor(.white)
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
                .background(RoundedRectangle(cornerRadius: 14).fill(Color.black.opacity(0.65)))
            }

            VStack {
                topBar
                Spacer()
                if failed {
                    failedBlock
                }
                if showControls && !failed {
                    bottomBar
                }
            }
        }
        .statusBarHidden(true)
        .onAppear {
            start()
            autoDanmaku()
        }
        .onDisappear {
            player?.pause()
            rotate(toLandscape: false)
        }
        .onReceive(ticker) { _ in sync() }
        .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemFailedToPlayToEndTime)) { note in
            let err = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            message = err?.localizedDescription ?? "播放中断"
            failed = true
        }
        .sheet(isPresented: $showPicker) {
            DanmakuPicker { ep in
                loadDanmaku(episodeId: ep.episodeId, label: ep.title)
            }
        }
    }

    // MARK: - 控件

    private var topBar: some View {
        HStack(spacing: 8) {
            Button {
                player?.pause()
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Color.black.opacity(0.5)))
            }

            Text(item.title)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(.white.opacity(0.85))
                .lineLimit(1)

            Spacer()

            Button {
                danmakuOn.toggle()
            } label: {
                Image(systemName: danmakuOn ? "text.bubble.fill" : "text.bubble")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(danmakuOn ? .white : .white.opacity(0.45))
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Color.black.opacity(0.5)))
            }

            Button {
                showPicker = true
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Color.black.opacity(0.5)))
            }

            Button {
                rotate(toLandscape: !landscape)
            } label: {
                Image(systemName: landscape ? "rectangle.portrait.rotate" : "rectangle.landscape.rotate")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Color.black.opacity(0.5)))
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .opacity(showControls ? 1 : 0)
    }

    private var bottomBar: some View {
        VStack(spacing: 8) {
            Slider(
                value: Binding(get: { current }, set: { current = $0 }),
                in: 0...max(duration, 1),
                onEditingChanged: { editing in
                    if !editing { seek(to: current) }
                }
            )
            .tint(.white)

            HStack(spacing: 14) {
                Button { togglePlay() } label: {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(width: 36, height: 36)
                }
                Text(fmt(current) + " / " + fmt(duration))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.white.opacity(0.75))
                Spacer()
                if let st = danmakuStatus {
                    Text(st)
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.4))
                        .lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.bottom, landscape ? 18 : 34)
        .background(
            LinearGradient(colors: [.black.opacity(0), .black.opacity(0.55)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: .bottom)
        )
    }

    private var failedBlock: some View {
        VStack(spacing: 12) {
            Text(message ?? "播放失败")
                .font(.system(size: 13))
                .foregroundColor(.white.opacity(0.7))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Button("重新加载") { start() }
                .font(.system(size: 14, weight: .semibold))
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Capsule().fill(Color.white.opacity(0.14)))
            Button("换一条线路") { dismiss() }
                .font(.system(size: 12))
                .foregroundColor(.white.opacity(0.5))
        }
        .padding(.bottom, 60)
    }

    // MARK: - 动作

    private func start() {
        failed = false
        message = nil
        duration = 0
        current = 0
        let asset = AVURLAsset(url: item.url)
        let avItem = AVPlayerItem(asset: asset)
        let p = AVPlayer(playerItem: avItem)
        p.automaticallyWaitsToMinimizeStalling = true
        player = p
        isPlaying = true
        p.play()

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if avItem.status == .failed {
                failed = true
                message = avItem.error?.localizedDescription ?? "视频加载失败"
            }
        }
    }

    private func autoDanmaku() {
        guard danmakuOn, danmakus.isEmpty else { return }
        danmakuStatus = "匹配弹幕中…"
        let title = item.title
        Task { @MainActor in
            let list = await DanmakuClient.autoLoad(title: title)
            if list.isEmpty {
                danmakuStatus = "没匹配到，可手动搜索"
            } else {
                danmakus = list
                danmakuStatus = "\(list.count) 条弹幕"
            }
        }
    }

    private func loadDanmaku(episodeId: Int, label: String) {
        danmakuStatus = "加载中…"
        Task { @MainActor in
            let list = (try? await DanmakuClient.comments(episodeId)) ?? []
            danmakus = list
            danmakuOn = true
            danmakuStatus = list.isEmpty ? "这一集没有弹幕" : "\(label) · \(list.count) 条"
            if !list.isEmpty { seek(to: current) }
        }
    }

    private func togglePlay() {
        guard let p = player else { return }
        if p.timeControlStatus == .playing {
            p.pause()
            isPlaying = false
        } else {
            p.play()
            isPlaying = true
        }
    }

    private func seek(to t: Double) {
        guard let p = player else { return }
        let upper = duration > 0 ? duration : t
        let target = min(max(t, 0), upper)
        p.seek(to: CMTime(seconds: target, preferredTimescale: 600),
               toleranceBefore: .zero, toleranceAfter: .zero)
        current = target
        if isPlaying { p.play() }
    }

    private func sync() {
        guard let p = player, let it = p.currentItem else { return }
        let d = it.duration.seconds
        if d.isFinite && d > 0 { duration = d }
        if !dragging {
            let t = p.currentTime().seconds
            if t.isFinite { current = t }
        }
        isPlaying = p.timeControlStatus == .playing
    }

    private func rotate(toLandscape on: Bool) {
        landscape = on
        if #available(iOS 16.0, *) {
            guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene else { return }
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: on ? .landscapeRight : .portrait))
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

// MARK: - 弹幕渲染

struct DanmakuLayer: View {
    let player: AVPlayer?
    let comments: [Danmaku]
    let enabled: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24.0)) { _ in
            Canvas { ctx, size in
                guard enabled, let p = player else { return }
                let t = p.currentTime().seconds
                guard t.isFinite, t > 0 else { return }
                let window: Double = 9
                for d in comments where t >= d.time && t - d.time < window {
                    let progress = (t - d.time) / window
                    let x = size.width - CGFloat(progress) * (size.width + 280)
                    let y = 44 + CGFloat(abs(d.id) % 8) * 30
                    let text = Text(d.text)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundColor(color(d.colorHex))
                    ctx.draw(ctx.resolve(text), at: CGPoint(x: x, y: y), anchor: .leading)
                }
            }
        }
    }

    private func color(_ hex: Int) -> Color {
        let r = Double((hex >> 16) & 0xFF) / 255
        let g = Double((hex >> 8) & 0xFF) / 255
        let b = Double(hex & 0xFF) / 255
        // 太暗的字在片子上看不见，统一提亮一点
        if r + g + b < 0.35 { return Color(white: 0.85) }
        return Color(red: r, green: g, blue: b)
    }
}

// MARK: - 手动搜索弹幕

struct DanmakuPicker: View {
    @Environment(\.dismiss) private var dismiss
    var onPick: (DanmakuEpisode) -> Void

    @State private var keyword = ""
    @State private var animes: [DanmakuAnime] = []
    @State private var episodes: [DanmakuEpisode] = []
    @State private var pickedTitle = ""
    @State private var loading = false
    @State private var err: String?
    @State private var step = 0
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            List {
                if step == 0 {
                    Section {
                        TextField("输入剧名，例如 十万狂花入梦来", text: $keyword)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .focused($focused)
                        Button {
                            focused = false
                            runSearch()
                        } label: {
                            HStack {
                                if loading { ProgressView() }
                                Text(loading ? "搜索中…" : "搜索弹幕")
                            }
                        }
                        .disabled(loading || keyword.trimmingCharacters(in: .whitespaces).isEmpty)
                    }

                    if let err = err {
                        Section { Text(err).font(.system(size: 12.5)).foregroundColor(.red) }
                    }

                    if !animes.isEmpty {
                        Section("匹配到 \(animes.count) 个") {
                            ForEach(animes) { a in
                                Button {
                                    openEpisodes(a)
                                } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(a.animeTitle)
                                            .font(.system(size: 14))
                                            .foregroundColor(.primary)
                                        Text(a.subtitle)
                                            .font(.system(size: 11))
                                            .foregroundColor(.secondary)
                                    }
                                }
                            }
                        }
                    }
                } else {
                    Section("《\(pickedTitle)》· 选一集") {
                        if loading {
                            ProgressView()
                        }
                        ForEach(episodes) { ep in
                            Button(ep.title) {
                                onPick(ep)
                                dismiss()
                            }
                        }
                    }
                    Section {
                        Button("返回重新搜索") { step = 0 }
                    }
                }
            }
            .navigationTitle(step == 0 ? "搜索弹幕" : "选择剧集")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .tint(.white)
    }

    private func runSearch() {
        let kw = keyword.trimmingCharacters(in: .whitespaces)
        loading = true
        err = nil
        animes = []
        Task { @MainActor in
            defer { loading = false }
            do {
                animes = try await DanmakuClient.search(kw)
                if animes.isEmpty { err = "没搜到，换个剧名或去掉副标题再试" }
            } catch {
                err = "搜索失败：\(error.localizedDescription)"
            }
        }
    }

    private func openEpisodes(_ anime: DanmakuAnime) {
        pickedTitle = anime.animeTitle
        episodes = []
        loading = true
        err = nil
        step = 1
        Task { @MainActor in
            defer { loading = false }
            let groups = (try? await DanmakuClient.episodes(anime.animeTitle)) ?? []
            if let first = groups.first, let eps = first.episodes, !eps.isEmpty {
                episodes = eps
            } else {
                episodes = []
                err = "这个条目没有可用剧集"
            }
        }
    }
}

struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer

    final class Container: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> Container {
        let v = Container()
        v.backgroundColor = .black
        v.playerLayer.player = player
        v.playerLayer.videoGravity = .resizeAspect
        return v
    }

    func updateUIView(_ uiView: Container, context: Context) {
        uiView.playerLayer.player = player
    }
}
