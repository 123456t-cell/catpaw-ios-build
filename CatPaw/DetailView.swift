import SwiftUI
import AVKit
import CoreImage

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
    @State private var tip: String?

    @State private var danmakus: [Danmaku] = []
    @State private var dmOn = true

    // 弹幕与画质入口
    @State private var showDmSettings = false
    @State private var showPicker = false
    @State private var showQuality = false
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
            setOrientation(landscape: fullscreen)
        }
        .task { await load() }
        .onDisappear {
            player?.pause()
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
        .onChange(of: hd) { _ in applyQuality() }
        .onChange(of: sharp) { _ in applyQuality() }
        .onChange(of: fps60) { _ in applyQuality() }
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

            if let p = player, !fullscreen {
                PlayerLayerView(player: p)
                if dmOn, !danmakus.isEmpty {
                    DanmakuLayer(player: p, comments: danmakus, enabled: dmOn,
                                 fontSize: CGFloat(dmSize), alpha: CGFloat(dmAlpha),
                                 speed: dmSpeed, area: CGFloat(dmArea),
                                 laneGap: CGFloat(dmGap), density: Int(dmDensity))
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
                pillBtn(qualityLabel, tinted: false, small: !full) { showQuality = true }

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
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(.white.opacity(0.95))
                            .frame(width: 44, height: 28)
                            .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(0.18)))
                            .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.white.opacity(0.32), lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                    .opacity(1)
                    Spacer()
                }
                .padding(.leading, 22)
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
        guard !locked else { resetTouch(); return }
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
        // 从观看记录进来时接着上次那一集、上次的进度播
        let last = WatchStore.all().first { $0.vodId == vod.id && $0.siteAPI == (site.api) }
        let resumeEp = last.flatMap { h in
            lines.flatMap { $0.episodes }.first { $0.title == h.episode }
        }
        if let ep = resumeEp {
            await start(at: ep, resume: last?.progress ?? 0)
        } else if let first = lines.first?.episodes.first {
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

    private func start(at ep: Episode, resume: Double = 0) async {
        guard let site = site else { return }
        if !site.isWencai, site.key.hasPrefix("cms_"), !Episode.isMediaURL(ep.raw) {
            tip = "这条线路给的是网页解析地址，不是视频直链，换上面标 m3u8 的线路试试"
            return
        }
        starting = true
        defer { starting = false }
        do {
            let flag = lineIndex < lines.count ? lines[lineIndex].flag : ""
            let url = try await model.playUrl(site: site, flag: flag, id: ep.raw)
            guard let link = URL(string: url) else { throw CatError.badURL }
            install(link: link, ep: ep, resume: resume)
        } catch {
            tip = error.localizedDescription
        }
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
        Task {
            let list = await DanmakuClient.autoLoad(title: title)
            danmakus = list
        }
    }

    private func toggleLock() {
        if locked {
            unlock()
        } else {
            ctrlTask?.cancel()
            showCtrl = false
            locked = true
        }
    }

    private func unlock() {
        locked = false
        showCtrl = true
        scheduleCtrlHide()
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
