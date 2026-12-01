import SwiftUI
import AVKit
import MediaPlayer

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

    // 手势
    @State private var mode: DragMode?
    @State private var hud: String?
    @State private var speedHint: String?
    @State private var startValue: Double = 0
    @State private var lastTranslation: CGFloat = 0

    private enum DragMode { case seek, brightness, volume }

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

            // 手势层：左右滑调进度 / 左半屏上下滑亮度 / 右半屏上下滑音量 / 双击暂停 / 长按 2 倍速
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(count: 2) {
                    player?.isMuted = false
                    togglePlay()
                    flash(isPlaying ? "播放" : "暂停")
                }
                .onTapGesture {
                    withAnimation(.easeInOut(duration: 0.2)) { showControls.toggle() }
                }
                .onLongPressGesture(minimumDuration: 0.35, maximumDistance: 30) {
                } onPressingChanged: { pressing in
                    boost(pressing)
                }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 12)
                        .onChanged { value in handleDrag(value) }
                        .onEnded { value in endDrag(value) }
                )

            // 快进预览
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

            // 亮度 / 音量数值
            if let hud = hud, !dragging {
                Text(hud)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color.black.opacity(0.66)))
                    .transition(.opacity)
            }

            // 2 倍速提示
            if let s = speedHint {
                Text(s)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(Color.black.opacity(0.66)))
                    .padding(.top, 90)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .transition(.opacity)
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
            setupAudio()
            start()
            autoDanmaku()
        }
        .onDisappear {
            player?.pause()
            player?.rate = 1.0
            rotate(toLandscape: false)
        }
        .onReceive(ticker) { _ in sync() }
        .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemFailedToPlayToEndTime)) { note in
            let err = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            message = err?.localizedDescription ?? "播放中断"
            failed = true
        }
        .sheet(isPresented: $showPicker) {
            DanmakuPicker(initialKeyword: DanmakuClient.guess(item.title).name) { ep in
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

    /// 手势判定：先看主方向，横向滑进度，纵向按左半屏亮度 / 右半屏音量
    private func handleDrag(_ v: DragGesture.Value) {
        if mode == nil {
            if abs(v.translation.width) > abs(v.translation.height) {
                mode = .seek
            } else {
                let half = UIScreen.main.bounds.width / 2
                if v.startLocation.x < half {
                    mode = .brightness
                    startValue = Double(UIScreen.main.brightness)
                } else {
                    mode = .volume
                    startValue = Double(VolumeControl.value)
                }
                lastTranslation = 0
            }
            withAnimation(.easeOut(duration: 0.15)) { showControls = false }
        }
        guard let m = mode else { return }

        switch m {
        case .seek:
            guard duration > 0 else { return }
            dragging = true
            let w = max(UIScreen.main.bounds.width, 1)
            dragSeconds = Double(v.translation.width) / Double(w) * swipeSpan

        case .brightness, .volume:
            let h = max(UIScreen.main.bounds.height, 1)
            let step = Double(v.translation.height - lastTranslation) / Double(h)
            lastTranslation = v.translation.height
            // 手指往上滑 = 变大
            let target = min(max(startValue - step, 0.02), 1.0)
            startValue = target
            if m == .brightness {
                UIScreen.main.brightness = CGFloat(target)
                hud = "☀️ \(Int(target * 100))%"
            } else {
                VolumeControl.value = Float(target)
                hud = "🔊 \(Int(target * 100))%"
            }
        }
    }

    private func endDrag(_ v: DragGesture.Value) {
        if mode == .seek, dragging { seek(to: current + dragSeconds) }
        dragging = false
        dragSeconds = 0
        mode = nil
        lastTranslation = 0
        withAnimation(.easeOut(duration: 0.2)) { hud = nil }
    }

    /// 长按 2 倍速
    private func boost(_ on: Bool) {
        guard let p = player else { return }
        if on {
            if p.timeControlStatus == .playing {
                p.rate = 2.0
                withAnimation(.easeOut(duration: 0.15)) { speedHint = "2x 倍速" }
            }
        } else {
            if p.timeControlStatus == .playing { p.rate = 1.0 }
            withAnimation(.easeOut(duration: 0.2)) { speedHint = nil }
        }
    }

    private func flash(_ text: String) {
        withAnimation(.easeOut(duration: 0.15)) { speedHint = text }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 700_000_000)
            withAnimation(.easeOut(duration: 0.2)) { speedHint = nil }
        }
    }

    /// 出声的关键：不设 playback，手机静音键一拨就没声音
    private func setupAudio() {
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback, mode: .moviePlayback, options: [])
        try? s.setActive(true)
        VolumeControl.prepare()
    }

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

    private let window: Double = 9

    var body: some View {
        // periodic 固定节拍，比 .animation 稳；卡顿主要来自下面的查找方式
        TimelineView(.periodic(from: .now, by: 0.05)) { _ in
            Canvas { ctx, size in
                guard enabled, let p = player else { return }
                let t = p.currentTime().seconds
                guard t.isFinite, t > 0 else { return }

                let laneCount = min(11, max(6, Int((size.height - 140) / 28)))
                var idx = lowerBound(t - window)
                var drawn = 0
                // 一条剧集动辄一万多条，绝不能每帧全表扫
                while idx < comments.count, drawn < 72 {
                    let d = comments[idx]
                    if d.time > t { break }
                    idx += 1
                    drawn += 1
                    let progress = (t - d.time) / window
                    let x = size.width + 30 - CGFloat(progress) * (size.width + 300)
                    let lane = abs(d.id) % laneCount
                    let y = 46 + CGFloat(lane) * 28
                    let text = Text(shorten(d.text))
                        .font(.system(size: 16, weight: .medium))
                        .foregroundColor(color(d.colorHex))
                    ctx.draw(ctx.resolve(text), at: CGPoint(x: x, y: y), anchor: .leading)
                }
            }
        }
    }

    /// comments 已按时间排好序，二分找到窗口起点
    private func lowerBound(_ key: Double) -> Int {
        var lo = 0
        var hi = comments.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if comments[mid].time < key {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        return lo
    }

    private func shorten(_ s: String) -> String {
        s.count > 36 ? String(s.prefix(36)) + "…" : s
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
    var initialKeyword: String = ""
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
        .task {
            // 打开就把当前播放的剧名填进去，并直接搜一次
            if keyword.isEmpty, !initialKeyword.isEmpty {
                keyword = initialKeyword
                runSearch()
            }
        }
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

// MARK: - 系统音量

/// iOS 不允许直接改音量，只能在界面里塞一个隐藏的 MPVolumeView，拽它的滑块
enum VolumeControl {
    private static let box: MPVolumeView = {
        let v = MPVolumeView(frame: CGRect(x: -3000, y: -3000, width: 120, height: 40))
        v.showsRouteButton = false
        v.isUserInteractionEnabled = false
        return v
    }()

    private static var slider: UISlider? {
        box.subviews.compactMap { $0 as? UISlider }.first
    }

    /// 提前挂到 window 上，滑块才会被创建出来
    static func prepare() {
        attach()
    }

    static var value: Float {
        get { AVAudioSession.sharedInstance().outputVolume }
        set { apply(newValue) }
    }

    private static func apply(_ v: Float) {
        attach()
        let target = min(max(v, 0), 1)
        if let s = slider {
            s.value = target
            s.sendActions(for: .touchUpInside)
        } else {
            DispatchQueue.main.async {
                if let s = slider {
                    s.value = target
                    s.sendActions(for: .touchUpInside)
                }
            }
        }
    }

    private static func attach() {
        guard box.superview == nil else { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first,
              let win = scene.windows.first(where: { $0.isKeyWindow }) ?? scene.windows.first
        else { return }
        box.frame = CGRect(x: -3000, y: -3000, width: 120, height: 40)
        win.addSubview(box)
    }
}

// MARK: - 播放器图层

struct PlayerLayerView: UIViewRepresentable {    let player: AVPlayer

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
