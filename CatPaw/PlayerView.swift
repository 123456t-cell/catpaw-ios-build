import SwiftUI
import AVKit
import Combine

struct PlayerView: View {
    let item: PlayItem
    @Environment(\.dismiss) private var dismiss

    @State private var player: AVPlayer?
    @State private var failed = false
    @State private var message: String?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let player = player {
                PlayerLayerView(player: player)
                    .ignoresSafeArea()
            }

            VStack {
                HStack {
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
                    Spacer()
                    Text(item.title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.white.opacity(0.85))
                        .lineLimit(1)
                    Spacer()
                    Button {
                        UIApplication.shared.open(item.url)
                    } label: {
                        Image(systemName: "arrow.up.right.square")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 36, height: 36)
                            .background(Circle().fill(Color.black.opacity(0.5)))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)

                Spacer()

                if failed {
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
                    }
                    .padding(.bottom, 60)
                }
            }
        }
        .statusBarHidden(true)
        .onAppear { start() }
        .onDisappear { player?.pause() }
        .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemFailedToPlayToEndTime)) { note in
            let err = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            message = err?.localizedDescription ?? "播放中断"
            failed = true
        }
    }

    private func start() {
        failed = false
        message = nil
        let asset = AVURLAsset(url: item.url, options: [AVURLAssetOutOfBandMIMETypeKey: "video/mp4"])
        let avItem = AVPlayerItem(asset: asset)
        let p = AVPlayer(playerItem: avItem)
        p.automaticallyWaitsToMinimizeStalling = true
        player = p
        p.play()

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if avItem.status == .failed {
                failed = true
                message = avItem.error?.localizedDescription ?? "视频加载失败"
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
