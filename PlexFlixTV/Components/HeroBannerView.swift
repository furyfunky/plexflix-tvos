import SwiftUI

// MARK: - Full-Bleed Apple TV Spotlight Hero Banner

struct HeroBannerView: View {
    let items: [MediaCardItem]
    var compact: Bool = false
    var focusRequestToken: Int = 0
    let onPlay: (MediaCardItem) -> Void
    let onDetail: (MediaCardItem) -> Void
    let onToggleWatchlist: (MediaCardItem) -> Void

    @State private var currentIndex: Int = 0
    @State private var didClaimInitialFocus: Bool = false
    @FocusState private var heroFocusTarget: HeroFocusTarget?

    private enum HeroFocusTarget: Hashable {
        case primary
        case detail
        case watchlist
        case prev
        case next
        case indicator(Int)
    }

    private struct AutoRotateKey: Equatable {
        let index: Int
        let count: Int
        let paused: Bool
    }

    private var heroHeight: CGFloat {
        compact ? 470 : 610
    }

    private var isHeroFocused: Bool {
        heroFocusTarget != nil
    }

    private var safeIndex: Int {
        guard !items.isEmpty else { return 0 }
        return min(max(0, currentIndex), items.count - 1)
    }

    private var currentItem: MediaCardItem? {
        guard !items.isEmpty else { return nil }
        return items[safeIndex]
    }

    var body: some View {
        if let item = currentItem {
            ZStack(alignment: .bottomLeading) {
                // Full-bleed backdrop + cinema gradient scrims (strictly clipped to hero frame)
                backdropLayer(for: item)
                    .frame(maxWidth: .infinity)
                    .frame(height: heroHeight)
                    .clipped()

                // Foreground metadata, actions, and pager indicators (unclipped for focus halos)
                HStack(alignment: .bottom, spacing: 24) {
                    contentStack(for: item)
                        .frame(maxWidth: 900, alignment: .leading)

                    Spacer(minLength: 20)

                    if items.count > 1 {
                        pagerControls
                            .padding(.bottom, 12)
                    }
                }
                .padding(.horizontal, 56)
                .padding(.bottom, compact ? 32 : 44)
            }
            .frame(maxWidth: .infinity)
            .frame(height: heroHeight, alignment: .bottomLeading)
            .onAppear {
                if !didClaimInitialFocus {
                    didClaimInitialFocus = true
                    focusPrimaryHeroAction()
                }
            }
            .onChange(of: focusRequestToken) { _, _ in
                focusPrimaryHeroAction()
            }
            .onChange(of: items.map(\.id)) { _, _ in
                currentIndex = 0
            }
            .task(id: AutoRotateKey(index: safeIndex, count: items.count, paused: isHeroFocused)) {
                guard items.count > 1, !isHeroFocused else { return }
                do {
                    try await Task.sleep(nanoseconds: 9_000_000_000)
                } catch {
                    return
                }
                guard !Task.isCancelled, !isHeroFocused, items.count > 1 else { return }
                withAnimation(.easeInOut(duration: 0.6)) {
                    currentIndex = (safeIndex + 1) % items.count
                }
            }
        }
    }

    // MARK: - Backdrop & Dual Cinema Gradient Scrims

