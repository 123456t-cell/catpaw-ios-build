import SwiftUI

struct RootView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        TabView {
            HomeView()
                .tabItem { Label("发现", systemImage: "sparkles.tv") }
            SearchView()
                .tabItem { Label("搜索", systemImage: "magnifyingglass") }
            SettingsView()
                .tabItem { Label("设置", systemImage: "gearshape") }
        }
        .preferredColorScheme(.dark)
        .task { await model.bootstrap() }
    }
}

// MARK: - 设置

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @State private var showAdd = false

    var body: some View {
        NavigationStack {
            List {
                Section("当前接口") {
                    HStack {
                        Text("使用中")
                        Spacer()
                        Text(model.selectedSite?.name ?? "未选择")
                            .foregroundColor(.secondary)
                    }
                    HStack {
                        Text("站点数")
                        Spacer()
                        Text("\(model.localSites.count)").foregroundColor(.secondary)
                    }
                }

                Section("我的接口") {
                    if model.localSites.isEmpty {
                        Text("还没有接口")
                            .font(.system(size: 13))
                            .foregroundColor(.secondary)
                    }
                    ForEach(model.localSites) { site in
                        Button {
                            Task { await model.select(site: site) }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(site.name)
                                        .font(.system(size: 14, weight: .medium))
                                        .foregroundColor(.primary)
                                    Text(site.api)
                                        .font(.system(size: 10))
                                        .foregroundColor(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                if model.selectedSite?.api == site.api {
                                    Image(systemName: "checkmark").foregroundColor(.accentColor)
                                }
                            }
                        }
                    }
                    .onDelete { index in
                        for i in index { model.removeCMS(model.localSites[i]) }
                    }
                    Button("添加接口") { showAdd = true }
                    Button("恢复推荐接口（9个实测可用）") { model.installBuiltins() }
                }

                Section("说明") {
                    Text("全部走苹果CMS v10 采集接口直连，不需要任何服务器。播放地址由片源本身提供，不需要二次解析。")
                        .font(.system(size: 12.5))
                        .foregroundColor(.secondary)
                    Text("搜索若提示 Cloudflare 防护，改用分类浏览，或切换到「非凡 / 百度 / 魔都 / 红牛」这几个能搜的源。")
                        .font(.system(size: 12.5))
                        .foregroundColor(.secondary)
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showAdd) {
                AddCMSView()
                    .environmentObject(model)
            }
        }
        .tint(.white)
    }
}

// MARK: - 添加接口

struct AddCMSView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var url = ""
    @State private var name = ""
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section("接口地址") {
                    TextField("https://xxx.com/api.php/provide/vod/", text: $url)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .focused($focused)
                }
                Section("备注") {
                    TextField("可留空，默认用域名", text: $name)
                        .autocorrectionDisabled()
                }
                if let err = model.errorText {
                    Section {
                        Text(err).font(.system(size: 12.5)).foregroundColor(.red)
                    }
                }
            }
            .navigationTitle("添加接口")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("添加") {
                        focused = false
                        Task {
                            let ok = await model.addCMS(url, name: name)
                            if ok { dismiss() }
                        }
                    }
                    .disabled(model.loading || url.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .tint(.white)
    }
}
