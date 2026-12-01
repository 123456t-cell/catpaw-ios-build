import SwiftUI

struct HomeView: View {
    @EnvironmentObject var model: AppModel
    @State private var showSitePicker = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    header
                    categoryRow
                    grid
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 130)
            }
            .background(Color.black.ignoresSafeArea())
            .navigationTitle("影库")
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

// MARK: - 站点选择

struct SitePickerView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var keyword = ""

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
