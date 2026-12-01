import SwiftUI

/// 海报卡片
struct PosterCard: View {
    let vod: Vod
    let image: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.white.opacity(0.08))
                if let url = image {
                    AsyncImage(url: url, transaction: Transaction(animation: .easeIn)) { phase in
                        switch phase {
                        case .success(let img):
                            img.resizable().aspectRatio(contentMode: .fill)
                        case .failure:
                            Image(systemName: "film")
                                .font(.system(size: 26))
                                .foregroundColor(.white.opacity(0.25))
                        default:
                            ProgressView().tint(.white.opacity(0.4))
                        }
                    }
                } else {
                    Image(systemName: "film")
                        .font(.system(size: 26))
                        .foregroundColor(.white.opacity(0.25))
                }
            }
            .aspectRatio(2.0/3.0, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(alignment: .bottomLeading) {
                if let remark = vod.vod_remarks, !remark.isEmpty {
                    Text(remark)
                        .font(.system(size: 10, weight: .medium))
                        .lineLimit(1)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.black.opacity(0.7))
                        .foregroundColor(.white)
                        .cornerRadius(4)
                        .padding(5)
                }
            }

            Text(vod.vod_name)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundColor(.white.opacity(0.92))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
    }
}

/// 空态 / 错误态
struct StateBlock: View {
    let icon: String
    let title: String
    var detail: String? = nil

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 34))
                .foregroundColor(.white.opacity(0.35))
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(.white.opacity(0.8))
            if let detail = detail, !detail.isEmpty {
                Text(detail)
                    .font(.system(size: 12.5))
                    .foregroundColor(.white.opacity(0.5))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// 分类胶囊
struct ChipButton: View {
    let title: String
    let active: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13.5, weight: active ? .semibold : .regular))
                .foregroundColor(active ? Color.white : Color.white.opacity(0.62))
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(
                    Capsule().fill(active ? Color.accentColor.opacity(0.85) : Color.white.opacity(0.09))
                )
        }
        .buttonStyle(.plain)
    }
}
