import SwiftUI
import AVKit
import CoreImage
import UniformTypeIdentifiers

struct DetailView: View {
    let vod: Vod
    let site: Site?
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var full: Vod?
    @State private var lines: [(flag: String, episodes: [Episode])] = []
    @State private var lineIndex = 0
    @State private var loading = true
    @State private var errorText: String?

    // 内嵌播放器（全屏层复用同一个 AVPlayer，不会出现两路声音）
    @State private var player: AVPlayer?
    @State private var currentURL: URL?
    @State private var current: Double = 0
    @State private var duration: Double = 0
    @State private var playing = false
    @State private var seeking = false
    @State private var currentEp: Episode?
    @State private var starting = false
    @State private var diagDone = false
    @State private var deadLine: Int? = nil
    @State private var probeURL: URL? = nil
    @State private var tip: String?
    @State private var toast: String?
    @State private var tipTitle = "播放失败"

    @State private var danmakus: [Danmaku] = []
    @State private var dmOn = true

    // 弹幕与画质入口
    @State private var showDmSettings = false
    @State private var showPicker = false
    @State private var showQuality = false
    @State private var showEpisodes = false
    @State private var fpsText = "读取中"
    @State private var resolutionText = "—"

    @AppStorage("play.hd") private var hd: Int = 0
    @AppStorage("play.sharp") private var sharp: Bool = false
    @AppStorage("play.fps60") private var fps60: Bool = false

    // 全屏
    @State private var fullscreen = false
    @State private var showCtrl = true
    @State private var ctrlTask: Task<Void, Never>?

    // 小窗控件自动淡出
    @State private var locked = false
    @State private var lockDim = false
    @State private var lockTask: Task<Void, Never>?
    @State private var chrome = true
    @State private var chromeTask: Task<Void, Never>?

    // 全屏手势
    @State private var mode: DragMode?
    @State private var startValue: Double = 0
    @State private var lastTrans: CGFloat = 0
    @State private var dragSeconds: Double = 0
    @State private var hud: String?
    @State private var boostOn = false
    @State private var touchMoved = false
    @State private var holdTask: Task<Void, Never>?
    @State private var tapTask: Task<Void, Never>?
    @State private var lastTapAt: Date = .distantPast

    @State private var lastSave: Double = 0

    // 外挂字幕
    @State private var cues: [SubCue] = []
    @State private var showSub = false
    @State private var subNow: Double = 0
    @AppStorage("sub.on") private var subOn = true
    @AppStorage("sub.size") private var subSize: Double = 18
    @AppStorage("sub.color") private var subColor: Int = 0
    @AppStorage("sub.bg") private var subBg = true
    @AppStorage("sub.pos") private var subPos: Double = 0.09
    @AppStorage("sub.offset") private var subOffset: Double = 0
    private let subTimer = Timer.publish(every: 0.12, on: .main, in: .common).autoconnect()

    @AppStorage("dm.size") private var dmSize: Double = 16
    @AppStorage("dm.alpha") private var dmAlpha: Double = 0.92
    @AppStorage("dm.speed") private var dmSpeed: Double = 9
    @AppStorage("dm.area") private var dmArea: Double = 0.55
    @AppStorage("dm.gap") private var dmGap: Double = 1.9
    @AppStorage("dm.density") private var dmDensity: Double = 60

    private enum DragMode { case seek, brightness, volume }

    private let ticker = Timer.publish(every: 0.4, on: .main, in: .common).autoconnect()

    private var display: Vod { full ?? vod }

