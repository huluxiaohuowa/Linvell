import SwiftUI

struct ImageDiffView: View {
    let source: ImageDiffSource
    let compareMode: ImageDiffCompareMode
    var onPayloadLoaded: ((ImageDiffPayload?) -> Void)? = nil

    @State private var payload: ImageDiffPayload? = nil
    @State private var isLoading: Bool = true
    @State private var forceLoadToken: Int = 0
    @State private var showCheckerboard: Bool = true
    @State private var zoomScale: CGFloat = 1.0
    @State private var swipePosition: CGFloat = 0.5
    @State private var onionOpacity: Double = 0.5

    @Environment(\.colorScheme) private var scheme
    @Environment(\.appLanguage) private var lang

    private var taskID: String {
        "\(source.hashValue)-\(forceLoadToken)"
    }

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if isLoading {
                    ProgressView(lang.t("加载图片预览...", "Loading image preview..."))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let payload {
                    if payload.isTooLarge, !payload.hasAnyImage {
                        tooLargeView(bytes: payload.largestTooLargeBytes ?? 0)
                    } else if let oldSide = payload.old.loadedSide, let newSide = payload.new.loadedSide {
                        dualImageView(old: oldSide, new: newSide)
                    } else if let newSide = payload.new.loadedSide {
                        singleImageView(
                            side: newSide,
                            badgeText: lang.t("新增图片", "Added Image"),
                            badgeTint: Color(hex: 0x10B981)
                        )
                    } else if let oldSide = payload.old.loadedSide {
                        singleImageView(
                            side: oldSide,
                            badgeText: lang.t("已删除图片", "Deleted Image"),
                            badgeTint: Color(hex: 0xEF4444)
                        )
                    } else if payload.isTooLarge {
                        tooLargeView(bytes: payload.largestTooLargeBytes ?? 0)
                    } else {
                        unsupportedOrEmptyView(payload: payload)
                    }
                } else {
                    unsupportedOrEmptyView(payload: nil)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if let payload, payload.hasAnyImage {
                GlassHairlineDivider()
                bottomToolbar(payload: payload)
            }
        }
        .task(id: taskID) {
            let force = forceLoadToken > 0
            isLoading = true
            payload = nil
            onPayloadLoaded?(nil)
            let loaded = await ImageDiffService.loadDiff(source: source, forceLoad: force)
            guard !Task.isCancelled else { return }
            payload = loaded
            isLoading = false
            onPayloadLoaded?(loaded)
        }
        .onChange(of: source) { _, _ in
            zoomScale = 1.0
            swipePosition = 0.5
            onionOpacity = 0.5
            forceLoadToken = 0
        }
    }

    // MARK: - States

