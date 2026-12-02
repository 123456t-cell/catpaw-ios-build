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
    @State private var showClearHistory = false
    @State private var historyCount = 0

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
                    Button("恢复量子接口") { model.installBuiltins() }
                }

                Section("观看记录") {
                    HStack {
                        Text("记录条数")
                        Spacer()
                        Text("\(historyCount)").foregroundColor(.secondary)
                    }
                    Button(role: .destructive) {
                        showClearHistory = true
                    } label: {
                        Text("清空观看记录")
                    }
                }

                Section("说明") {
                    Text("全部走苹果CMS v10 采集接口直连，不需要任何服务器。默认内置「量子」，搜索和播放都可用。")
                        .font(.system(size: 12.5))
                        .foregroundColor(.secondary)
                    Text("想换源就自己添加接口地址，填到 provide/vod 这一层。")
                        .font(.system(size: 12.5))
                        .foregroundColor(.secondary)
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { historyCount = WatchStore.all().count }
            .alert("清空所有观看记录？", isPresented: $showClearHistory) {
                Button("取消", role: .cancel) {}
                Button("清空", role: .destructive) {
                    WatchStore.clear()
                    historyCount = 0
                }
            } message: {
                Text("清空后首页的「继续观看」也会一起消失，不可恢复。")
            }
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
