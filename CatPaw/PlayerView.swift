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

    @State private var locked = false
    @State private var hideTask: Task<Void, Never>?
    @State private var lastSave: Double = 0

    @AppStorage("dm.gap") private var dmGap: Double = 1.9
    @AppStorage("dm.density") private var dmDensity: Double = 60

    private enum DragMode { case seek, brightness, volume }

    @State private var danmakus: [Danmaku] = []
    @State private var danmakuOn = true
    @State private var danmakuStatus: String?
    @State private var dmHint: String?
    @State private var showPicker = false
    @State private var showDmSettings = false

    @AppStorage("dm.size") private var dmSize: Double = 16
    @AppStorage("dm.alpha") private var dmAlpha: Double = 0.92
    @AppStorage("dm.speed") private var dmSpeed: Double = 9
    @AppStorage("dm.area") private var dmArea: Double = 0.55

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
                DanmakuLayer(player: player, comments: danmakus, enabled: danmakuOn,
                             fontSize: CGFloat(dmSize), alpha: CGFloat(dmAlpha),
                             speed: dmSpeed, area: CGFloat(dmArea),
                             laneGap: CGFloat(dmGap), density: Int(dmDensity))
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }

            // 手势层：左右滑调进度 / 左半屏上下滑亮度 / 右半屏上下滑音量 / 双击暂停 / 长按 2 倍速
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(count: 2) {
                    guard !locked else { return }
                    togglePlay()
                    flash(isPlaying ? "播放" : "暂停")
                }
                .onTapGesture {
                    guard !locked else { return }
                    withAnimation(.easeInOut(duration: 0.2)) { showControls.toggle() }
                    if showControls { scheduleHide() }
                }
                .onLongPressGesture(minimumDuration: 0.9, maximumDistance: 30) {
                    guard !locked else { return }
                    boostStart()
                } onPressingChanged: { pressing in
                    if !pressing { boostStop() }
                }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 12)
                        .onChanged { value in
                            guard !locked else { return }
                            handleDrag(value)
                        }
                        .onEnded { value in
                            guard !locked else { return }
                            endDrag(value)
                        }
                )
                .allowsHitTesting(!locked)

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

            // 左侧锁定按钮，锁上后所有手势失效，防误触
            lockButton
        }
        .statusBarHidden(true)
        .onAppear {
            setupAudio()
            start()
            autoDanmaku()
            recordStart()
            scheduleHide()
        }
        .onDisappear {
            saveProgress(force: true)
            hideTask?.cancel()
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
        .sheet(isPresented: $showDmSettings) {
            DanmakuSettingsView()
                .presentationDetents([.medium, .large])
        }
    }

    // MARK: - 控件

    private var lockButton: some View {
        Button {
            toggleLock()
        } label: {
            Image(systemName: locked ? "lock.fill" : "lock.open")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(.white.opacity(0.9))
                .frame(width: 42, height: 42)
                .background(Circle().fill(Color.black.opacity(locked ? 0.5 : 0.38)))
        }
        .buttonStyle(.plain)
        .opacity(locked || showControls ? 1 : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(.leading, 8)
    }

    private func toggleLock() {
        locked.toggle()
        hideTask?.cancel()
        if locked {
            withAnimation(.easeInOut(duration: 0.2)) { showControls = false }
            flash("屏幕已锁定")
        } else {
            withAnimation(.easeInOut(duration: 0.2)) { showControls = true }
            scheduleHide()
        }
    }

    /// 控件显示 3.5 秒后自己淡出
    private func scheduleHide() {
        hideTask?.cancel()
        guard !locked, !failed else { return }
        hideTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.28)) { showControls = false }
        }
    }

    private var topBar: some View {
        HStack(spacing: 6) {
            Button {
                player?.pause()
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 32, height: 32)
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
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(danmakuOn ? .white : .white.opacity(0.45))
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Color.black.opacity(0.5)))
            }

            Button {
                showDmSettings = true
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Color.black.opacity(0.5)))
            }

            Button {
                showPicker = true
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Color.black.opacity(0.5)))
            }

            Button {
                rotate(toLandscape: !landscape)
            } label: {
                Image(systemName: landscape ? "rectangle.portrait.rotate" : "rectangle.landscape.rotate")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 32, height: 32)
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
        .padding(.bottom, landscape ? 16 : 34)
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

    /// 按住 0.9 秒进 2 倍速
    private func boostStart() {
        guard let p = player, p.timeControlStatus == .playing else { return }
        p.rate = 2.0
        withAnimation(.easeOut(duration: 0.15)) { speedHint = "2x 倍速" }
    }

    private func boostStop() {
        if let p = player, p.rate > 1.0 {
            p.rate = isPlaying ? 1.0 : 0.0
            if !isPlaying { p.pause() }
        }
        withAnimation(.easeOut(duration: 0.2)) { speedHint = nil }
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
        saveProgress()
    }

    // MARK: - 观看记录

    private func recordStart() {
        guard !item.vodId.isEmpty else { return }
        let old = WatchStore.all().first { $0.vodId == item.vodId && $0.siteAPI == item.siteAPI }
        let sameEp = old?.episode == item.episode
        let start = sameEp ? (old?.progress ?? 0) : 0
        WatchStore.upsert(HistoryEntry(
            vodId: item.vodId,
            vodName: item.vodName.isEmpty ? item.title : item.vodName,
            vodPic: item.vodPic ?? "",
            siteAPI: item.siteAPI,
            siteName: item.siteName,
            episode: item.episode,
            progress: start,
            duration: sameEp ? (old?.duration ?? 0) : 0,
            updated: Date()))
        lastSave = start
    }

    private func saveProgress(force: Bool = false) {
        guard !item.vodId.isEmpty, duration > 0, current > 0 else { return }
        if !force, abs(current - lastSave) < 8 { return }
        lastSave = current
        WatchStore.update(vodId: item.vodId, siteAPI: item.siteAPI,
                          episode: item.episode, progress: current, duration: duration)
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
    var fontSize: CGFloat = 16
    var alpha: CGFloat = 0.92
    var speed: Double = 9
    var area: CGFloat = 0.55
    var laneGap: CGFloat = 1.9
    var density: Int = 60

    var body: some View {
        DanmakuOverlay(player: player, comments: comments, enabled: enabled,
                       fontSize: fontSize, alpha: alpha, speed: speed, area: area,
                       laneGap: laneGap, density: density)
            .allowsHitTesting(false)
    }
}