    private func tooLargeView(bytes: Int64) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "photo.badge.exclamationmark")
                .font(.system(size: 32))
                .foregroundStyle(Color(hex: 0xF59E0B))
            Text(lang.t("图片体积较大（\(ImageDiffService.formatByteSize(bytes))）", "Large image (\(ImageDiffService.formatByteSize(bytes)))"))
                .font(.system(size: 13.5, weight: .semibold))
            Text(lang.t("为保持低内存占用，默认跳过超过 20 MB 的图片自动解码。", "Images larger than 20 MB are skipped automatically to keep memory usage low."))
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            Button(lang.t("仍要加载预览", "Load Preview Anyway")) {
                forceLoadToken += 1
            }
            .buttonStyle(GlassSecondaryButtonStyle(tint: Color(hex: 0x3B82F6), size: .medium))
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func unsupportedOrEmptyView(payload: ImageDiffPayload?) -> some View {
        let sizeBytes: Int64? = {
            if case let .unsupported(b) = payload?.new { return b }
            if case let .unsupported(b) = payload?.old { return b }
            return nil
        }()
        return VStack(spacing: 8) {
            Image(systemName: "photo")
                .font(.system(size: 30))
                .foregroundStyle(.tertiary)
            Text(lang.t("暂不支持预览此图片格式", "Unable to preview this image format"))
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.secondary)
            if let sizeBytes {
                Text(ImageDiffService.formatByteSize(sizeBytes))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func singleImageView(
        side: LoadedImageSide,
        badgeText: String,
        badgeTint: Color
    ) -> some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                StatusBadgePill(text: badgeText, tint: badgeTint, filled: true)
                Text(side.dimensionText)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                Text("·")
                    .foregroundStyle(.tertiary)
                Text(ImageDiffService.formatByteSize(side.byteSize))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)

            imageCanvas { availableSize in
                Image(nsImage: side.image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(
                        width: zoomScale == 1.0 ? nil : minScaledWidth(for: side, fitIn: availableSize) * zoomScale,
                        height: zoomScale == 1.0 ? nil : minScaledHeight(for: side, fitIn: availableSize) * zoomScale
                    )
                    .frame(
                        maxWidth: zoomScale == 1.0 ? max(80, availableSize.width - 32) : nil,
                        maxHeight: zoomScale == 1.0 ? max(80, availableSize.height - 32) : nil
                    )
                    .shadow(color: .black.opacity(scheme == .dark ? 0.38 : 0.14), radius: 10, x: 0, y: 3)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
    }

    @ViewBuilder
    private func dualImageView(old: LoadedImageSide, new: LoadedImageSide) -> some View {
        switch compareMode {
        case .sideBySide:
            sideBySideComparison(old: old, new: new)
        case .swipe:
            swipeComparison(old: old, new: new)
        case .onionSkin:
            onionSkinComparison(old: old, new: new)
        }
    }

    private func sideBySideComparison(old: LoadedImageSide, new: LoadedImageSide) -> some View {
        HStack(spacing: 12) {
            imageCard(
                side: old,
                title: lang.t("旧版本 (Before)", "Before"),
                tint: Color(hex: 0xEF4444),
                deltaText: nil
            )
            imageCard(
                side: new,
                title: lang.t("新版本 (After)", "After"),
                tint: Color(hex: 0x10B981),
                deltaText: byteDeltaBadge(old: old.byteSize, new: new.byteSize)
            )
        }
        .padding(14)
    }

    private func imageCard(
        side: LoadedImageSide,
        title: String,
        tint: Color,
        deltaText: (text: String, isSmaller: Bool)?
    ) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Circle()
                    .fill(tint)
                    .frame(width: 7, height: 7)
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                Spacer()
                if let deltaText {
                    Text(deltaText.text)
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(deltaText.isSmaller ? Color(hex: 0x10B981) : Color(hex: 0xF59E0B))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(
                            (deltaText.isSmaller ? Color(hex: 0x10B981) : Color(hex: 0xF59E0B)).opacity(0.14),
                            in: Capsule()
                        )
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)

            GlassHairlineDivider()

            imageCanvas { availableSize in
                Image(nsImage: side.image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(
                        width: zoomScale == 1.0 ? nil : minScaledWidth(for: side, fitIn: availableSize) * zoomScale,
                        height: zoomScale == 1.0 ? nil : minScaledHeight(for: side, fitIn: availableSize) * zoomScale
                    )
                    .frame(
                        maxWidth: zoomScale == 1.0 ? max(60, availableSize.width - 24) : nil,
                        maxHeight: zoomScale == 1.0 ? max(60, availableSize.height - 24) : nil
                    )
                    .shadow(color: .black.opacity(scheme == .dark ? 0.32 : 0.12), radius: 6, x: 0, y: 2)
            }

            GlassHairlineDivider()

            HStack(spacing: 8) {
                Text(side.dimensionText)
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(ImageDiffService.formatByteSize(side.byteSize))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .background(GitXTheme.subtleFill(scheme: scheme).opacity(0.45), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(GitXTheme.cardBorder(scheme: scheme), lineWidth: 1)
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func swipeComparison(old: LoadedImageSide, new: LoadedImageSide) -> some View {
        VStack(spacing: 8) {
            overlayComparisonHeader(old: old, new: new)

            GeometryReader { geo in
                let canvasW = max(80, geo.size.width)
                let canvasH = max(80, geo.size.height)
                let dividerX = canvasW * swipePosition

                ZStack {
                    if showCheckerboard {
                        ImageCheckerboardBackground(isDark: scheme == .dark)
                    } else {
                        GitXTheme.subtleFill(scheme: scheme).opacity(0.5)
                    }

                    // Bottom: New image
                    Image(nsImage: new.image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: max(60, canvasW - 36), maxHeight: max(60, canvasH - 36))
                        .scaleEffect(zoomScale)

                    // Top: Old image clipped to left of divider
                    Image(nsImage: old.image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: max(60, canvasW - 36), maxHeight: max(60, canvasH - 36))
                        .scaleEffect(zoomScale)
                        .mask(alignment: .leading) {
                            Rectangle()
                                .frame(width: max(0, dividerX), height: canvasH)
                        }

                    // Corner labels
                    VStack {
                        HStack {
                            cornerPill(lang.t("旧版本", "Before"), tint: Color(hex: 0xEF4444))
                            Spacer()
                            cornerPill(lang.t("新版本", "After"), tint: Color(hex: 0x10B981))
                        }
                        Spacer()
                    }
                    .padding(12)
                    .allowsHitTesting(false)

                    // Swipe handle
                    Rectangle()
                        .fill(Color.white)
                        .frame(width: 2, height: canvasH)
                        .shadow(color: .black.opacity(0.45), radius: 3)
                        .position(x: dividerX, y: canvasH / 2)

                    Circle()
                        .fill(Color.white)
                        .frame(width: 28, height: 28)
                        .shadow(color: .black.opacity(0.28), radius: 5, x: 0, y: 2)
                        .overlay {
                            Image(systemName: "arrow.left.and.right")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(Color.black.opacity(0.72))
                        }
                        .position(x: dividerX, y: canvasH / 2)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            swipePosition = min(1, max(0, value.location.x / canvasW))
                        }
                )
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(GitXTheme.cardBorder(scheme: scheme), lineWidth: 1)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 10)
        }
        .padding(.top, 10)
    }

    private func onionSkinComparison(old: LoadedImageSide, new: LoadedImageSide) -> some View {
        VStack(spacing: 8) {
            overlayComparisonHeader(old: old, new: new)

            GeometryReader { geo in
                let canvasW = max(80, geo.size.width)
                let canvasH = max(80, geo.size.height)

                ZStack {
                    if showCheckerboard {
                        ImageCheckerboardBackground(isDark: scheme == .dark)
                    } else {
                        GitXTheme.subtleFill(scheme: scheme).opacity(0.5)
                    }

                    Image(nsImage: old.image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: max(60, canvasW - 36), maxHeight: max(60, canvasH - 36))
                        .scaleEffect(zoomScale)

                    Image(nsImage: new.image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: max(60, canvasW - 36), maxHeight: max(60, canvasH - 36))
                        .scaleEffect(zoomScale)
                        .opacity(onionOpacity)
                }
                .frame(width: canvasW, height: canvasH)
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(GitXTheme.cardBorder(scheme: scheme), lineWidth: 1)
            }
            .padding(.horizontal, 14)

            HStack(spacing: 10) {
                Button(lang.t("旧图 0%", "Before 0%")) {
                    onionOpacity = 0
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: onionOpacity < 0.05 ? .bold : .medium))
                .foregroundStyle(onionOpacity < 0.05 ? Color(hex: 0xEF4444) : .secondary)

                Slider(value: $onionOpacity, in: 0...1)
                    .controlSize(.small)
                    .frame(maxWidth: 280)

                Button(lang.t("新图 100%", "After 100%")) {
                    onionOpacity = 1
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: onionOpacity > 0.95 ? .bold : .medium))
                .foregroundStyle(onionOpacity > 0.95 ? Color(hex: 0x10B981) : .secondary)

                Text("\(Int(round(onionOpacity * 100)))%")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(width: 38, alignment: .trailing)

                Button("50%") {
                    onionOpacity = 0.5
                }
                .buttonStyle(GlassSecondaryButtonStyle(size: .compact))
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
        .padding(.top, 10)
    }

    private func overlayComparisonHeader(old: LoadedImageSide, new: LoadedImageSide) -> some View {
        HStack(spacing: 10) {
            Text("\(lang.t("旧", "Old")): \(old.dimensionText) · \(ImageDiffService.formatByteSize(old.byteSize))")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
            Image(systemName: "arrow.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.tertiary)
            Text("\(lang.t("新", "New")): \(new.dimensionText) · \(ImageDiffService.formatByteSize(new.byteSize))")
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(.primary)
            if let delta = byteDeltaBadge(old: old.byteSize, new: new.byteSize) {
                Text(delta.text)
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(delta.isSmaller ? Color(hex: 0x10B981) : Color(hex: 0xF59E0B))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(
                        (delta.isSmaller ? Color(hex: 0x10B981) : Color(hex: 0xF59E0B)).opacity(0.14),
                        in: Capsule()
                    )
            }
            Spacer()
        }
        .padding(.horizontal, 16)
    }

    // MARK: - Bottom Toolbar

    private func bottomToolbar(payload: ImageDiffPayload) -> some View {
        HStack(spacing: 10) {
            Toggle(isOn: $showCheckerboard) {
                HStack(spacing: 4) {
                    Image(systemName: "checkerboard.rectangle")
                        .font(.system(size: 11))
                    Text(lang.t("棋盘底纹", "Checkerboard"))
                        .font(.system(size: 11.5))
                }
            }
            .toggleStyle(.button)
            .controlSize(.small)

            Spacer()

            HStack(spacing: 4) {
                GlassCircleIconButton(
                    symbol: "minus.magnifyingglass",
                    size: 24,
                    iconSize: 10.5,
                    help: lang.t("缩小", "Zoom Out")
                ) {
                    zoomScale = max(0.5, zoomScale - 0.25)
                }

                Text("\(Int(round(zoomScale * 100)))%")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .center)

                GlassCircleIconButton(
                    symbol: "plus.magnifyingglass",
                    size: 24,
                    iconSize: 10.5,
                    help: lang.t("放大", "Zoom In")
                ) {
                    zoomScale = min(4.0, zoomScale + 0.25)
                }

                Button(lang.t("适应窗口", "Fit")) {
                    zoomScale = 1.0
                }
                .buttonStyle(GlassSecondaryButtonStyle(size: .compact))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    // MARK: - Helpers

    private func imageCanvas<Content: View>(@ViewBuilder content: @escaping (CGSize) -> Content) -> some View {
        GeometryReader { geo in
            ZStack {
                if showCheckerboard {
                    ImageCheckerboardBackground(isDark: scheme == .dark)
                } else {
                    GitXTheme.subtleFill(scheme: scheme).opacity(0.45)
                }

                if zoomScale > 1.0 {
                    ScrollView([.horizontal, .vertical]) {
                        content(geo.size)
                            .padding(16)
                            .frame(minWidth: geo.size.width, minHeight: geo.size.height)
                    }
                } else {
                    content(geo.size)
                        .padding(12)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private func cornerPill(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(tint.opacity(0.85), in: Capsule())
    }

    private func minScaledWidth(for side: LoadedImageSide, fitIn available: CGSize) -> CGFloat {
        guard side.pixelWidth > 0, side.pixelHeight > 0 else { return max(80, available.width - 32) }
        let ratio = CGFloat(side.pixelWidth) / CGFloat(side.pixelHeight)
        let maxW = max(60, available.width - 32)
        let maxH = max(60, available.height - 32)
        return min(maxW, maxH * ratio)
    }

    private func minScaledHeight(for side: LoadedImageSide, fitIn available: CGSize) -> CGFloat {
        guard side.pixelWidth > 0, side.pixelHeight > 0 else { return max(80, available.height - 32) }
        let ratio = CGFloat(side.pixelWidth) / CGFloat(side.pixelHeight)
        let maxW = max(60, available.width - 32)
        let maxH = max(60, available.height - 32)
        return min(maxH, maxW / ratio)
    }

    private func byteDeltaBadge(old: Int64, new: Int64) -> (text: String, isSmaller: Bool)? {
        let diff = new - old
        guard diff != 0 else { return nil }
        let isSmaller = diff < 0
        if old > 0 {
            let pct = (Double(diff) / Double(old)) * 100.0
            return (String(format: "%+.1f%%", pct), isSmaller)
        }
        return ("+\(ImageDiffService.formatByteSize(diff))", false)
    }
}

struct ImageCheckerboardBackground: View {
    let isDark: Bool
    var tileSize: CGFloat = 10

    var body: some View {
        Canvas { context, size in
            let primary = isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.04)
            let secondary = isDark ? Color.white.opacity(0.11) : Color.black.opacity(0.085)
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(primary))

            let cols = Int(ceil(size.width / tileSize))
            let rows = Int(ceil(size.height / tileSize))
            var path = Path()
            for row in 0..<rows {
                for col in 0..<cols where (row + col) % 2 == 0 {
                    path.addRect(CGRect(
                        x: CGFloat(col) * tileSize,
                        y: CGFloat(row) * tileSize,
                        width: tileSize,
                        height: tileSize
                    ))
                }
            }
            context.fill(path, with: .color(secondary))
        }
    }
}
