import SwiftUI

// MARK: - Home / Tab Feed View

struct HomeFeedView: View {
    @EnvironmentObject var appState: AppState
    @FocusState private var emptyResetFocused: Bool

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                if appState.loadingFeed && appState.feed == nil {
                    HomeFeedSkeletonView()
                } else if let feed = appState.feed {
                    let nonEmptyRows = feed.rows.filter { !$0.items.isEmpty }

                    if feed.hero.isEmpty && nonEmptyRows.isEmpty {
                        emptyStateView
                    } else {
                        if !feed.hero.isEmpty {
                            HeroBannerView(
                                items: feed.hero,
                                compact: false,
                                focusRequestToken: appState.contentFocusToken,
                                onPlay: { item in
                                    appState.playPrimarySource(of: item)
                                },
                                onDetail: { item in
                                    appState.selectedDetailItem = item
                                },
                                onToggleWatchlist: { item in
                                    Task {
                                        _ = await appState.toggleWatchlist(for: item)
                                    }
                                }
                            )
                        }

                        if !nonEmptyRows.isEmpty {
                            LazyVStack(alignment: .leading, spacing: 26) {
                                ForEach(Array(nonEmptyRows.enumerated()), id: \.element.id) { idx, row in
                                    let isContinueRow = (row.isContinue == true || row.id.hasPrefix("continue_watching"))
                                    let isWatchlistRow = (row.id == "watchlist" || row.id == "wl_avail" || row.id == "wl_missing")
                                    let isForYouRow = (row.id == "for_you" || row.id == "for_you_movies")
                                    let menuMode: CardContextMenuMode = isContinueRow
                                        ? .continueWatching
                                        : (isWatchlistRow ? .plain : .dismissible)
                                    let rowHint: String? = isContinueRow
                                        ? "Giữ OK để đánh dấu đã xem / xoá"
                                        : (isForYouRow ? "Giữ OK để đổi phim khác" : nil)

                                    MediaRowView(
                                        row: row,
                                        hint: rowHint,
                                        focusFirstToken: (feed.hero.isEmpty && idx == 0) ? appState.contentFocusToken : nil,
                                        contextMode: menuMode,
                                        onRemoveContinue: isContinueRow ? { item in
                                            Task {
                                                await appState.removeContinueWatching(item)
                                            }
                                        } : nil,
                                        onDismiss: menuMode == .dismissible ? { item in
                                            Task {
                                                await appState.dismissRecommendation(item)
                                            }
                                        } : nil,
                                        onPlayDirect: { item in
                                            appState.playPrimarySource(of: item)
                                        },
                                        onToggleWatchlist: { item in
                                            Task {
                                                _ = await appState.toggleWatchlist(for: item)
                                            }
                                        },
                                        onToggleWatched: { item in
                                            Task {
                                                await appState.toggleItemWatched(item, forceWatched: isContinueRow ? true : nil)
                                            }
                                        }
                                    ) { item in
                                        appState.openItem(item)
                                    }
                                }
                            }
                            .padding(.top, feed.hero.isEmpty ? 104 : 12)
                        }
                    }
                } else {
                    emptyStateView
                }
            }
            .padding(.bottom, 80)
        }
        .background(PFTheme.bg.ignoresSafeArea())
        .onChange(of: appState.contentFocusToken) { _, _ in
            if let feed = appState.feed {
                let nonEmptyRows = feed.rows.filter { !$0.items.isEmpty }
                if feed.hero.isEmpty && nonEmptyRows.isEmpty {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                        emptyResetFocused = true
                    }
                }
            }
        }
    }

    // MARK: - Friendly Empty State

    private var emptyStateView: some View {
        VStack(spacing: 22) {
            Image(systemName: "film.stack")
                .font(.system(size: 68, weight: .light))
                .foregroundColor(PFTheme.textDim)

            Text("Chưa có phim phù hợp")
                .font(.system(size: 36, weight: .bold))
                .foregroundColor(PFTheme.textPrimary)

            Text("Không tìm thấy nội dung nào với bộ lọc hiện tại. Hãy đặt lại bộ lọc để xem toàn bộ thư viện PlexFlix.")
                .font(.system(size: 22, weight: .regular))
                .foregroundColor(PFTheme.textMuted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 680)

            HStack(spacing: 18) {
                Button {
                    appState.selectAvailFilter(.all)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 20, weight: .bold))
                        Text("Đặt lại bộ lọc")
                    }
                }
                .buttonStyle(CinemaPrimaryButtonStyle())
                .focused($emptyResetFocused)

                Button {
                    Task {
                        await appState.loadCurrentFeed(force: true)
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 20, weight: .semibold))
                        Text("Tải lại")
                    }
                }
                .buttonStyle(CinemaGlassButtonStyle())
            }
            .padding(.top, 8)
            .focusSection()
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 56)
        .padding(.top, 220)
    }
}