// MARK: - 弹幕渲染（UIKit + CADisplayLink）

/// CADisplayLink 会强引用 target，用个中间人绕开，播放器关掉才能正常释放
private final class LinkProxy: NSObject {
    weak var owner: DanmakuCanvas?
    @objc func step() { owner?.step() }
}

/// SwiftUI 的 Canvas 每帧都要重建文字图层，一万多条弹幕时会把主线程拖死。
/// 这里改成复用 CATextLayer：每帧只改 position，滚动交给 Core Animation 在 GPU 上做。
final class DanmakuCanvas: UIView {
    var comments: [Danmaku] = [] {
        didSet {
            recycleAll()
            measure()
        }
    }
    weak var player: AVPlayer?
    var enabled: Bool = true {
        didSet {
            isHidden = !enabled
            if !enabled { recycleAll() }
        }
    }

    private var link: CADisplayLink?
    private var linkProxy: LinkProxy?
    private var active: [Int: CATextLayer] = [:]
    private var pool: [CATextLayer] = []
    private var lastTime: Double = -1

    // 弹幕调节：字号 / 透明度 / 速度 / 显示区域
    var fontSize: CGFloat = 16 {
        didSet {
            if oldValue != fontSize {
                recycleAll()
                measure()
            }
        }
    }
    var textAlpha: CGFloat = 0.92 {
        didSet { if oldValue != textAlpha { applyAlpha() } }
    }
    /// 一条弹幕从右到左走完全屏用的秒数，越小越快
    var speed: Double = 9 {
        didSet { if oldValue != speed { recycleAll() } }
    }
    /// 弹幕占用画面上部的比例
    var area: CGFloat = 0.55 {
        didSet { if oldValue != area { recycleAll() } }
    }
    /// 行距 = 字号 * laneGap
    var laneGap: CGFloat = 1.9 {
        didSet { if oldValue != laneGap { recycleAll() } }
    }
    /// 同屏最多多少条，越小越稀
    var density: Int = 60

    private var widths: [CGFloat] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
        let proxy = LinkProxy()
        proxy.owner = self
        let l = CADisplayLink(target: proxy, selector: #selector(LinkProxy.step))
        l.preferredFramesPerSecond = 30
        l.add(to: .main, forMode: .common)
        link = l
        linkProxy = proxy
    }

    required init?(coder: NSCoder) { fatalError() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        link?.isPaused = (window == nil)
    }

    deinit {
        link?.invalidate()
    }

    fileprivate func step() {
        tick()
    }

    @objc private func tick() {
        guard enabled, bounds.width > 1, let p = player else { return }
        let t = p.currentTime().seconds
        guard t.isFinite, t > 0 else { return }
        // 暂停或者没推进就不动，省得白刷
        if abs(t - lastTime) < 0.001 { return }
        lastTime = t
        render(at: t)
    }