    private func backdropLayer(for item: MediaCardItem) -> some View {
        let artURL = !item.backdrop.isEmpty ? item.backdrop : item.poster

        return ZStack {
            PFTheme.bgHero

            CachedAsyncImage(urlString: artURL, maxPixelSize: 1920, contentMode: .fill) {
                PFTheme.posterFallback
            }
            .id(item.id)
            .transition(.opacity)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Subtle top vignette for floating filter capsule legibility
            LinearGradient(
                colors: [
                    PFTheme.bg.opacity(0.55),
                    PFTheme.bg.opacity(0.18),
                    Color.clear
                ],
                startPoint: .top,
                endPoint: .center
            )

            // Left-to-right cinema scrim for crisp title & synopsis contrast
            LinearGradient(
                stops: [
                    .init(color: PFTheme.bg.opacity(0.96), location: 0.0),
                    .init(color: PFTheme.bg.opacity(0.78), location: 0.34),
                    .init(color: PFTheme.bg.opacity(0.28), location: 0.64),
                    .init(color: Color.clear, location: 1.0)
                ],
                startPoint: .leading,
                endPoint: .trailing
            )

            // Bottom-to-top scrim melting seamlessly into PFTheme.bg
            LinearGradient(
                stops: [
                    .init(color: Color.clear, location: 0.0),
                    .init(color: PFTheme.bg.opacity(0.32), location: 0.50),
                    .init(color: PFTheme.bg.opacity(0.86), location: 0.84),
                    .init(color: PFTheme.bg, location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .animation(.easeInOut(duration: 0.65), value: item.id)
    }

    // MARK: - Bottom-Left Spotlight Content

    private func contentStack(for item: MediaCardItem) -> some View {
        VStack(alignment: .leading, spacing: compact ? 12 : 16) {
            statusBadges(for: item)

            Text(item.title)
                .font(.system(size: compact ? 46 : 56, weight: .black))
                .foregroundColor(PFTheme.textPrimary)
                .lineLimit(2)
                .shadow(color: Color.black.opacity(0.65), radius: 12, y: 4)

            metadataLine(for: item)

            let cleanSummary = item.summary.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleanSummary.isEmpty {
                Text(cleanSummary)
                    .font(.system(size: compact ? 20 : 22, weight: .regular))
                    .foregroundColor(PFTheme.textSecondary)
                    .lineLimit(2)
                    .lineSpacing(4)
            }

            actionRow(for: item)
                .padding(.top, compact ? 4 : 8)
        }
        .id("hero-meta-\(item.id)")
        .transition(.opacity)
        .animation(.easeInOut(duration: 0.4), value: item.id)
    }

    private func statusBadges(for item: MediaCardItem) -> some View {
        HStack(spacing: 10) {
            if item.availability.available {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(PFTheme.green)
                    Text("Có sẵn")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(PFTheme.textPrimary)
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 6)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(0.10))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                )
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "clock.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(PFTheme.amber)
                    Text("Chưa có")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(PFTheme.textSecondary)
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 6)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(0.08))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
                )
            }

            if item.availability.is4k {
                Text(item.availability.isHdr == true ? "4K HDR" : "4K")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(PFTheme.gold)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color.white.opacity(0.10))
                    )
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(PFTheme.gold.opacity(0.42), lineWidth: 1)
                    )
            }
        }
    }

    private func metadataLine(for item: MediaCardItem) -> some View {
        HStack(spacing: 12) {
            if item.effectiveRating > 0 {
                HStack(spacing: 5) {
                    Image(systemName: "star.fill")
                        .font(.system(size: 17))
                        .foregroundColor(PFTheme.gold)
                    Text(String(format: "%.1f", item.effectiveRating))
                        .font(.system(size: 21, weight: .bold))
                        .foregroundColor(PFTheme.textPrimary)
                }

                metaSeparator
            }

            if item.year > 0 {
                Text("\(item.year)")
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundColor(PFTheme.textSecondary)

                metaSeparator
            }

            Text(item.isShow ? "Phim Bộ" : "Phim Lẻ")
                .font(.system(size: 21, weight: .semibold))
                .foregroundColor(PFTheme.textSecondary)

            if item.availability.serverCount > 1 {
                metaSeparator

                HStack(spacing: 6) {
                    Image(systemName: "server.rack")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(PFTheme.nas)
                    Text("\(item.availability.serverCount) server")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundColor(PFTheme.textSecondary)
                }
            }
        }
        .lineLimit(1)
    }

    private var metaSeparator: some View {
        Text("•")
            .font(.system(size: 18, weight: .bold))
            .foregroundColor(PFTheme.textDim)
    }

    // MARK: - Action Buttons Row

    private func actionRow(for item: MediaCardItem) -> some View {
        let isSaved = item.inWatchlist == true

        return HStack(spacing: 18) {
            if item.availability.available {
                Button {
                    onPlay(item)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 21, weight: .bold))
                        Text(item.hasResumeProgress ? "Tiếp tục" : "Phát")
                    }
                }
                .buttonStyle(CinemaPrimaryButtonStyle())
                .focused($heroFocusTarget, equals: .primary)

                Button {
                    onDetail(item)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "info.circle.fill")
                            .font(.system(size: 21, weight: .semibold))
                        Text("Chi tiết")
                    }
                }
                .buttonStyle(CinemaGlassButtonStyle())
                .focused($heroFocusTarget, equals: .detail)

                Button {
                    onToggleWatchlist(item)
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: isSaved ? "checkmark" : "bookmark.fill")
                            .font(.system(size: 20, weight: .bold))
                        Text(isSaved ? "Đã lưu" : "Lưu")
                    }
                }
                .buttonStyle(CinemaGlassButtonStyle(isSelected: isSaved))
                .focused($heroFocusTarget, equals: .watchlist)
            } else {
                Button {
                    onToggleWatchlist(item)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: isSaved ? "checkmark" : "bookmark.fill")
                            .font(.system(size: 20, weight: .bold))
                        Text(isSaved ? "Đã lưu" : "Lưu Watchlist")
                    }
                }
                .buttonStyle(CinemaPrimaryButtonStyle())
                .focused($heroFocusTarget, equals: .watchlist)

                Button {
                    onDetail(item)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "info.circle.fill")
                            .font(.system(size: 21, weight: .semibold))
                        Text("Chi tiết")
                    }
                }
                .buttonStyle(CinemaGlassButtonStyle())
                .focused($heroFocusTarget, equals: .detail)
            }
        }
        .focusSection()
    }

    // MARK: - Bottom-Right Pager Arrows & Progress Indicator Bars

    private var pagerControls: some View {
        HStack(spacing: 10) {
            Button {
                stepHero(by: -1)
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .bold))
            }
            .buttonStyle(HeroPagerArrowButtonStyle())
            .focused($heroFocusTarget, equals: .prev)

            HStack(spacing: 8) {
                ForEach(0..<items.count, id: \.self) { index in
                    let active = index == safeIndex
                    Button {
                        withAnimation(.easeInOut(duration: 0.45)) {
                            currentIndex = index
                        }
                    } label: {
                        Capsule(style: .continuous)
                            .fill(active ? Color.white.opacity(0.92) : Color.white.opacity(0.28))
                            .frame(width: active ? 48 : 28, height: 5)
                            .animation(.spring(response: 0.28, dampingFraction: 0.8), value: active)
                    }
                    .buttonStyle(HeroIndicatorBarButtonStyle(isActive: active))
                    .focused($heroFocusTarget, equals: .indicator(index))
                }
            }

            Button {
                stepHero(by: 1)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 16, weight: .bold))
            }
            .buttonStyle(HeroPagerArrowButtonStyle())
            .focused($heroFocusTarget, equals: .next)
        }
        .focusSection()
    }

    private func focusPrimaryHeroAction() {
        let target: HeroFocusTarget = (currentItem?.availability.available == true) ? .primary : .watchlist
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
            heroFocusTarget = target
        }
    }

    private func stepHero(by delta: Int) {
        guard items.count > 1 else { return }
        withAnimation(.easeInOut(duration: 0.45)) {
            currentIndex = (safeIndex + delta + items.count) % items.count
        }
    }
}

