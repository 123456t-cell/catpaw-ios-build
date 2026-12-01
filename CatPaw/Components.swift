import SwiftUI

/// 海报卡片
struct PosterCard: View {
    let vod: Vod
    let image: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // 尺寸由 Color.clear 决定，图片放进 overlay：fill 溢出的部分不会撑破单元格
            Color.clear
                .aspectRatio(2.0 / 3.0, contentMode: .fit)
                .overlay { cover }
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
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.07), lineWidth: 0.5)
                }

            Text(vod.vod_name)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundColor(.white.opacity(0.92))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, minHeight: 34, maxHeight: 34, alignment: .topLeading)
        }
        .contentShape(Rectangle())
    }

    private var cover: some View {
        ZStack {
            Rectangle().fill(Color.white.opacity(0.08))
            if let url = image {
                AsyncImage(url: url, transaction: Transaction(animation: .easeIn)) { phase in
                    switch phase {
                    case .success(let img):
                        img.resizable().scaledToFill()
                    case .failure:
                        placeholder
                    default:
                        ProgressView().tint(.white.opacity(0.4))
                    }
                }
            } else {
                placeholder
            }
        }
        .clipped()
    }

    private var placeholder: some View {
        Image(systemName: "film")
            .font(.system(size: 26))
            .foregroundColor(.white.opacity(0.25))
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