    var body: some View {
        ZStack {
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

            if fullscreen {
                fullLayer
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .statusBarHidden(fullscreen)
        .navigationBarHidden(true)
        // 全屏时把底部 tab 栏也藏掉
        .toolbar(fullscreen ? .hidden : .visible, for: .tabBar)
        .onReceive(ticker) { _ in sync() }
        .onReceive(subTimer) { _ in
            guard !cues.isEmpty, let p = player else { return }
            let t = p.currentTime().seconds
            if t.isFinite, t >= 0 { subNow = t - subOffset }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            // 后台期间 requestGeometryUpdate 会被系统回收，回前台必须重发
            setOrientation(landscape: fullscreen)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            // 调音量/亮度时直接划出后台，手势会被系统打断，touchEnded 不触发，
            // HUD 和拖动状态会留在屏幕上，这里强制清干净
            holdTask?.cancel()
            holdTask = nil
            tapTask?.cancel()
            tapTask = nil
            if boostOn, let p = player {
                p.rate = playing ? 1.0 : 0.0
                boostOn = false
            }
            resetTouch()
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            hud = nil
            mode = nil
            dragSeconds = 0
            lastTrans = 0
            touchMoved = false
            if fullscreen {
                showCtrl = true
                scheduleCtrlHide()
            }
            refreshIdleTimer()
            setOrientation(landscape: fullscreen)
        }
        .task { await load() }
        .onDisappear {
            player?.pause()
            UIApplication.shared.isIdleTimerDisabled = false
            ctrlTask?.cancel()
            holdTask?.cancel()
            tapTask?.cancel()
            resetTouch()
        }
        .sheet(isPresented: $showDmSettings) {
            DanmakuSettingsView()
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showPicker) {
            DanmakuPicker(initialKeyword: DanmakuClient.guess(display.vod_name).name) { ep in
                Task {
                    danmakus = (try? await DanmakuClient.comments(ep.episodeId)) ?? []
                }
            }
        }
        .sheet(isPresented: $showQuality) {
            QualityView(fpsText: fpsText,
                        resolutionText: resolutionText,
                        refreshRate: UIScreen.main.maximumFramesPerSecond)
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showEpisodes) {
            EpisodeListView(flags: lines.map { $0.flag },
                            lineIndex: lineIndex,
                            episodes: lines.indices.contains(lineIndex) ? lines[lineIndex].episodes : [],
                            currentTitle: currentEp?.title,
                            onLine: { i in switchLine(to: i) },
                            onPick: { ep in Task { await start(at: ep) } })
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showSub) {
            SubtitleSettingsView(cueCount: cues.count,
                                 onText: { txt in applySub(txt) },
                                 onURL: { raw in loadSubURL(raw) },
                                 onClear: { cues = []; SubtitleCache.clear(vodId: vod.id) })
                .presentationDetents([.medium, .large])
        }
        .onChange(of: hd) { _ in applyQuality() }
        .onChange(of: sharp) { _ in applyQuality() }
        .onChange(of: fps60) { _ in applyQuality() }
        .onChange(of: playing) { _ in refreshIdleTimer() }
        .onChange(of: fullscreen) { _ in refreshIdleTimer() }
        .alert(tipTitle, isPresented: .init(get: { tip != nil }, set: { if !$0 { tip = nil; probeURL = nil } })) {
            Button("好", role: .cancel) { tip = nil; probeURL = nil }
            if let u = probeURL {
                Button("用系统播放器试") {
                    UIApplication.shared.open(u)
                    tip = nil
                    probeURL = nil
                }
            }
        } message: {
            Text(tip ?? "")
        }
        .overlay(alignment: .top) {
            if let toast = toast {
                Text(toast)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(Color.black.opacity(0.78), in: Capsule())
                    .padding(.top, 64)
                    .padding(.horizontal, 24)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
    }

    private func showToast(_ text: String, sec: Double = 3.2) {
        toast = text
        let mine = text
        Task {
            try? await Task.sleep(nanoseconds: UInt64(max(sec, 0.5) * 1_000_000_000))
            if toast == mine { toast = nil }
        }
    }

    /// 起播后盯着画面输出：给足缓冲时间，真出不来才换线路
    private func diagVideo() {
        Task { @MainActor in
            guard let it0 = player?.currentItem else { return }
            var waited = 0
            var hinted = false
            while waited < 16 {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                waited += 2
                guard let it = player?.currentItem, it === it0 else { return }
                if it.presentationSize.width > 1 { return }   // 画面已经出来了，不打扰
                if waited >= 6, !hinted {
                    hinted = true
                    showToast("画面还在缓冲，这条 4K 分片比较大，稍等", sec: 5)
                }
            }
            guard let it = player?.currentItem, it === it0, !diagDone else { return }
            let ps = it.presentationSize
            var vCount = 0
            if #available(iOS 16.0, *) {
                vCount = ((try? await it.asset.loadTracks(withMediaType: .video)) ?? []).count
            } else {
                vCount = it.asset.tracks(withMediaType: .video).count
            }
            var s = "输出\(Int(ps.width))x\(Int(ps.height)) 视频轨\(vCount)"
            if let e = it.errorLog()?.events.last { s += " err\(e.errorStatusCode)" }
            diagDone = true
            tipTitle = "这条线路出不来画面"
            tip = "播放器没认出画面轨（\(s)）。点下面可以用系统播放器直接播这条地址，验证是 iOS 解不了这个封装，还是 App 的问题。"
            probeURL = currentURL
            if lines.count > 1, let ep = currentEp {
                deadLine = lineIndex
                let next = (lineIndex + 1) % lines.count
                let keep = current
                lineIndex = next
                await start(at: ep, resume: keep)
            }
        }
    }

    // MARK: - 上半屏播放器

    private var screen: some View {
        ZStack {
            Color.black

            if let p = player, !fullscreen {
                PlayerLayerView(player: p)
                if dmOn, !danmakus.isEmpty {
                    DanmakuLayer(player: p, comments: danmakus, enabled: dmOn,
                                 fontSize: CGFloat(dmSize), alpha: CGFloat(dmAlpha),
                                 speed: dmSpeed, area: CGFloat(dmArea),
                                 laneGap: CGFloat(dmGap), density: Int(dmDensity))
                        .allowsHitTesting(false)
                }
                if subOn, !cues.isEmpty {
                    SubtitleLayer(cues: cues, time: subNow,
                                  size: max(subSize * 0.72, 11),
                                  colorIndex: subColor, bgOn: subBg,
                                  bottom: subPos * 0.7)
                        .allowsHitTesting(false)
                }
            } else if player == nil {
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

            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    controlButton("chevron.left") { dismiss() }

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
                }
                .padding(8)

                Spacer()

                bottomBar(full: false)
            }
            .opacity(chrome ? 1 : 0)
            .allowsHitTesting(chrome)
        }
        .aspectRatio(16.0 / 9.0, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .clipped()
        .background(Color.black)
        .contentShape(Rectangle())
        .onTapGesture { pokeChrome() }
    }

    private func controlButton(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.white.opacity(0.9))
                .frame(width: 34, height: 34)
                .background(Circle().fill(Color.black.opacity(0.45)))
        }
        .buttonStyle(.plain)
    }

    private var centerButton: some View {
        Button {
            toggle()
        } label: {
            Image(systemName: playing ? "pause.fill" : "play.fill")
                .font(.system(size: 22, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: 54, height: 54)
                .background(Circle().fill(Color.black.opacity(0.34)))
        }
        .buttonStyle(.plain)
    }

    /// 自绘进度条：轨道细、点按任意位置直接跳，拖动跟手
    private var seekBar: some View {
        GeometryReader { geo in
            let w = max(geo.size.width, 1)
            let ratio = duration > 0 ? CGFloat(min(max(current / duration, 0), 1)) : 0
            let knob: CGFloat = 11

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.22))
                    .frame(height: 3)
                Capsule()
                    .fill(Color.white)
                    .frame(width: max(w * ratio, 0), height: 3)
                Circle()
                    .fill(Color.white)
                    .frame(width: knob, height: knob)
                    .shadow(color: .black.opacity(0.3), radius: 2, x: 0, y: 1)
                    .offset(x: min(max(w * ratio - knob / 2, 0), w - knob))
            }
            .frame(width: w, height: 18, alignment: .leading)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        guard duration > 0 else { return }
                        seeking = true
                        let p = min(max(v.location.x / w, 0), 1)
                        current = Double(p) * duration
                    }
                    .onEnded { v in
                        guard duration > 0 else { seeking = false; return }
                        let p = min(max(v.location.x / w, 0), 1)
                        let target = Double(p) * duration
                        player?.seek(to: CMTime(seconds: target, preferredTimescale: 600))
                        current = target
                        seeking = false
                        lastSave = target
                    }
            )
        }
        .frame(height: 18)
    }

    private var qualityLabel: String {
        switch hd {
        case 1: return "1080P"
        case 2: return "4K"
        default: return "原画"
        }
    }

    private func roundBtn(_ icon: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size * 0.4, weight: .semibold))
                .foregroundColor(.white.opacity(0.92))
                .frame(width: size, height: size)
                .background(Circle().fill(Color.white.opacity(0.22)))
        }
        .buttonStyle(.plain)
    }

    private func pillBtn(_ text: String, tinted: Bool, small: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text)
                .font(.system(size: small ? 12 : 13, weight: .medium))
                .foregroundColor(.white)
                .lineLimit(1)
                .frame(width: small ? 40 : 56)
                .padding(.vertical, small ? 5 : 7)
                .background(Capsule().fill(tinted ? Color(red: 0.18, green: 0.46, blue: 0.96)
                                                  : Color.white.opacity(0.22)))
        }
        .buttonStyle(.plain)
    }

    /// 仿系统 Slider 外观，但整条轨道都能点：点哪跳哪，松手即定位并起播
    private func seekSlider(height: CGFloat) -> some View {
        GeometryReader { geo in
            let w = max(geo.size.width, 1)
            let ratio = duration > 0 ? CGFloat(min(max(current / duration, 0), 1)) : 0
            let knob = height * 0.66
            let bar = max(height * 0.16, 3)

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.24))
                    .frame(height: bar)
                Capsule()
                    .fill(Color.white)
                    .frame(width: max(w * ratio, 0), height: bar)
                Circle()
                    .fill(Color.white)
                    .frame(width: knob, height: knob)
                    .shadow(color: .black.opacity(0.28), radius: 2.5, x: 0, y: 1)
                    .offset(x: min(max(w * ratio - knob / 2, 0), w - knob))
            }
            .frame(width: w, height: height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        guard duration > 0 else { return }
                        seeking = true
                        let p = min(max(v.location.x / w, 0), 1)
                        current = Double(p) * duration
                    }
                    .onEnded { v in
                        guard duration > 0 else { seeking = false; return }
                        let p = min(max(v.location.x / w, 0), 1)
                        let target = Double(p) * duration
                        player?.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                                     toleranceBefore: .zero,
                                     toleranceAfter: .zero)
                        current = target
                        seeking = false
                        lastSave = target
                        if !playing, let p = player {
                            p.play()
                            playing = true
                            scheduleChrome()
                        }
                    }
            )
        }
        .frame(height: height)
    }

    private func bottomBar(full: Bool) -> some View {
        let col = full ? CGFloat(52) : CGFloat(34)
        return VStack(spacing: full ? 12 : 7) {
            HStack(spacing: full ? 11 : 7) {
                Text(fmt(current))
                    .font(.system(size: full ? 12 : 10, weight: .medium))
                    .foregroundColor(.white.opacity(0.85))
                    .monospacedDigit()
                    .frame(width: col, alignment: .leading)

                seekSlider(height: full ? 30 : 24)

                Text("-" + fmt(max(duration - current, 0)))
                    .font(.system(size: full ? 12 : 10, weight: .medium))
                    .foregroundColor(.white.opacity(0.85))
                    .monospacedDigit()
                    .frame(width: col, alignment: .trailing)
            }

            HStack(spacing: full ? 12 : 7) {
                Button {
                    toggle()
                } label: {
                    Image(systemName: playing ? "pause.fill" : "play.fill")
                        .font(.system(size: full ? 17 : 12, weight: .bold))
                        .foregroundColor(.black)
                        .frame(width: full ? 44 : 29, height: full ? 44 : 29)
                        .background(Circle().fill(Color.white))
                }
                .buttonStyle(.plain)
                .frame(width: col)

                if full {
                    roundBtn("backward.end.fill", size: 38) { prevEpisode() }
                    roundBtn("forward.end.fill", size: 38) { nextEpisode() }
                }

                Spacer(minLength: 4)

                pillBtn("弹", tinted: dmOn, small: !full) { dmOn.toggle() }
                pillBtn("选集", tinted: false, small: !full) { showEpisodes = true }

                roundBtn(full ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                         size: full ? 38 : 29) {
                    if full { exitFull() } else { enterFull() }
                }
                .frame(width: col)
            }
        }
        .padding(.horizontal, full ? 10 : 12)
        .padding(.bottom, 6)
        .background(alignment: .bottom) {
            if !full {
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black.opacity(0.08), location: 0.20),
                        .init(color: .black.opacity(0.28), location: 0.48),
                        .init(color: .black.opacity(0.56), location: 0.74),
                        .init(color: .black.opacity(0.80), location: 1)
                    ],
                    startPoint: .top, endPoint: .bottom
                )
                .frame(height: 108)
                .allowsHitTesting(false)
            }
        }
    }

    // MARK: - 底部渐变遮罩（横向铺满整屏，含两侧安全区）

    private var bottomScrim: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .black.opacity(0.10), location: 0.22),
                    .init(color: .black.opacity(0.34), location: 0.50),
                    .init(color: .black.opacity(0.62), location: 0.76),
                    .init(color: .black.opacity(0.88), location: 1)
                ],
                startPoint: .top, endPoint: .bottom
            )
            .frame(height: 196)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    // MARK: - 全屏层（就地放大，不跳页面）

    private var fullLayer: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let p = player {
                PlayerLayerView(player: p).ignoresSafeArea()
            }

            if dmOn, !danmakus.isEmpty {
                DanmakuLayer(player: player, comments: danmakus, enabled: dmOn,
                             fontSize: CGFloat(dmSize), alpha: CGFloat(dmAlpha),
                             speed: dmSpeed, area: CGFloat(dmArea),
                             laneGap: CGFloat(dmGap), density: Int(dmDensity))
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }

            if showCtrl { bottomScrim }

            if subOn, !cues.isEmpty {
                SubtitleLayer(cues: cues, time: subNow,
                              size: subSize,
                              colorIndex: subColor, bgOn: subBg,
                              bottom: subPos + 0.12)
                    .allowsHitTesting(false)
            }

            Color.clear
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { v in touchChanged(v) }
                        .onEnded { v in touchEnded(v) }
                )

            if mode == .seek, dragSeconds != 0 {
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

            if let hud = hud, mode != .seek {
                Text(hud)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color.black.opacity(0.66)))
            }

            // 左侧屏幕锁定
            if showCtrl || locked {
                HStack {
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) { toggleLock() }
                    } label: {
                        Image(systemName: locked ? "lock.fill" : "lock.open")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(.white.opacity(0.95))
                            .frame(width: 54, height: 36)
                            .background(RoundedRectangle(cornerRadius: 9)
                                .fill(Color.white.opacity(locked ? 0.30 : 0.18)))
                            .overlay(RoundedRectangle(cornerRadius: 9)
                                .stroke(Color.white.opacity(0.38), lineWidth: 0.5))
                            .opacity(lockDim ? 0 : 1)
                            .allowsHitTesting(!lockDim)
                            .animation(.easeOut(duration: 0.35), value: lockDim)
                    }
                    .buttonStyle(.plain)
                    .contentShape(Rectangle())
                    Spacer()
                }
                .padding(.leading, 18)
                .zIndex(20)
            }

            VStack {
                if showCtrl && !locked {
                    HStack(spacing: 10) {
                        controlButton("chevron.left") { exitFull() }
                        if let ep = currentEp {
                            Text("\(display.vod_name) · \(ep.title)")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(.white.opacity(0.85))
                                .lineLimit(1)
                        }
                        Spacer()
                        if boostOn {
                            Text("2×")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(Color.black.opacity(0.55)))
                        }
                        controlButton(dmOn ? "text.bubble.fill" : "text.bubble") { dmOn.toggle() }
                        controlButton("slider.horizontal.3") { showDmSettings = true }
                        controlButton(subOn ? "captions.bubble.fill" : "captions.bubble") { showSub = true }
                        controlButton("magnifyingglass") { showPicker = true }
                        controlButton("wand.and.stars") { showQuality = true }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 14)
                }

                Spacer()

                if showCtrl && !locked {
                    bottomBar(full: true)
                }
            }
                .ignoresSafeArea(.container, edges: .bottom)
                .statusBarHidden(true)
                .transition(.opacity)
        }
    }

    // MARK: - 全屏手势

    private func touchChanged(_ v: DragGesture.Value) {
        guard !locked else { return }
        if holdTask == nil, mode == nil, !touchMoved, !boostOn {
            let task = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 900_000_000)
                guard !Task.isCancelled else { return }
                guard !touchMoved, mode == nil, playing else { return }
                boostOn = true
                player?.rate = 2.0
            }
            holdTask = task
        }

        if boostOn { return }

        guard !touchMoved else {
            applyDrag(v)
            return
        }
        guard abs(v.translation.width) > 12 || abs(v.translation.height) > 12 else { return }
        touchMoved = true
        holdTask?.cancel()
        holdTask = nil
        applyDrag(v)
    }

    private func touchEnded(_ v: DragGesture.Value) {
        if locked {
            // 锁定后按钮已淡出：点一下先点亮，亮着时双击画面也能直接解锁
            if !touchMoved {
                if lockDim {
                    lockDim = false
                    startLockFade()
                    lastTapAt = .distantPast
                } else {
                    let now = Date()
                    if now.timeIntervalSince(lastTapAt) < 0.4 {
                        lastTapAt = .distantPast
                        withAnimation(.easeInOut(duration: 0.18)) { unlock() }
                    } else {
                        lastTapAt = now
                    }
                }
            }
            resetTouch()
            return
        }
        holdTask?.cancel()
        holdTask = nil

        if boostOn {
            if let p = player { p.rate = playing ? 1.0 : 0.0 }
            boostOn = false
            resetTouch()
            return
        }
        if !touchMoved {
            resetTouch()
            handleTap()
            return
        }
        if mode == .seek, dragSeconds != 0 {
            let target = min(max(current + dragSeconds, 0), max(duration - 1, 0))
            player?.seek(to: CMTime(seconds: target, preferredTimescale: 600))
            current = target
        }
        resetTouch()
    }

    private func resetTouch() {
        mode = nil
        lastTrans = 0
        dragSeconds = 0
        touchMoved = false
        withAnimation(.easeOut(duration: 0.2)) { hud = nil }
    }

    private func handleTap() {
        guard !locked else { return }
        let now = Date()
        if now.timeIntervalSince(lastTapAt) < 0.35 {
            lastTapAt = .distantPast
            tapTask?.cancel()
            tapTask = nil
            toggle()
            return
        }
        lastTapAt = now
        tapTask?.cancel()
        tapTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.2)) { showCtrl.toggle() }
            if showCtrl { scheduleCtrlHide() } else { ctrlTask?.cancel() }
        }
    }

    private func applyDrag(_ v: DragGesture.Value) {
        if mode == nil {
            if abs(v.translation.width) > abs(v.translation.height) {
                mode = .seek
            } else if v.startLocation.x < UIScreen.main.bounds.width / 2 {
                mode = .brightness
                startValue = Double(UIScreen.main.brightness)
            } else {
                mode = .volume
                startValue = Double(VolumeControl.value)
            }
            lastTrans = 0
        }
        guard let m = mode else { return }

        switch m {
        case .seek:
            let w = max(UIScreen.main.bounds.width, 1)
            dragSeconds = Double(v.translation.width) / Double(w) * 150
        case .brightness, .volume:
            let h = max(UIScreen.main.bounds.height, 1)
            let step = Double(v.translation.height - lastTrans) / Double(h)
            lastTrans = v.translation.height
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

    // MARK: - 进出全屏

    private func enterFull() {
        guard player != nil else { return }
        withAnimation(.easeInOut(duration: 0.25)) { fullscreen = true }
        showCtrl = true
        locked = false
        lockDim = false
        lockTask?.cancel()
        chromeTask?.cancel()
        setOrientation(landscape: true)
        scheduleCtrlHide()
    }

    private func exitFull() {
        if boostOn, let p = player {
            p.rate = playing ? 1.0 : 0.0
            boostOn = false
        }
        withAnimation(.easeInOut(duration: 0.25)) { fullscreen = false }
        showCtrl = true
        locked = false
        lockDim = false
        lockTask?.cancel()
        ctrlTask?.cancel()
        chrome = true
        scheduleChrome()
        setOrientation(landscape: false)
    }

    private func pokeChrome() {
        if !chrome {
            withAnimation(.easeIn(duration: 0.18)) { chrome = true }
        }
        scheduleChrome()
    }

    private func scheduleChrome() {
        chromeTask?.cancel()
        guard playing, !fullscreen else { return }
        chromeTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            guard !Task.isCancelled, playing, !fullscreen else { return }
            withAnimation(.easeOut(duration: 0.3)) { chrome = false }
        }
    }

    private func scheduleCtrlHide() {
        ctrlTask?.cancel()
        ctrlTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.28)) { showCtrl = false }
        }
    }

    private func setOrientation(landscape: Bool) {
        if #available(iOS 16.0, *) {
            applyOrientation(landscape)
            // 刚回前台时 windowScene 还没激活，第一次请求常被吞掉，再补两次
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { self.applyOrientation(landscape) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { self.applyOrientation(landscape) }
        }
    }

    private func applyOrientation(_ landscape: Bool) {
        if #available(iOS 16.0, *) {
            guard let scene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive })
                ?? UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first
            else { return }

            let wanted: UIInterfaceOrientationMask = landscape ? .landscapeRight : .portrait
            AppDelegate.mask = wanted
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: wanted))

            for w in scene.windows {
                w.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            }
        }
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
                            ChipButton(title: lines[i].flag.uppercased().contains("4K")
                                       ? lines[i].flag + "（iOS 播不了）"
                                       : lines[i].flag, active: i == lineIndex) {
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
        if let raw = SubtitleCache.load(vodId: vod.id) {
            let parsed = SubtitleParser.parse(raw)
            if !parsed.isEmpty { cues = parsed }
        }
        // 从观看记录进来时接着上次那一集、上次的进度播
        let last = WatchStore.all().first { $0.vodId == vod.id && $0.siteAPI == (site.api) }
        let resumeEp = last.flatMap { h in
            lines.flatMap { $0.episodes }.first { $0.title == h.episode }
        }
        // 自动起播不先选 4K：这条 4K 是 HEVC，iOS 自带的 AVPlayer 只出声音不出画面，
        // 先挑一条非 4K 的直接播；想看 4K 可以手动点，点了会真的去试
        if let p = lines.firstIndex(where: { !$0.flag.uppercased().contains("4K") }) {
            lineIndex = p
        } else if !lines.isEmpty {
            tipTitle = "这部片只有 4K 线路"
            tip = "iOS 解不了 TS 封装的 HEVC 4K，这部片在这里可能没有能播的线路，安卓端可以。"
            return
        }
        if let ep = resumeEp {
            await start(at: ep, resume: last?.progress ?? 0)
        } else if let first = lines.first?.episodes.first {
            await start(at: first)
        }
    }

    private func switchLine(to i: Int) {
        guard i != lineIndex, i < lines.count else { return }
        // 太奇内置 4K 是 TS 封装的 HEVC，iOS 的 AVPlayer 和系统播放器都只出声音不出画面
        // （安卓 ExoPlayer 能播）。这里直接说清楚，不再让它黑屏十几秒
        if lines[i].flag.uppercased().contains("4K") {
            tipTitle = "这条 4K 在 iOS 上播不了"
            tip = "系统播放器解不了这个 TS 封装的 HEVC 4K，只有声音没有画面，安卓端可以正常播。先用其它线路看吧。"
            return
        }
        lineIndex = i
        if let first = lines[i].episodes.first {
            Task { await start(at: first) }
        }
    }

    private func start(at ep: Episode, resume: Double = 0) async {
        guard let site = site else { return }
        // 只拦“给了个 http 网页地址、不是直链”的普通 CMS 线路；
        // 太奇和 zijian 密文都不是网页地址，不能在这里被挡掉
        if !site.isWencai, !site.isMtq, site.key.hasPrefix("cms_"),
           ep.raw.hasPrefix("http"), !Episode.isMediaURL(ep.raw) {
            tip = "这条线路给的是网页解析地址，不是视频直链，换上面标 m3u8 的线路试试"
            return
        }
        starting = true
        defer { starting = false }
        guard !lines.isEmpty else {
            tip = "该资源没有剧集信息"
            return
        }
        // 当前线路优先，失败自动换其它线路（同一集序号），全挂才提示
        let first = min(max(lineIndex, 0), lines.count - 1)
        var order = [first]
        order.append(contentsOf: lines.indices.filter { $0 != first })
        // 刚刚证实“只有声音没画面”的线路，这一轮不再回头试
        if let d = deadLine, lines.count > 1 { order.removeAll { $0 == d } }
        order = Array(order.prefix(3))
        var lastError = "播放失败"
        var firstError = ""
        for idx in order where idx < lines.count {
            let eps = lines[idx].episodes
            guard !eps.isEmpty else { continue }
            var pos = lines[first].episodes.firstIndex(where: { $0.title == ep.title }) ?? 0
            if pos >= eps.count { pos = eps.count - 1 }
            let target = eps[pos]
            let flag = lines[idx].flag
            do {
                let url = try await model.playUrl(site: site, flag: flag, id: target.raw)
                guard let link = URL(string: url) else { throw CatError.badURL }
                if idx != first {
                    showToast("\(lines[first].flag) 播不了：\(firstError.isEmpty ? "未知原因" : firstError)，已切到 \(flag)")
                }
                lineIndex = idx
                install(link: link, ep: target, resume: resume)
                return
            } catch {
                let msg = error.localizedDescription
                lastError = "\(flag)：\(msg)"
                if idx == first { firstError = msg }
            }
        }
        tip = lastError
    }

    private func install(link: URL, ep: Episode, resume: Double = 0) {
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
        if resume > 1, let p = player {
            let t = CMTime(seconds: resume, preferredTimescale: 600)
            p.seek(to: t, toleranceBefore: .zero, toleranceAfter: .zero)
            current = resume
        }
        playing = true
        lastSave = 0
        chrome = true
        scheduleChrome()
        danmakus = []
        applyQuality()
        readFPS()
        diagVideo()

        WatchStore.upsert(HistoryEntry(vodId: display.id,
                                       vodName: display.vod_name,
                                       vodPic: display.vod_pic ?? "",
                                       siteAPI: site?.api ?? "",
                                       siteName: site?.name ?? "",
                                       episode: ep.title,
                                       progress: resume,
                                       duration: 0,
                                       updated: Date()))

        let title = "\(display.vod_name) · \(ep.title)"
        let epNo = episodeNumber(for: ep)
        Task {
            let list = await DanmakuClient.autoLoad(title: title, episodeHint: epNo)
            danmakus = list
        }
    }

    /// 播着视频（或停在全屏）就别让屏幕睡过去
    private func refreshIdleTimer() {
        UIApplication.shared.isIdleTimerDisabled = (player != nil && (playing || fullscreen))
    }

    /// 当前这一集在所选线路里的序号（从 1 开始），给弹幕匹配用
    private func episodeNumber(for ep: Episode) -> Int? {
        if lines.indices.contains(lineIndex) {
            let eps = lines[lineIndex].episodes
            if let i = eps.firstIndex(where: { $0.raw == ep.raw || $0.title == ep.title }) {
                return i + 1
            }
        }
        let digits = ep.title.filter { $0.isNumber }
        return Int(digits)
    }

    private func toggleLock() {
        if locked {
            unlock()
        } else {
            ctrlTask?.cancel()
            showCtrl = false
            locked = true
            startLockFade()
        }
    }

    private func unlock() {
        lockTask?.cancel()
        lockTask = nil
        lockDim = false
        locked = false
        showCtrl = true
        scheduleCtrlHide()
    }

    /// 锁上后 2.5 秒，锁按钮完全淡出，点一下画面恢复一下再点才生效
    private func startLockFade() {
        lockTask?.cancel()
        lockDim = false
        lockTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled, locked else { return }
            lockDim = true
        }
    }

    private func prevEpisode() {
        let eps = lines.indices.contains(lineIndex) ? lines[lineIndex].episodes : []
        guard let cur = currentEp,
              let idx = eps.firstIndex(where: { $0.raw == cur.raw || $0.title == cur.title }),
              idx > 0 else { return }
        let prev = eps[idx - 1]
        Task { await start(at: prev) }
    }

    private func nextEpisode() {
        let eps = lines.indices.contains(lineIndex) ? lines[lineIndex].episodes : []
        guard let cur = currentEp,
              let idx = eps.firstIndex(where: { $0.raw == cur.raw || $0.title == cur.title }),
              idx + 1 < eps.count else { return }
        let next = eps[idx + 1]
        Task { await start(at: next) }
    }

    private func toggle() {
        guard let p = player else { return }
        if p.rate > 0 {
            p.pause()
        } else {
            p.play()
        }
        playing = p.rate > 0
        if playing {
            scheduleChrome()
        } else {
            chromeTask?.cancel()
            withAnimation(.easeIn(duration: 0.15)) { chrome = true }
        }
    }

    // MARK: - 画质 / 帧率
    // 和全屏播放器共用同一套 @AppStorage，两个界面设置同步

    private func applyQuality() {
        guard let it = player?.currentItem else { return }
        switch hd {
        case 1: it.preferredMaximumResolution = CGSize(width: 1920, height: 1080)
        case 2: it.preferredMaximumResolution = CGSize(width: 3840, height: 2160)
        default: it.preferredMaximumResolution = .zero
        }
        it.videoComposition = makeComposition(it)
    }

    private func makeComposition(_ avItem: AVPlayerItem) -> AVVideoComposition? {
        guard sharp || fps60 else { return nil }
        let useSharp = sharp
        let base = AVVideoComposition(asset: avItem.asset) { request in
            let original = request.sourceImage
            guard original.extent.width > 1 else {
                request.finish(with: original, context: nil)
                return
            }
            var out = original.clampedToExtent()

            if useSharp {
                if let f = CIFilter(name: "CISharpenLuminance",
                                    parameters: [kCIInputImageKey: out,
                                                 kCIInputSharpnessKey: 1.2]),
                   let o = f.outputImage {
                    out = o.clampedToExtent()
                }
                if let c = CIFilter(name: "CIColorControls",
                                    parameters: [kCIInputImageKey: out,
                                                 kCIInputContrastKey: 1.13,
                                                 kCIInputSaturationKey: 1.22,
                                                 kCIInputBrightnessKey: 0.0]),
                   let o2 = c.outputImage {
                    out = o2
                }
            }
            request.finish(with: out.cropped(to: original.extent), context: nil)
        }

        guard let m = base.mutableCopy() as? AVMutableVideoComposition else { return base }
        // HLS 上不显式给帧时长，系统会直接跳过这条合成管线 —— 这是"开了增强没变化"的主因
        m.frameDuration = CMTime(value: 1, timescale: fps60 ? 60 : 30)
        if let size = avItem.asset.tracks(withMediaType: .video).first?.naturalSize, size.width > 1 {
            m.renderSize = size
        }
        return m
    }

    private func readFPS() {
        guard let asset = player?.currentItem?.asset else { return }
        DispatchQueue.global(qos: .utility).async {
            let rate = asset.tracks(withMediaType: .video).first?.nominalFrameRate ?? 0
            DispatchQueue.main.async {
                fpsText = rate > 1 ? String(format: "%.1f fps", rate) : "未知"
            }
        }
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

        let size = it.presentationSize
        if size.width > 1, size.height > 1 {
            let t = "\(Int(size.width))×\(Int(size.height))"
            if t != resolutionText { resolutionText = t }
        }

        if duration > 0, let ep = currentEp, abs(current - lastSave) >= 5 {
            lastSave = current
            WatchStore.update(vodId: display.id,
                              siteAPI: site?.api ?? "",
                              episode: ep.title,
                              progress: current,
                              duration: duration)
        }
    }

    // MARK: - 外挂字幕载入

    private func applySub(_ raw: String) {
        let parsed = SubtitleParser.parse(raw)
        guard !parsed.isEmpty else {
            tipTitle = "字幕"
            tip = "没解析出字幕内容，请确认文件是 srt / vtt / ass"
            return
        }
        cues = parsed
        SubtitleCache.save(raw, vodId: vod.id)
        subOn = true
        subNow = (player?.currentTime().seconds ?? 0) - subOffset
        tipTitle = "字幕"
        tip = "已载入 \(parsed.count) 条字幕"
    }

    private func loadSubURL(_ raw: String) {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let u = URL(string: t), u.scheme?.hasPrefix("http") == true else {
            tipTitle = "字幕"
            tip = "链接格式不对"
            return
        }
        Task {
            do {
                var req = URLRequest(url: u)
                req.setValue("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/118.0.0.0 Safari/537.36",
                             forHTTPHeaderField: "User-Agent")
                let (data, _) = try await URLSession.shared.data(for: req)
                let txt = String(data: data, encoding: .utf8)
                    ?? String(data: data, encoding: .utf16)
                    ?? String(decoding: data, as: UTF8.self)
                applySub(txt)
            } catch {
                tipTitle = "字幕"
                tip = "下载失败：\(error.localizedDescription)"
            }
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

// MARK: - 外挂字幕（解析 + 渲染 + 设置面板）

struct SubCue: Hashable {
    let start: Double
    let end: Double
    let text: String
}

enum SubtitleParser {
    static func parse(_ raw: String) -> [SubCue] {
        let t = raw.replacingOccurrences(of: "\r\n", with: "\n")
                   .replacingOccurrences(of: "\r", with: "\n")
        if t.contains("[Events]") || t.contains("Dialogue:") {
            return parseASS(t)
        }
        return parseSRT(t)
    }

    private static func sec(_ raw: String) -> Double? {
        let v = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                   .replacingOccurrences(of: ",", with: ".")
        guard !v.isEmpty else { return nil }
        var mult = 1.0
        var total = 0.0
        for part in v.components(separatedBy: ":").reversed() {
            guard let d = Double(part) else { return nil }
            total += d * mult
            mult *= 60
        }
        return total
    }

    private static func clean(_ s: String) -> String {
        var t = s
        t = t.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\{[^}]*\\}", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\N", with: "\n")
        t = t.replacingOccurrences(of: "\\n", with: "\n")
        t = t.replacingOccurrences(of: "&nbsp;", with: " ")
        t = t.replacingOccurrences(of: "&amp;", with: "&")
        t = t.replacingOccurrences(of: "&lt;", with: "<")
        t = t.replacingOccurrences(of: "&gt;", with: ">")
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func splitBlocks(_ s: String) -> [String] {
        let ns = s as NSString
        guard let re = try? NSRegularExpression(pattern: "\n[ \t]*\n") else { return [s] }
        var out: [String] = []
        var last = 0
        re.enumerateMatches(in: s, range: NSRange(location: 0, length: ns.length)) { m, _, _ in
            guard let r = m?.range else { return }
            out.append(ns.substring(with: NSRange(location: last, length: max(r.location - last, 0))))
            last = r.location + r.length
        }
        if last < ns.length {
            out.append(ns.substring(from: last))
        }
        return out
    }

    private static func parseSRT(_ s: String) -> [SubCue] {
        var out: [SubCue] = []
        for b in splitBlocks(s) {
            let ls = b.components(separatedBy: "\n")
            guard let i = ls.firstIndex(where: { $0.contains("-->") }) else { continue }
            let seg = ls[i].components(separatedBy: "-->")
            guard seg.count >= 2, let a = sec(seg[0]), let e = sec(seg[1]) else { continue }
            let txt = clean(ls[(i + 1)...].joined(separator: "\n"))
            if txt.isEmpty { continue }
            out.append(SubCue(start: a, end: max(e, a + 0.4), text: txt))
        }
        return out.sorted { $0.start < $1.start }
    }

    private static func parseASS(_ s: String) -> [SubCue] {
        var out: [SubCue] = []
        var fields: [String] = []
        for line in s.components(separatedBy: "\n") {
            let tr = line.trimmingCharacters(in: .whitespaces)
            let low = tr.lowercased()
            if low.hasPrefix("format:") {
                fields = tr.dropFirst(7).components(separatedBy: ",")
                    .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                continue
            }
            guard low.hasPrefix("dialogue:"), fields.count >= 4 else { continue }
            let body = String(tr.dropFirst(9))
            var parts = body.components(separatedBy: ",")
            if parts.count > fields.count {
                let head = Array(parts.prefix(fields.count - 1))
                let tail = parts[(fields.count - 1)...].joined(separator: ",")
                parts = head + [tail]
            }
            guard parts.count >= fields.count,
                  let si = fields.firstIndex(of: "start"),
                  let ei = fields.firstIndex(of: "end"),
                  let ti = fields.firstIndex(of: "text"),
                  si < parts.count, ei < parts.count, ti < parts.count,
                  let a = sec(parts[si]), let e = sec(parts[ei]) else { continue }
            let txt = clean(parts[ti])
            if txt.isEmpty { continue }
            out.append(SubCue(start: a, end: max(e, a + 0.4), text: txt))
        }
        return out.sorted { $0.start < $1.start }
    }
}

enum SubtitleCache {
    private static var dir: URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("subs", isDirectory: true)
        if !FileManager.default.fileExists(atPath: base.path) {
            try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        }
        return base
    }

    static func fileURL(_ vodId: String) -> URL {
        let safe = vodId.replacingOccurrences(of: "/", with: "_")
        return dir.appendingPathComponent("sub-" + safe + ".txt")
    }

    static func save(_ raw: String, vodId: String) {
        try? raw.write(to: fileURL(vodId), atomically: true, encoding: .utf8)
    }

    static func load(vodId: String) -> String? {
        try? String(contentsOf: fileURL(vodId), encoding: .utf8)
    }

    static func clear(vodId: String) {
        try? FileManager.default.removeItem(at: fileURL(vodId))
    }
}