    private func render(at t: Double) {
        let w = bounds.width
        let lanes = laneCount()
        let span = max(speed, 3)
        let pxPerSec = Double(w + 300) / span

        // 每帧从窗口起点重放一遍轨道分配：同样的输入给出同样的结果，不会跳轨。
        // 一条弹幕的尾巴完全进画面之前，同一条轨道不再排下一条 —— 这就是防重叠。
        var laneFree = [Double](repeating: -1_000_000, count: max(lanes, 1))
        var laneOf: [Int: Int] = [:]
        var picked: [Danmaku] = []
        var idx = lowerBound(t - span)
        let cap = max(density, 10)

        while idx < comments.count, picked.count < cap {
            let d = comments[idx]
            if d.time > t { break }
            let myWidth = width(at: idx)
            idx += 1
            if laneOf[d.id] != nil { continue }

            var lane = -1
            for i in 0..<laneFree.count where laneFree[i] <= d.time {
                lane = i
                break
            }
            if lane < 0 { continue }   // 轨道都占着，这条直接丢掉

            laneFree[lane] = d.time + Double(myWidth) / pxPerSec + 0.6
            laneOf[d.id] = lane
            picked.append(d)
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for d in picked {
            guard let lane = laneOf[d.id] else { continue }
            let progress = (t - d.time) / span
            let x = w + 30 - CGFloat(progress) * (w + 300)
            let y = 44 + CGFloat(lane) * (fontSize * laneGap)
            let layer = textLayer(for: d)
            layer.position = CGPoint(x: x, y: y)
        }
        CATransaction.commit()

        var live = Set<Int>()
        for d in picked { live.insert(d.id) }

        // 已经飞出窗口的回收进池子
        var stale: [Int] = []
        for cid in active.keys where !live.contains(cid) { stale.append(cid) }
        for cid in stale {
            guard let l = active.removeValue(forKey: cid) else { continue }
            l.isHidden = true
            pool.append(l)
        }
    }

    private func laneCount() -> Int {
        let usable = max(bounds.height * area - 44, 50)
        let step = max(fontSize * laneGap, 18)
        return max(1, min(14, Int(usable / step)))
    }

    private func width(at i: Int) -> CGFloat {
        if i >= 0, i < widths.count, widths.count == comments.count { return widths[i] }
        return 180
    }

    /// 一万多条文字宽度在后台算一次，别在每帧里现量
    private func measure() {
        let list = comments
        let size = fontSize
        if list.isEmpty { widths = []; return }
        DispatchQueue.global(qos: .userInitiated).async {
            let font = UIFont.systemFont(ofSize: size, weight: .medium)
            var ws: [CGFloat] = []
            ws.reserveCapacity(list.count)
            for d in list {
                ws.append((d.text as NSString).size(withAttributes: [.font: font]).width + 6)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                if self.comments.count == ws.count {
                    self.widths = ws
                    self.lastTime = -1   // 宽度变了，下一帧重画一次
                }
            }
        }
    }

    private func textLayer(for d: Danmaku) -> CATextLayer {
        if let l = active[d.id] { return l }
        let l = pool.popLast() ?? makeLayer()
        l.isHidden = false
        l.opacity = Float(textAlpha)
        let tag = String(d.id)
        if l.name != tag {
            l.name = tag
            let body = shorten(d.text)
            let font = UIFont.systemFont(ofSize: fontSize, weight: .medium)
            l.string = NSAttributedString(string: body, attributes: [
                .font: font,
                .foregroundColor: textColor(d.colorHex)
            ])
            let w = (body as NSString).size(withAttributes: [.font: font]).width
            l.bounds = CGRect(x: 0, y: 0, width: ceil(w) + 6, height: ceil(fontSize * 1.4))
        }
        active[d.id] = l
        return l
    }

    private func applyAlpha() {
        for (_, l) in active { l.opacity = Float(textAlpha) }
    }

    private func makeLayer() -> CATextLayer {
        let l = CATextLayer()
        l.contentsScale = UIScreen.main.scale
        l.anchorPoint = CGPoint(x: 0, y: 0.5)
        l.alignmentMode = .left
        l.isWrapped = false
        l.masksToBounds = false
        layer.addSublayer(l)
        return l
    }

    private func recycleAll() {
        for (_, l) in active {
            l.isHidden = true
            l.name = nil      // 清掉标记，下次一定会按新字号重设
            pool.append(l)
        }
        active.removeAll()
        lastTime = -1
    }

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

    private func textColor(_ hex: Int) -> UIColor {
        let r = CGFloat((hex >> 16) & 0xFF) / 255
        let g = CGFloat((hex >> 8) & 0xFF) / 255
        let b = CGFloat(hex & 0xFF) / 255
        // 太暗的字在片子上看不见，统一提亮
        if r + g + b < 0.35 { return UIColor(white: 0.88, alpha: 1) }
        return UIColor(red: r, green: g, blue: b, alpha: 1)
    }
}

struct DanmakuOverlay: UIViewRepresentable {
    let player: AVPlayer?
    let comments: [Danmaku]
    let enabled: Bool
    var fontSize: CGFloat = 16
    var alpha: CGFloat = 0.92
    var speed: Double = 9
    var area: CGFloat = 0.55
    var laneGap: CGFloat = 1.9
    var density: Int = 60

