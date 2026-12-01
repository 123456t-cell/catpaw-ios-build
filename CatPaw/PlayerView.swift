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

    private let ticker = Timer.publish(every: 0.4, on: .main, in: .common).autoconnect()
    private let swipeSpan: Double = 150   // 划满整屏 = 150 秒

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let player = player {
                PlayerLayerView(player: player)
                    .ignoresSafeArea()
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
                            if dragging {
                                seek(to: current + dragSeconds)
                            }
                            dragging = false
                            dragSeconds = 0
                        }
                )

            // 拖动预览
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
        .onAppear { start() }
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
    }

    // MARK: - 控件

    private var topBar: some View {
        HStack(spacing: 12) {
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
                rotate(toLandscape: !landscape)
            } label: {
                Image(systemName: landscape ? "rectangle.portrait.rotate" : "rectangle.landscape.rotate")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Color.black.opacity(0.5)))
            }
        }
        .padding(.horizontal, 16)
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
                Button {
                    togglePlay()
                } label: {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(width: 36, height: 36)
                }
                Text(fmt(current) + " / " + fmt(duration))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.white.opacity(0.75))
                Spacer()
                Text("左右滑动调进度")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.35))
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