enum SubTextColor: Int, CaseIterable {
    case white, yellow, mint, pink, orange

    var color: Color {
        switch self {
        case .white:  return Color.white
        case .yellow: return Color(red: 1.00, green: 0.90, blue: 0.32)
        case .mint:   return Color(red: 0.48, green: 0.95, blue: 0.80)
        case .pink:   return Color(red: 1.00, green: 0.64, blue: 0.78)
        case .orange: return Color(red: 1.00, green: 0.68, blue: 0.34)
        }
    }

    var name: String {
        switch self {
        case .white:  return "白"
        case .yellow: return "黄"
        case .mint:   return "青"
        case .pink:   return "粉"
        case .orange: return "橙"
        }
    }
}

struct SubtitleLayer: View {
    let cues: [SubCue]
    let time: Double
    let size: Double
    let colorIndex: Int
    let bgOn: Bool
    let bottom: Double

    private var textColor: Color {
        (SubTextColor(rawValue: colorIndex) ?? .white).color
    }

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                if let c = active {
                    Text(c.text)
                        .font(.system(size: max(size, 9), weight: .semibold))
                        .foregroundColor(textColor)
                        .multilineTextAlignment(.center)
                        .lineSpacing(2)
                        .shadow(color: .black.opacity(0.95), radius: 1.6, x: 0, y: 0.6)
                        .shadow(color: .black.opacity(0.80), radius: 3.0, x: 0, y: 0)
                        .padding(.horizontal, bgOn ? 8 : 2)
                        .padding(.vertical, bgOn ? 4 : 0)
                        .background {
                            if bgOn {
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(Color.black.opacity(0.62))
                            }
                        }
                        .frame(maxWidth: geo.size.width * 0.92)
                }
                Color.clear.frame(height: max(geo.size.height * bottom, 6))
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    private var active: SubCue? {
        guard !cues.isEmpty else { return nil }
        var lo = 0
        var hi = cues.count - 1
        while lo <= hi {
            let mid = (lo + hi) / 2
            let c = cues[mid]
            if time < c.start {
                hi = mid - 1
            } else if time > c.end {
                lo = mid + 1
            } else {
                return c
            }
        }
        return nil
    }
}