// MARK: - Subtle Focusable Hero Pager Styles

private struct HeroPagerArrowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HeroPagerArrowButtonBody(configuration: configuration)
    }
}

private struct HeroPagerArrowButtonBody: View {
    @Environment(\.isFocused) private var isFocused
    let configuration: ButtonStyle.Configuration

    var body: some View {
        configuration.label
            .foregroundColor(isFocused ? Color(hex: 0x090B10) : PFTheme.textSecondary)
            .frame(width: 38, height: 38)
            .background {
                Circle()
                    .fill(
                        isFocused
                            ? AnyShapeStyle(Color.white)
                            : AnyShapeStyle(.ultraThinMaterial)
                    )
                    .overlay(
                        Circle()
                            .fill(isFocused ? Color.clear : PFTheme.bgElevated.opacity(0.45))
                    )
            }
            .overlay(
                Circle()
                    .strokeBorder(
                        isFocused ? Color.white : Color.white.opacity(0.20),
                        lineWidth: isFocused ? 2.5 : 1
                    )
            )
            .scaleEffect(configuration.isPressed ? 0.94 : (isFocused ? 1.12 : 1.0))
            .contentShape(Circle())
            .shadow(color: isFocused ? Color.white.opacity(0.35) : .clear, radius: 10)
            .animation(.spring(response: 0.22, dampingFraction: 0.78), value: isFocused)
    }
}

private struct HeroIndicatorBarButtonStyle: ButtonStyle {
    let isActive: Bool

    func makeBody(configuration: Configuration) -> some View {
        HeroIndicatorBarButtonBody(configuration: configuration, isActive: isActive)
    }
}

private struct HeroIndicatorBarButtonBody: View {
    @Environment(\.isFocused) private var isFocused
    let configuration: ButtonStyle.Configuration
    let isActive: Bool

    var body: some View {
        configuration.label
            .padding(.vertical, 12)
            .padding(.horizontal, 2)
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(isFocused ? Color.white : Color.clear, lineWidth: 2)
                    .frame(height: 15)
            )
            .scaleEffect(configuration.isPressed ? 0.94 : (isFocused ? 1.14 : 1.0))
            .shadow(
                color: isFocused
                    ? Color.white.opacity(0.35)
                    : .clear,
                radius: isFocused ? 8 : 0
            )
            .animation(.spring(response: 0.22, dampingFraction: 0.8), value: isFocused)
    }
}
