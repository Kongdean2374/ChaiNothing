import SwiftUI

struct NothingPage<Content: View>: View {
    let title: String
    @Environment(\.dismiss) private var dismiss
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).font(.system(size: 17, weight: .medium))
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 17, weight: .light))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel(commerceText("關閉", "Close"))
            }.padding(.horizontal, 24).padding(.bottom, 8)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) { content() }
                    .frame(maxWidth: 540, alignment: .leading)
                    .padding(.horizontal, 26).padding(.bottom, 32)
                    .frame(maxWidth: .infinity)
            }.scrollIndicators(.hidden)
        }
        .background(Color.black.ignoresSafeArea())
        .foregroundStyle(.white).preferredColorScheme(.dark)
        .tint(.white).buttonStyle(.plain)
    }
}
struct NothingLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.caption).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
struct NothingRow<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        HStack(spacing: 12) { content() }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
    }
}
