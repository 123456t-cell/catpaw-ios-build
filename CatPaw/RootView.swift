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
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 18) {
                Spacer(minLength: 40)

                VStack(alignment: .leading, spacing: 8) {
                    Text("影库")
                        .font(.system(size: 34, weight: .heavy))
                        .foregroundColor(.white)
                    Text("填入服务地址，直接开看")
                        .font(.system(size: 14))
                        .foregroundColor(.white.opacity(0.5))
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text("服务地址")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.white.opacity(0.45))

                    TextField("192.168.0.105:2333", text: $text)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .focused($focused)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 13)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.09)))
                        .foregroundColor(.white)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(Color.white.opacity(0.12), lineWidth: 1)
                        )

                    Text("电脑上先跑起服务，手机和电脑连同一个 Wi-Fi。地址只填到端口，不用带 /config。")
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.45))
                        .lineSpacing(2)
                }

                Button {
                    focused = false
                    Task { await model.connect(text) }
                } label: {
                    HStack {
                        if model.loading { ProgressView().tint(.white) }
                        Text(model.loading ? "连接中…" : "连接")
                            .font(.system(size: 16, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.accentColor))
                    .foregroundColor(.white)
                }
                .disabled(model.loading)

                if let err = model.errorText {
                    Text(err)
                        .font(.system(size: 12.5))
                        .foregroundColor(.red.opacity(0.85))
                        .lineSpacing(2)
                }

                Spacer()
            }
            .padding(.horizontal, 24)
        }
        .onAppear {
            text = model.endpointText
        }
        .tint(.white)
    }
}

// MARK: - 设置

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @State private var editing = false
    @State private var text = ""
    @State private var confirmDisconnect = false

    var body: some View {
        NavigationStack {
            List {
                Section("服务") {
                    if editing {
                        HStack {
                            TextField("地址", text: $text)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .keyboardType(.URL)
                            Button("保存") {
                                editing = false
                                Task { await model.connect(text) }
                            }
                            .font(.system(size: 13, weight: .semibold))
                        }
                    } else {
                        HStack {
                            Text("地址")
                            Spacer()
                            Text(model.baseURL?.absoluteString ?? "-")
                                .font(.system(size: 12))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            text = model.baseURL?.absoluteString ?? ""
                            editing = true
                        }
                        HStack {
                            Text("站点数")
                            Spacer()
                            Text("\(model.sites.count)").foregroundColor(.secondary)
                        }
                    }
                }

                Section("操作") {
                    Button("重新连接") { Task { await model.connect() } }
                    Button("断开连接", role: .destructive) {
                        confirmDisconnect = true
                    }
                }

                Section("说明") {
                    Text("服务端是猫爪源，必须常驻在一台开着的机器上（电脑、NAS 或云主机）。填的是这台机器的地址，不是网页后台地址，也不需要带 /website。")
                        .font(.system(size: 12.5))
                        .foregroundColor(.secondary)
                    Text("夸克/UC 等网盘资源需要先在服务端的网页后台扫码登录，App 里才能看到你入库的剧。")
                        .font(.system(size: 12.5))
                        .foregroundColor(.secondary)
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .confirmationDialog("确定断开当前服务？", isPresented: $confirmDisconnect, titleVisibility: .visible) {
                Button("断开", role: .destructive) { model.disconnect() }
                Button("取消", role: .cancel) {}
            }
        }
        .tint(.white)
    }
}
