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
    @State private var dmHint: String?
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
                if let hint = dmHint {
                    Text(hint)
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.9))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(Color.black.opacity(0.6)))
                        .padding(.top, 6)
                        .transition(.opacity)
                }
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
        dmHint = "弹幕匹配中…"
        let title = item.title
        Task { @MainActor in
            let list = await DanmakuClient.autoLoad(title: title)
            if list.isEmpty {
                danmakuStatus = "没匹配到，点放大镜手动搜"
                dmHint = "没匹配到弹幕，点右上角放大镜手动搜索"
            } else {
                danmakus = list
                danmakuStatus = "\(list.count) 条弹幕"
                dmHint = "弹幕已加载 \(list.count) 条"
            }
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            withAnimation(.easeOut(duration: 0.2)) { dmHint = nil }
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
    @State private var groups: [DanmakuAnimeEpisodes] = []
    @State private var current: DanmakuAnimeEpisodes?
    @State private var loading = false
    @State private var err: String?
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 8) {
                        TextField("输入剧名，例如 十万狂花入梦来", text: $keyword)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .focused($focused)
                            .submitLabel(.search)
                            .onSubmit { runSearch() }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.08)))
                            .foregroundColor(.white)

                        Button {
                            focused = false
                            runSearch()
                        } label: {
                            Text("搜索")
                                .font(.system(size: 14, weight: .semibold))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .background(RoundedRectangle(cornerRadius: 10).fill(Color.accentColor))
                                .foregroundColor(.white)
                        }
                        .buttonStyle(.plain)
                        .disabled(loading || keyword.trimmingCharacters(in: .whitespaces).isEmpty)
                    }

                    if let err = err {
                        Text(err)
                            .font(.system(size: 12.5))
                            .foregroundColor(.red.opacity(0.85))
                    }

                    if loading {
                        HStack(spacing: 8) {
                            ProgressView().tint(.white)
                            Text("加载中…")
                                .font(.system(size: 12))
                                .foregroundColor(.secondary)
                        }
                    }

                    if let cur = current {
                        HStack {
                            Text(cur.title)
                                .font(.system(size: 13))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                            Spacer()
                            Button("重新搜") { current = nil }
                                .font(.system(size: 12))
                                .foregroundColor(.white.opacity(0.7))
                        }
                        episodeGrid(cur)
                    } else if !groups.isEmpty {
                        VStack(spacing: 10) {
                            ForEach(groups) { g in
                                Button {
                                    current = g
                                } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(g.title)
                                                .font(.system(size: 14))
                                                .foregroundColor(.primary)
                                                .lineLimit(2)
                                            Text("共 \(g.count) 集")
                                                .font(.system(size: 11))
                                                .foregroundColor(.secondary)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 12))
                                            .foregroundColor(.secondary)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                Divider()
                            }
                        }
                    } else if !loading {
                        Text("输入剧名后点搜索。同名剧会有多个版本，挑集数对得上的那个。")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                            .padding(.top, 8)
                    }
                }
                .padding(16)
            }
            .navigationTitle(current == nil ? "搜索弹幕" : "选择剧集")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .tint(.white)
    }

    private func episodeGrid(_ group: DanmakuAnimeEpisodes) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 8) {
            ForEach(group.list) { ep in
                Button {
                    onPick(ep)
                    dismiss()
                } label: {
                    Text("第 \(epNumber(ep)) 集")
                        .font(.system(size: 13))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.12)))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func epNumber(_ ep: DanmakuEpisode) -> Int {
        let nums = ep.title
            .components(separatedBy: CharacterSet.decimalDigits.inverted)
            .compactMap { Int($0) }
        return nums.last ?? ep.episodeId
    }

    private func runSearch() {
        let kw = keyword.trimmingCharacters(in: .whitespaces)
        guard !kw.isEmpty else { return }
        loading = true
        err = nil
        groups = []
        current = nil
        Task { @MainActor in
            defer { loading = false }
            let list = (try? await DanmakuClient.episodes(kw)) ?? []
            if list.isEmpty {
                err = "没搜到这部剧的弹幕，试试只输入剧名、去掉副标题"
            } else {
                groups = list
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
