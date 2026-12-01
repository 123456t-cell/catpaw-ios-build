import SwiftUI

struct RootView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Group {
            if model.connected {
                TabView {
                    HomeView()
                        .tabItem { Label("发现", systemImage: "sparkles.tv") }
                    SearchView()
                        .tabItem { Label("搜索", systemImage: "magnifyingglass") }
                    SettingsView()
                        .tabItem { Label("设置", systemImage: "gearshape") }
                }
            } else {
                SetupView()
            }
        }
        .preferredColorScheme(.dark)
    }
}

// MARK: - 首次配置

struct SetupView: View {
    @EnvironmentObject var model: AppModel
    @State private var addCMS = true
    @State private var cmsURL = ""
    @State private var cmsName = ""
    @State private var serverURL = ""
    @FocusState private var focused: Bool

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Spacer(minLength: 32)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("影库")
                            .font(.system(size: 34, weight: .heavy))
                            .foregroundColor(.white)
                        Text("填一个接口地址，直接开看")
                            .font(.system(size: 14))
                            .foregroundColor(.white.opacity(0.5))
                    }

                    Picker("模式", selection: $addCMS) {
                        Text("苹果CMS接口").tag(true)
                        Text("自建服务").tag(false)
                    }
                    .pickerStyle(.segmented)

                    if addCMS {
                        cmsForm
                    } else {
                        serverForm
                    }

                    if let err = model.errorText {
                        Text(err)
                            .font(.system(size: 12.5))
                            .foregroundColor(.red.opacity(0.85))
                            .lineSpacing(2)
                    }

                    Spacer()
                }
                .padding(.horizontal, 22)
            }
        }
        .tint(.white)
    }

    // MARK: 接口模式

    private var cmsForm: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("接口地址")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(.white.opacity(0.45))

            TextField("https://xxx.com/api.php/provide/vod/", text: $cmsURL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .focused($focused)
                .padding(.horizontal, 14)
                .padding(.vertical, 13)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.09)))
                .foregroundColor(.white)
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.12), lineWidth: 1))

            TextField("备注名（可留空）", text: $cmsName)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.06)))
                .foregroundColor(.white)

            Text("支持 MacCMS v10 的采集接口（返回 JSON，带 ac=list / ac=videolist）。填到 provide/vod 这一层就行。")
                .font(.system(size: 12))
                .foregroundColor(.white.opacity(0.45))
                .lineSpacing(2)

            Button {
                focused = false
                Task { _ = await model.addCMS(cmsURL, name: cmsName) }
            } label: {
                HStack {
                    if model.loading { ProgressView().tint(.white) }
                    Text(model.loading ? "连接中…" : "添加并进入")
                        .font(.system(size: 16, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.accentColor))
                .foregroundColor(.white)
            }
            .disabled(model.loading || cmsURL.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    // MARK: 服务端模式

    private var serverForm: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("服务地址")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(.white.opacity(0.45))

            TextField("192.168.0.105:2333", text: $serverURL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .focused($focused)
                .padding(.horizontal, 14)
                .padding(.vertical, 13)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.09)))
                .foregroundColor(.white)
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.12), lineWidth: 1))

            Text("需要一台常开的机器跑猫爪服务端，地址只填到端口，不用带 /config。")
                .font(.system(size: 12))
                .foregroundColor(.white.opacity(0.45))
                .lineSpacing(2)

            Button {
                focused = false
                Task { await model.connect(serverURL) }
            } label: {
                HStack {
                    if model.loading { ProgressView().tint(.white) }
                    Text(model.loading ? "连接中…" : "连接")
                        .font(.system(size: 16, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.14)))
                .foregroundColor(.white)
            }
            .disabled(model.loading)
        }
    }
}

// MARK: - 设置

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @State private var showAdd = false
    @State private var confirmDisconnect = false

    var body: some View {
        NavigationStack {
            List {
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

                Section("自建服务") {
                    HStack {
                        Text("状态")
                        Spacer()
                        Text(model.serverOnline ? "已连接" : "未连接")
                            .foregroundColor(model.serverOnline ? .green : .secondary)
                    }
                    HStack {
                        Text("地址")
                        Spacer()
                        Text(model.baseURL?.absoluteString ?? "-")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                    if !model.sites.isEmpty {
                        HStack {
                            Text("站点数")
                            Spacer()
                            Text("\(model.sites.count)").foregroundColor(.secondary)
                        }
                    }
                    Button("重新连接") { Task { await model.connect() } }
                    if model.serverOnline {
                        Button("断开连接", role: .destructive) { confirmDisconnect = true }
                    }
                }

                Section("说明") {
                    Text("苹果CMS接口是直连的，不需要任何服务器；填上地址马上就能看。")
                        .font(.system(size: 12.5))
                        .foregroundColor(.secondary)
                    Text("自建服务（猫爪源）需要一台常开的机器，适合网盘资源和私有源。")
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
            .confirmationDialog("断开当前服务？", isPresented: $confirmDisconnect, titleVisibility: .visible) {
                Button("断开", role: .destructive) { model.disconnectServer() }
                Button("取消", role: .cancel) {}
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
