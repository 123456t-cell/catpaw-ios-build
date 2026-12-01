import SwiftUI

struct SearchView: View {
    @EnvironmentObject var model: AppModel
    @State private var keyword = ""
    @State private var site: Site?
    @State private var results: [Vod] = []
    @State private var loading = false
    @State private var message: String?
    @State private var showPicker = false
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    searchBar
                    if loading {
                        ProgressView().tint(.white.opacity(0.5)).frame(maxWidth: .infinity).padding(.top, 40)
                    } else if let message = message {
                        StateBlock(icon: "magnifyingglass", title: "没找到", detail: message).frame(height: 240)
                    } else {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10),
                                            GridItem(.flexible(), spacing: 10),
                                            GridItem(.flexible(), spacing: 10)], spacing: 22) {
                            ForEach(results) { vod in
                                NavigationLink {
                                    DetailView(vod: vod, site: site ?? model.selectedSite)
                                        .environmentObject(model)
                                } label: {
                                    PosterCard(vod: vod, image: model.image(vod.vod_pic))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 130)
            }
            .background(Color.black.ignoresSafeArea())
            .navigationTitle("搜索")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showPicker = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "square.stack.3d.up")
                            Text((site ?? model.selectedSite)?.name ?? "站点").lineLimit(1)
                        }
                        .font(.system(size: 13))
                    }
                }
            }
            .sheet(isPresented: $showPicker) {
                SitePickerView().environmentObject(model)
            }
        }
        .tint(.white)
        .onAppear { if site == nil { site = model.selectedSite } }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundColor(.white.opacity(0.45))
            TextField("片名、演员", text: $keyword)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focused)
                .foregroundColor(.white)
                .submitLabel(.search)
                .onSubmit { Task { await run() } }
            if !keyword.isEmpty {
                Button {
                    keyword = ""
                    results = []
                    message = nil
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundColor(.white.opacity(0.4))
                }
            }
            Button("搜索") { Task { await run() } }
                .font(.system(size: 13, weight: .semibold))
                .disabled(keyword.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.1)))
        .padding(.top, 6)
    }

    private func run() async {
        let kw = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty else { return }
        guard let target = site ?? model.selectedSite else { return }
        focused = false
        loading = true
        message = nil
        results = []
        defer { loading = false }
        do {
            results = try await model.search(kw, site: target)
            if results.isEmpty { message = "「\(target.name)」里没有这部剧，换个站点再试" }
        } catch {
            message = error.localizedDescription
        }
    }
}
