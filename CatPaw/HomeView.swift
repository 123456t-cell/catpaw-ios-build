import SwiftUI

struct HomeView: View {
    @EnvironmentObject var model: AppModel
    @State private var showSitePicker = false
    @State private var history: [HistoryEntry] = []

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    header
                    if !history.isEmpty { historyRow }
                    categoryRow
                    grid
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 130)
            }
            .background(Color.black.ignoresSafeArea())
            .onAppear { history = WatchStore.all() }
            .navigationTitle("小土豆")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showSitePicker = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "square.stack.3d.up")
                            Text(model.selectedSite?.name ?? "站点")
                                .lineLimit(1)
                        }
                        .font(.system(size: 13, weight: .medium))
                    }
                }
            }
            .sheet(isPresented: $showSitePicker) {
                SitePickerView()
                    .environmentObject(model)
            }
        }
        .tint(.white)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.selectedSite?.name ?? "未选择站点")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(.white)
                Text(model.currentCategory?.title ?? "全部")
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.45))
            }
            Spacer()
            if model.loading {
                ProgressView().tint(.white.opacity(0.6))
            }
        }
        .padding(.top, 6)
    }

    private var historyRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("继续观看")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.white)
                Spacer()
                NavigationLink {
                    HistoryView()
                        .environmentObject(model)
                } label: {
                    Text("全部")
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.55))
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(Array(history.prefix(12))) { h in
                        NavigationLink {
                            DetailView(vod: h.vod, site: h.site)
                                .environmentObject(model)
                        } label: {
                            historyCard(h)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.top, 2)
    }

    private func historyCard(_ h: HistoryEntry) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Color.clear
                .frame(width: 96, height: 132)
                .overlay {
                    ZStack {
                        Rectangle().fill(Color.white.opacity(0.08))
                        if let url = model.image(h.vodPic) {
                            AsyncImage(url: url) { phase in
                                if case .success(let img) = phase {
                                    img.resizable().scaledToFill()
                                } else {
                                    Color.clear
                                }
                            }
                        }
                    }
                    .clipped()
                }
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(alignment: .bottom) {
                    if h.percent > 0.01 {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Rectangle().fill(Color.white.opacity(0.25))
                                Rectangle().fill(Color.accentColor)
                                    .frame(width: geo.size.width * CGFloat(h.percent))
                            }
                        }
                        .frame(height: 2.5)
                        .padding(.horizontal, 1)
                        .padding(.bottom, 1)
                    }
                }

            Text(h.vodName)
                .font(.system(size: 11.5))
                .foregroundColor(.white.opacity(0.9))
                .lineLimit(2)
                .frame(width: 96, alignment: .leading)
                .frame(height: 30, alignment: .top)

            Text(h.episode)
                .font(.system(size: 10))
                .foregroundColor(.white.opacity(0.45))
                .lineLimit(1)
                .frame(width: 96, alignment: .leading)
        }
    }

    private var categoryRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(model.categories) { cat in
                    ChipButton(title: cat.title, active: model.currentCategory?.id == cat.id) {
                        Task { await model.loadCategory(cat) }
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    private var grid: some View {
        Group {
            if model.items.isEmpty {
                if model.loading {
                    ProgressView().tint(.white.opacity(0.5))
                        .frame(maxWidth: .infinity)
                        .padding(.top, 60)
                } else {
                    StateBlock(icon: "film.stack", title: "暂无内容", detail: model.errorText)
                        .frame(height: 260)
                }
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10),
                                    GridItem(.flexible(), spacing: 10),
                                    GridItem(.flexible(), spacing: 10)],
                          spacing: 22) {
                    ForEach(model.items) { vod in
                        NavigationLink {
                            DetailView(vod: vod, site: model.selectedSite)
                                .environmentObject(model)
                        } label: {
                            PosterCard(vod: vod, image: model.image(vod.vod_pic))
                        }
                        .buttonStyle(.plain)
                        .onAppear {
                            if vod.id == model.items.last?.id {
                                Task { await model.loadMore() }
                            }
                        }
                    }
                }
                if model.loadingMore {
                    ProgressView().tint(.white.opacity(0.5)).padding(.top, 8)
                }
            }
        }
    }
}

// MARK: - 观看记录

struct HistoryView: View {
    @EnvironmentObject var model: AppModel
    @State private var list: [HistoryEntry] = []
    @State private var showClear = false

    var body: some View {
        List {
            ForEach(list) { h in
                NavigationLink {
                    DetailView(vod: h.vod, site: h.site)
                        .environmentObject(model)
                } label: {
                    HStack(spacing: 10) {
                        Color.clear
                            .frame(width: 44, height: 60)
                            .overlay {
                                ZStack {
                                    Rectangle().fill(Color.white.opacity(0.08))
                                    if let url = model.image(h.vodPic) {
                                        AsyncImage(url: url) { phase in
                                            if case .success(let img) = phase {
                                                img.resizable().scaledToFill()
                                            } else {
                                                Color.clear
                                            }
                                        }
                                    }
                                }
                                .clipped()
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                        VStack(alignment: .leading, spacing: 3) {
                            Text(h.vodName)
                                .font(.system(size: 14, weight: .medium))
                                .lineLimit(1)
                            Text(h.episode)
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                            Text(sub(h))
                                .font(.system(size: 10.5))
                                .foregroundColor(.secondary.opacity(0.8))
                        }
                        Spacer()
                    }
                }
            }
            .onDelete { idx in
                for i in idx { WatchStore.remove(list[i].id) }
                list = WatchStore.all()
            }
        }
        .listStyle(.plain)
        .navigationTitle("观看记录")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !list.isEmpty {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("清空") { showClear = true }
                }
            }
        }
        .alert("清空所有观看记录？", isPresented: $showClear) {
            Button("取消", role: .cancel) {}
            Button("清空", role: .destructive) {
                WatchStore.clear()
                list = []
            }
        }
        .onAppear { list = WatchStore.all() }
    }

    private func sub(_ h: HistoryEntry) -> String {
        guard h.duration > 0 else { return h.episode }
        return "\(fmt(h.progress)) / \(fmt(h.duration))"
    }

    private func fmt(_ s: Double) -> String {
        guard s.isFinite, s > 0 else { return "0:00" }
        let t = Int(s)
        let h = t / 3600, m = (t % 3600) / 60, sec = t % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, sec) }
        return String(format: "%d:%02d", m, sec)
    }
}

// MARK: - 站点选择

struct SitePickerView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var keyword = ""
    var onPick: ((Site) -> Void)? = nil

    private var filtered: [Site] {
        guard !keyword.isEmpty else { return model.sites }
        return model.sites.filter { $0.name.localizedCaseInsensitiveContains(keyword) || $0.key.localizedCaseInsensitiveContains(keyword) }
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(filtered) { site in
                    Button {
                        dismiss()
                        onPick?(site)
                        Task { await model.select(site: site) }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(site.name)
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundColor(.primary)
                                Text(site.key)
                                    .font(.system(size: 11))
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            if model.selectedSite?.key == site.key {
                                Image(systemName: "checkmark")
                                    .foregroundColor(.accentColor)
                            }
                        }
                    }
                }
            }
            .listStyle(.plain)
            .searchable(text: $keyword, prompt: "搜索站点")
            .navigationTitle("选择站点 \(model.sites.count)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}
