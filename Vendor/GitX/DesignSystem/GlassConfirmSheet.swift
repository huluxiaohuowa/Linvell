import SwiftUI

struct GlassConfirmDialogData: Identifiable {
    let id = UUID()
    let title: String
    let subtitle: String
    let message: String
    let confirmTitle: String
    var cancelTitle: String? = nil
    var symbol: String = "exclamationmark.triangle.fill"
    var accentIndex: Int = 0
    var isDestructive: Bool = true
    let onConfirm: () -> Void
}

struct GlassConfirmSheet: View {
    let data: GlassConfirmDialogData
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.appLanguage) private var lang

    var body: some View {
        GlassSheetContainer(accentIndex: data.accentIndex) {
            HStack(spacing: 12) {
                GlassSheetBadgeIcon(
                    symbol: data.symbol,
                    accentIndex: data.accentIndex
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(data.title)
                        .font(.system(size: 15.5, weight: .bold, design: .rounded))
                        .lineLimit(2)
                    Text(data.subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
            }
        } content: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: data.isDestructive ? "exclamationmark.circle.fill" : "info.circle.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(data.isDestructive ? Color(hex: 0xEF4444) : GitXTheme.accentColor(for: data.accentIndex))
                    .padding(.top, 1)

                Text(data.message)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.primary.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 0)
            }
            .glassCard(cornerRadius: 14, padding: 14)
        } footer: {
            HStack(spacing: 10) {
                Spacer()
                Button(data.cancelTitle ?? lang.t("取消", "Cancel")) {
                    dismiss()
                }
                .buttonStyle(GlassSecondaryButtonStyle(size: .regular))
                .keyboardShortcut(.cancelAction)

                if data.isDestructive {
                    Button(data.confirmTitle) {
                        let action = data.onConfirm
                        dismiss()
                        action()
                    }
                    .buttonStyle(GlassDestructiveButtonStyle(filled: true, size: .regular))
                    .keyboardShortcut(.defaultAction)
                } else {
                    Button(data.confirmTitle) {
                        let action = data.onConfirm
                        dismiss()
                        action()
                    }
                    .buttonStyle(GlassPrimaryButtonStyle(accentIndex: data.accentIndex, size: .regular))
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        .frame(width: 440)
    }
}
