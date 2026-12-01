import SwiftUI

struct DetailView: View {
    let vod: Vod
    let site: Site?
    @EnvironmentObject var model: AppModel

    @State private var full: Vod?
    @State private var lines: [(flag: String, episodes: [Episode])] = []
    @State private var lineIndex = 0
    @State private var loading = true
    @State private var errorText: String?
    @State private var playItem: PlayItem?
    @State private var resolvingEp: String?
    @State private var resolveError: String?

    private var display: Vod { full ?? vod }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                hero
                metaRow
                episodeSection
                if let intro = display.vod_content, !intro.isEmpty {
                    Text(intro)
                        .font(.system(size: 13.5))
                        .foregroundColor(.white.opacity(0.72))
                        .lineSpacing(4)
                        .padding(.horizontal, 16)
                }
            }
            .padding(.bottom, 120)
        }
        .background(Color.black.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(item: $playItem) { item in
            PlayerView(item: item)
        }
        .alert("播放失败", isPresented: .init(get: { resolveError != nil }, set: { if !$0 { resolveError = nil } })) {
            Button("好", role: .cancel) { resolveError = nil }
        } message: {
            Text(resolveError ?? "")
        }
        .task { await load() }
    }

    // MARK: - 头部

    private var hero: some View {
        ZStack(alignment: .bottomLeading) {
            Color.black
            if let url = model.image(display.vod_pic) {
                AsyncImage(url: url) { phase in
                    if case .success(let img) = phase {
                        img.resizable().aspectRatio(contentMode: .fill)
                    } else {
                        Color.white.opacity(0.05)
                    }
                }
                .frame(height: 420)
                .clipped()
                .blur(radius: 14, opaque: true)
                .overlay(Color.black.opacity(0.35))
            }
            LinearGradient(colors: [.clear, .black.opacity(0.9), .black],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: 420)

            HStack(alignment: .bottom, spacing: 12) {
                if let url = model.image(display.vod_pic) {
                    AsyncImage(url: url) { phase in
                        if case .success(let img) = phase {
                            img.resizable().aspectRatio(contentMode: .fill)
                        } else {
                            RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.1))
                        }
                    }
                    .frame(width: 96, height: 140)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(display.vod_name)
                        .font(.system(size: 19, weight: .bold))
                        .foregroundColor(.white)
                        .lineLimit(2)
                    if let remark = display.vod_remarks, !remark.isEmpty {
                        Text(remark)
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.6))
                    }
                    if loading { ProgressView().tint(.white.opacity(0.5)) }
                }
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
        }
        .frame(height: 420)
    }

    private var metaRow: some View {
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

    private var metaChips: [String] {
        var out: [String] = []
        if let y = display.vod_year, !y.isEmpty { out.append(y) }
        if let a = display.vod_area, !a.isEmpty { out.append(a) }
        if let d = display.vod_director, !d.isEmpty { out.append("导演 " + d) }
        if let ac = display.vod_actor, !ac.isEmpty { out.append("主演 " + String(ac.prefix(30))) }
        return out
    }

    // MARK: - 集数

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
                                lineIndex = i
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
                        Button {
                            Task { await play(ep: ep) }
                        } label: {
                            Text(ep.title.count > 14 ? String(ep.title.prefix(12)) + "…" : ep.title)
                                .font(.system(size: 12))
                                .lineLimit(1)
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .frame(height: 36)
                                .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(0.11)))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
                .opacity(resolvingEp == nil ? 1 : 0.6)
            }
        }
    }

    // MARK: - 加载与播放

    private func load() async {
        guard let site = site else { loading = false; return }
        do {
            let detail = try await model.detail(vod: vod, site: site)
            full = detail
            lines = Episode.parse(detail)
            if lines.isEmpty { errorText = "该资源没有剧集信息" }
        } catch {
            errorText = error.localizedDescription
        }
        loading = false
    }

    private func play(ep: Episode) async {
        guard let site = site else { return }
        // 苹果CMS 源里有些线路给的是网页解析页，播放器打不开
        if site.key.hasPrefix("cms_"), !Episode.isMediaURL(ep.raw) {
            resolveError = "这条线路给的是网页解析地址，不是视频直链，换上面标 m3u8 的线路试试"
            return
        }
        resolvingEp = ep.title
        defer { resolvingEp = nil }
        do {
            let flag = lineIndex < lines.count ? lines[lineIndex].flag : ""
            let url = try await model.playUrl(site: site, flag: flag, id: ep.raw)
            guard let link = URL(string: url) else { throw CatError.badURL }
            playItem = PlayItem(url: link,
                                title: "\(display.vod_name) · \(ep.title)",
                                vodId: display.id,
                                vodName: display.vod_name,
                                vodPic: display.vod_pic,
                                siteAPI: site.api,
                                siteName: site.name,
                                episode: ep.title)
        } catch {
            resolveError = error.localizedDescription
        }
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
}