// MARK: - Dark Cinema Skeleton Placeholder

private struct HomeFeedSkeletonView: View {
    @State private var pulse: Bool = false
    @FocusState private var skeletonAnchorFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            // Focus anchor keeps tvOS focus inside main content while loading so sidebar never auto-opens
            Color.clear
                .frame(width: 1, height: 1)
                .focusable(true)
                .focused($skeletonAnchorFocused)

            // Hero skeleton
            ZStack(alignment: .bottomLeading) {
                LinearGradient(
                    colors: [
                        PFTheme.bgElevated,
                        PFTheme.bgHero,
                        PFTheme.bg
                    ],
                    startPoint: .topTrailing,
                    endPoint: .bottomLeading
                )

                VStack(alignment: .leading, spacing: 18) {
                    // Status badges skeleton
                    HStack(spacing: 12) {
                        skeletonBlock(width: 110, height: 30, radius: 15)
                        skeletonBlock(width: 82, height: 30, radius: 15)
                    }

                    // Title skeleton
                    skeletonBlock(width: 560, height: 52, radius: 12)
                    skeletonBlock(width: 360, height: 22, radius: 8)
                    skeletonBlock(width: 680, height: 42, radius: 10)

                    // Action buttons skeleton
                    HStack(spacing: 18) {
                        skeletonBlock(width: 170, height: 56, radius: 14)
                        skeletonBlock(width: 156, height: 56, radius: 14)
                    }
                    .padding(.top, 6)

                    // Loading spinner + Vietnamese label
                    HStack(spacing: 14) {
                        ProgressView()
                            .tint(PFTheme.accent)
                        Text("Đang tải thư viện PlexFlix…")
                            .font(.system(size: 21, weight: .semibold))
                            .foregroundColor(PFTheme.textMuted)
                    }
                    .padding(.top, 12)
                }
                .padding(.horizontal, 56)
                .padding(.bottom, 44)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 610)

            // 2 Poster Row skeletons
            ForEach(0..<2, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 18) {
                    skeletonBlock(width: 280, height: 30, radius: 8)
                        .padding(.horizontal, 56)

                    HStack(spacing: 30) {
                        ForEach(0..<6, id: \.self) { _ in
                            VStack(alignment: .leading, spacing: 10) {
                                skeletonBlock(width: 224, height: 336, radius: 14)
                                skeletonBlock(width: 180, height: 20, radius: 6)
                                skeletonBlock(width: 120, height: 15, radius: 5)
                            }
                        }
                    }
                    .padding(.horizontal, 56)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .clipped()
                }
                .padding(.vertical, 8)
            }
        }
        .onAppear {
            skeletonAnchorFocused = true
            withAnimation(.easeInOut(duration: 1.15).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
    }

    private func skeletonBlock(width: CGFloat, height: CGFloat, radius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(PFTheme.bgCard)
            .frame(width: width, height: height)
            .opacity(pulse ? 0.92 : 0.42)
    }
}