struct SubtitleSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("sub.on") private var on = true
    @AppStorage("sub.size") private var size: Double = 18
    @AppStorage("sub.color") private var colorIndex: Int = 0
    @AppStorage("sub.bg") private var bg: Bool = true
    @AppStorage("sub.pos") private var pos: Double = 0.09
    @AppStorage("sub.offset") private var offset: Double = 0

    let cueCount: Int
    var onText: (String) -> Void
    var onURL: (String) -> Void
    var onClear: () -> Void

    @State private var importing = false
    @State private var link = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("字幕")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(.white)
                    Spacer()
                    Button("完成") { dismiss() }
                        .font(.system(size: 14, weight: .medium))
                }

                Toggle("显示字幕", isOn: $on)
                    .tint(.blue)

                row("字号", String(format: "%.0f", size)) {
                    Slider(value: $size, in: 12...32, step: 1).tint(.blue)
                }

                colorRow

                Toggle("字幕底色", isOn: $bg)
                    .tint(.blue)

                row("离底距离", String(format: "%.0f%%", pos * 100)) {
                    Slider(value: $pos, in: 0.02...0.30, step: 0.01).tint(.blue)
                }

                row("时间校正", String(format: "%+.1f 秒", offset)) {
                    Slider(value: $offset, in: -5...5, step: 0.1).tint(.blue)
                }

                Divider().overlay(Color.white.opacity(0.12))

                loadSection
            }
            .padding(20)
        }
        .background(Color.black.ignoresSafeArea())
        .fileImporter(isPresented: $importing, allowedContentTypes: [.plainText, .data]) { result in
            handleImport(result)
        }
    }

    private var colorRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("字幕颜色")
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(.white.opacity(0.8))
            HStack(spacing: 12) {
                ForEach(SubTextColor.allCases, id: \.rawValue) { c in
                    Button {
                        colorIndex = c.rawValue
                    } label: {
                        Circle()
                            .fill(c.color)
                            .frame(width: 26, height: 26)
                            .overlay {
                                if colorIndex == c.rawValue {
                                    Circle().stroke(Color.white, lineWidth: 2)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var loadSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(cueCount > 0
                 ? "已载入 \(cueCount) 条字幕"
                 : "本片没有内嵌字幕，可以自己导入 srt / vtt / ass")
                .font(.system(size: 12))
                .foregroundColor(.white.opacity(0.6))

            Button {
                importing = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "doc.badge.plus")
                    Text("从「文件」选择字幕")
                }
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.12)))
            }
            .buttonStyle(.plain)

            HStack(spacing: 8) {
                TextField("或粘贴字幕文件链接", text: $link)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.system(size: 12))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.1)))
                Button("载入") {
                    let t = link
                    link = ""
                    onURL(t)
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.18)))
                .buttonStyle(.plain)
            }

            if cueCount > 0 {
                Button {
                    onClear()
                } label: {
                    Text("清除本片字幕")
                        .font(.system(size: 12))
                        .foregroundColor(.red.opacity(0.85))
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private func row<C: View>(_ title: String, _ value: String,
                              @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(.white.opacity(0.8))
                Spacer()
                Text(value)
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.55))
                    .monospacedDigit()
            }
            content()
        }
    }

    private func handleImport(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { return }
        let txt = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .utf16)
            ?? String(decoding: data, as: UTF8.self)
        if !txt.isEmpty { onText(txt) }
    }
}
// MARK: - 全屏选集面板