    func makeUIView(context: Context) -> DanmakuCanvas {
        let v = DanmakuCanvas()
        v.player = player
        v.fontSize = fontSize
        v.textAlpha = alpha
        v.speed = speed
        v.area = area
        v.laneGap = laneGap
        v.density = density
        v.comments = comments
        v.enabled = enabled
        return v
    }

    func updateUIView(_ v: DanmakuCanvas, context: Context) {
        if v.player !== player { v.player = player }
        if v.comments.count != comments.count || v.comments.first?.time != comments.first?.time {
            v.comments = comments
        }
        if v.fontSize != fontSize { v.fontSize = fontSize }
        if v.textAlpha != alpha { v.textAlpha = alpha }
        if v.speed != speed { v.speed = speed }
        if v.area != area { v.area = area }
        if v.laneGap != laneGap { v.laneGap = laneGap }
        if v.density != density { v.density = density }
        if v.enabled != enabled { v.enabled = enabled }
    }
}

// MARK: - 弹幕调节

struct DanmakuSettingsView: View {
    @AppStorage("dm.size") private var size: Double = 16
    @AppStorage("dm.alpha") private var alpha: Double = 0.92
    @AppStorage("dm.speed") private var speed: Double = 9
    @AppStorage("dm.area") private var area: Double = 0.55
    @AppStorage("dm.gap") private var gap: Double = 1.9
    @AppStorage("dm.density") private var density: Double = 60
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("字号") {
                    HStack(spacing: 10) {
                        Text("小").font(.system(size: 11)).foregroundColor(.secondary)
                        Slider(value: $size, in: 12...26, step: 1)
                        Text("大").font(.system(size: 11)).foregroundColor(.secondary)
                        Text("\(Int(size))")
                            .font(.system(size: 13, weight: .medium))
                            .frame(width: 26, alignment: .trailing)
                    }
                }

                Section("透明度") {
                    HStack(spacing: 10) {
                        Slider(value: $alpha, in: 0.3...1, step: 0.02)
                        Text("\(Int(alpha * 100))%")
                            .font(.system(size: 13, weight: .medium))
                            .frame(width: 42, alignment: .trailing)
                    }
                }

                Section {
                    HStack(spacing: 10) {
                        Slider(value: $speed, in: 4...16, step: 0.5)
                        Text(speedLabel)
                            .font(.system(size: 13, weight: .medium))
                            .frame(width: 26, alignment: .trailing)
                    }
                } header: {
                    Text("滚动速度")
                } footer: {
                    Text("数值越小跑得越快，默认 9 秒走完一屏。")
                }

                Section("显示区域") {
                    Picker("显示区域", selection: $area) {
                        Text("1/4").tag(0.25)
                        Text("半屏").tag(0.55)
                        Text("3/4").tag(0.75)
                        Text("全屏").tag(0.95)
                    }
                    .pickerStyle(.segmented)
                }

                Section {
                    HStack(spacing: 10) {
                        Text("紧").font(.system(size: 11)).foregroundColor(.secondary)
                        Slider(value: $gap, in: 1.3...3.2, step: 0.1)
                        Text("松").font(.system(size: 11)).foregroundColor(.secondary)
                        Text(String(format: "%.1f", gap))
                            .font(.system(size: 13, weight: .medium))
                            .frame(width: 30, alignment: .trailing)
                    }
                } header: {
                    Text("行距")
                } footer: {
                    Text("行与行的间隔，按字号倍数算。调小了能多塞几行，调大了更透气。")
                }

                Section {
                    HStack(spacing: 10) {
                        Slider(value: $density, in: 15...120, step: 5)
                        Text("\(Int(density))")
                            .font(.system(size: 13, weight: .medium))
                            .frame(width: 34, alignment: .trailing)
                    }
                } header: {
                    Text("弹幕密度")
                } footer: {
                    Text("同屏最多显示多少条。片子火的时候一秒能飘几十条过来，调小就只保留一部分。")
                }

                Section {
                    Text("改完立刻生效，不用重开。播放页长按弹幕按钮也可以进来调。")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }
            }
            .navigationTitle("弹幕调节")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var speedLabel: String {
        if speed <= 6 { return "快" }
        if speed <= 9 { return "中" }
        return "慢"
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
