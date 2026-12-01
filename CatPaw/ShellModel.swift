import SwiftUI

// MARK: - 状态

@MainActor
final class ShellModel: ObservableObject {
    private static let storeKey = "catpaw.endpoint"

    static let defaultEndpoint = "http://127.0.0.1:2333/website"

    @Published var endpoint: String
    @Published var showSettings = false
    @Published var reloadToken = UUID()

    init() {
        endpoint = UserDefaults.standard.string(forKey: Self.storeKey) ?? ""
    }

    /// 把用户输入的裸地址补全成可访问的 URL
    var url: URL? {
        var raw = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        if !raw.lowercased().hasPrefix("http://") && !raw.lowercased().hasPrefix("https://") {
            raw = "http://" + raw
        }
        guard var comps = URLComponents(string: raw) else { return nil }
        if comps.path.isEmpty || comps.path == "/" {
            comps.path = "/website"
        }
        return comps.url
    }

    func save(_ value: String) {
        var v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !v.isEmpty else { return }
        if !v.lowercased().hasPrefix("http://") && !v.lowercased().hasPrefix("https://") {
            v = "http://" + v
        }
        if var comps = URLComponents(string: v), comps.path.isEmpty || comps.path == "/" {
            comps.path = "/website"
            v = comps.string ?? v
        }
        endpoint = v
        UserDefaults.standard.set(v, forKey: Self.storeKey)
        reloadToken = UUID()
        showSettings = false
    }

    func forget() {
        endpoint = ""
        UserDefaults.standard.removeObject(forKey: Self.storeKey)
        showSettings = false
    }
}

// MARK: - 根视图

struct RootView: View {
    @EnvironmentObject private var model: ShellModel

    var body: some View {
        Group {
            if let url = model.url {
                WebShellView(url: url, reloadToken: model.reloadToken)
            } else {
                SetupView(initialText: "")
            }
        }
        .sheet(isPresented: $model.showSettings) {
            SetupView(initialText: model.endpoint, isSettings: true)
                .environmentObject(model)
        }
    }
}

// MARK: - 地址设置 / 首次引导

struct SetupView: View {
    @EnvironmentObject private var model: ShellModel
    @State private var text: String
    @State private var isSettings: Bool
    @FocusState private var focused: Bool

    init(initialText: String, isSettings: Bool = true) {
        _text = State(initialValue: initialText)
        _isSettings = State(initialValue: isSettings)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                VStack(alignment: .leading, spacing: 22) {
                    header

                    VStack(alignment: .leading, spacing: 10) {
                        Text("服务地址")
                            .font(.footnote)
                            .foregroundStyle(.white.opacity(0.55))

                        TextField("http://192.168.1.10:2333/website", text: $text)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                            .focused($focused)
                            .font(.system(.body, design: .monospaced))
                            .padding(14)
                            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                            .foregroundStyle(.white)
                            .submitLabel(.go)
                            .onSubmit { commit() }
                    }

                    Button(action: commit) {
                        Text(isSettings ? "保存并重新加载" : "开始使用")
                            .font(.system(size: 16, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 15)
                            .background(Color.white, in: RoundedRectangle(cornerRadius: 12))
                            .foregroundStyle(.black)
                    }
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                    .opacity(text.trimmingCharacters(in: .whitespaces).isEmpty ? 0.4 : 1)

                    if isSettings {
                        Button(role: .destructive) {
                            model.forget()
                        } label: {
                            Text("清除地址")
                                .font(.footnote)
                                .frame(maxWidth: .infinity)
                        }
                        .padding(.top, 4)
                    }

                    Spacer()

                    hint
                }
                .padding(24)
            }
            .navigationTitle(isSettings ? "设置" : "影库")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if isSettings {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button("关闭") { model.showSettings = false }
                    }
                }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("影库")
                .font(.system(size: 30, weight: .bold))
                .foregroundStyle(.white)
            Text("空壳客户端 · 片源由你自己的服务提供")
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.5))
        }
        .padding(.top, 8)
    }

    private var hint: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("先在电脑（或服务器）上启动配套服务", systemImage: "desktopcomputer")
            Label("手机与电脑连同一个 Wi-Fi，填电脑的局域网 IP", systemImage: "wifi")
            Label("地址形如 http://192.168.1.10:2333/website", systemImage: "link")
        }
        .font(.caption)
        .foregroundStyle(.white.opacity(0.45))
    }

    private func commit() {
        focused = false
        model.save(text)
    }
}