struct EpisodeListView: View {
    let flags: [String]
    let lineIndex: Int
    let episodes: [Episode]
    let currentTitle: String?
    var onLine: (Int) -> Void
    var onPick: (Episode) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var idx: Int = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("选集")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(.white)
                    Spacer()
                    Text("\(eps.count) 集")
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.45))
                    Button("完成") { dismiss() }
                        .font(.system(size: 14, weight: .medium))
                        .padding(.leading, 10)
                }

                if flags.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(flags.indices, id: \.self) { i in
                                Button {
                                    idx = i
                                    onLine(i)
                                } label: {
                                    Text(flags[i])
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundColor(lineIndex == i ? .black : .white)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(Capsule().fill(lineIndex == i
                                                                   ? Color.white
                                                                   : Color.white.opacity(0.14)))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                if eps.isEmpty {
                    Text("这一线路还没拿到剧集")
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.5))
                        .padding(.vertical, 30)
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4),
                              spacing: 8) {
                        ForEach(eps) { ep in
                            let active = ep.title == currentTitle
                            Button {
                                onPick(ep)
                                dismiss()
                            } label: {
                                Text(ep.title.count > 10 ? String(ep.title.prefix(8)) + "…" : ep.title)
                                    .font(.system(size: 12, weight: active ? .bold : .regular))
                                    .foregroundColor(active ? .black : .white)
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 36)
                                    .background(RoundedRectangle(cornerRadius: 7)
                                        .fill(active ? Color.white : Color.white.opacity(0.12)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(20)
        }
        .background(Color.black.ignoresSafeArea())
        .onAppear { idx = lineIndex }
    }

    private var eps: [Episode] { episodes }
}