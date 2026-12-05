import SwiftUI

enum CardContextMenuMode: Hashable {
    case continueWatching
    case dismissible
    case plain
}

// MARK: - Apple TV Poster & Continue-Watching Card

struct MediaCardView: View {
    let item: MediaCardItem
    var isWide: Bool = false
    var contextMode: CardContextMenuMode = .plain
    var onRemoveContinue: ((MediaCardItem) -> Void)? = nil
    var onDismiss: ((MediaCardItem) -> Void)? = nil
    var onPlayDirect: ((MediaCardItem) -> Void)? = nil
    var onToggleWatchlist: ((MediaCardItem) -> Void)? = nil
    var onToggleWatched: ((MediaCardItem) -> Void)? = nil
    let onSelect: (MediaCardItem) -> Void

    private var cardWidth: CGFloat {
        isWide ? 390 : 224
    }

    private var artworkHeight: CGFloat {
        isWide ? 220 : 336
    }

    private var artworkURL: String {
        if isWide {
            if let thumb = item.episodeThumb, !thumb.isEmpty {
                return thumb
            }
            if !item.backdrop.isEmpty {
                return item.backdrop
            }
            return item.poster
        } else {
            if !item.poster.isEmpty {
                return item.poster
            }
            return item.backdrop
        }
    }

    private var subtitleLeftText: String {
        if isWide, let epSub = item.formattedEpisodeSubtitle, !epSub.isEmpty {
            return epSub
        }
        if item.year > 0 {
            return "\(item.year)"
        }
        return item.isShow ? "Phim Bộ" : "Phim Lẻ"
    }

    private var progressFraction: CGFloat? {
        let p = item.effectiveProgress
        guard p > 0.002 else { return nil }
        return CGFloat(min(1.0, max(0.03, p)))
    }

    private var hasPlexSource: Bool {
        item.availability.primary != nil
            || (item.serverId?.isEmpty == false && item.ratingKey?.isEmpty == false)
    }

    var body: some View {
        Button {
            onSelect(item)
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                artworkSection
                footerSection
            }
            .frame(width: cardWidth)
            .background(PFTheme.bgCard)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(CinemaCardButtonStyle(cornerRadius: 14, focusScale: isWide ? 1.055 : 1.07))
        .contextMenu {
            if hasPlexSource, let onToggleWatched {
                let markLabel: String = {
                    if contextMode == .continueWatching {
                        return item.isEpisode == true ? "Đánh dấu đã xem tập này" : "Đánh dấu đã xem"
                    }
                    return item.watched == true ? "Đánh dấu chưa xem" : "Đánh dấu đã xem"
                }()
                let markIcon = (contextMode != .continueWatching && item.watched == true)
                    ? "arrow.uturn.backward.circle"
                    : "checkmark.circle.fill"
                Button {
                    onToggleWatched(item)
                } label: {
                    Label(markLabel, systemImage: markIcon)
                }
            }

            if contextMode == .continueWatching, let onRemoveContinue {
                Button(role: .destructive) {
                    onRemoveContinue(item)
                } label: {
                    Label("Loại khỏi Tiếp tục xem", systemImage: "hand.thumbsdown.fill")
                }
            } else if contextMode == .dismissible, let onDismiss {
                Button(role: .destructive) {
                    onDismiss(item)
                } label: {
                    Label("Loại khỏi danh sách (đổi phim khác)", systemImage: "hand.thumbsdown.fill")
                }
            }

            Button {
                onSelect(item)
            } label: {
                Label("Xem chi tiết phim", systemImage: "info.circle.fill")
            }

            if item.availability.available, let onPlayDirect {
                Button {
                    onPlayDirect(item)
                } label: {
                    Label(item.hasResumeProgress ? "Tiếp tục phát" : "Phát ngay", systemImage: "play.fill")
                }
            }

            if let onToggleWatchlist {
                let saved = item.inWatchlist == true
                Button {
                    onToggleWatchlist(item)
                } label: {
                    Label(
                        saved ? "Bỏ khỏi danh sách lưu" : "Lưu vào Watchlist",
                        systemImage: saved ? "checkmark.circle.fill" : "bookmark.fill"
                    )
                }
            }
        }
    }

    // MARK: - Artwork & Overlays

    private var artworkSection: some View {
        ZStack(alignment: .bottom) {
            CachedAsyncImage(
                urlString: artworkURL,
                maxPixelSize: isWide ? 780 : 480,
                contentMode: .fill
            ) {
                ZStack {
                    PFTheme.posterFallback
                    Image(systemName: item.isShow ? "tv" : "film")
                        .font(.system(size: isWide ? 42 : 38, weight: .semibold))
                        .foregroundColor(PFTheme.textDim.opacity(0.45))
                }
            }
            .frame(width: cardWidth, height: artworkHeight)
            .clipped()

            // Top badges row
            VStack {
                HStack(alignment: .top, spacing: 8) {
                    topLeftBadge
                    Spacer(minLength: 4)
                    if item.availability.is4k {
                        fourKBadge
                    }
                }
                .padding(10)

                Spacer(minLength: 0)
            }

            // Bottom progress bar (Continue Watching / partial progress)
            if let fraction = progressFraction {
                VStack(spacing: 0) {
                    LinearGradient(
                        colors: [Color.clear, Color.black.opacity(0.65)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 24)

                    ZStack(alignment: .leading) {
                        Rectangle()
                            .fill(Color.white.opacity(0.24))
                            .frame(width: cardWidth, height: 5)

                        Rectangle()
                            .fill(PFTheme.accent)
                            .frame(width: max(6, cardWidth * fraction), height: 5)
                    }
                }
            }
        }
        .frame(width: cardWidth, height: artworkHeight)
        .clipped()
    }

    @ViewBuilder
    private var topLeftBadge: some View {
        if isWide, let epCode = item.episodeCodeBadge {
            HStack(spacing: 5) {
                Image(systemName: "play.fill")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(PFTheme.accent)
                Text(epCode)
                    .font(.system(size: 14, weight: .bold))
            }
            .foregroundColor(PFTheme.textPrimary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                Capsule(style: .continuous)
                    .fill(Color.black.opacity(0.68))
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.42), radius: 5, y: 2)
        } else if item.availability.available {
            ZStack {
                Circle()
                    .fill(Color.black.opacity(0.58))
                    .frame(width: 26, height: 26)
                    .overlay(
                        Circle()
                            .stroke(Color.white.opacity(0.18), lineWidth: 1)
                    )
                    .shadow(color: Color.black.opacity(0.38), radius: 4, y: 2)

                Image(systemName: "checkmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(PFTheme.green)
            }
        } else {
            Text("Chưa có")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(PFTheme.textSecondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color.black.opacity(0.66))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                )
        }
    }

    private var fourKBadge: some View {
        Text("4K")
            .font(.system(size: 12, weight: .heavy))
            .foregroundColor(PFTheme.gold)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(
                Capsule(style: .continuous)
                    .fill(Color.black.opacity(0.66))
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(PFTheme.gold.opacity(0.45), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.4), radius: 4, y: 2)
    }

    // MARK: - Clean Card Footer

    private var footerSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(item.title)
                .font(.system(size: isWide ? 22 : 21, weight: .bold))
                .foregroundColor(PFTheme.textPrimary)
                .lineLimit(1)

            HStack(spacing: 8) {
                Text(subtitleLeftText)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(PFTheme.textMuted)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if item.effectiveRating > 0 {
                    HStack(spacing: 4) {
                        Image(systemName: "star.fill")
                            .font(.system(size: 13))
                            .foregroundColor(PFTheme.gold)
                        Text(String(format: "%.1f", item.effectiveRating))
                            .font(.system(size: 16, weight: .bold))
                            .foregroundColor(PFTheme.textSecondary)
                    }
                    .fixedSize()
                }
            }

            if let charRole = item.characterRole?.trimmingCharacters(in: .whitespacesAndNewlines),
               !charRole.isEmpty {
                let roleText = (charRole == "Đạo diễn" || charRole == "Biên kịch")
                    ? charRole
                    : "vai \(charRole)"
                Text(roleText)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(PFTheme.gold.opacity(0.90))
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .frame(width: cardWidth, alignment: .leading)
    }
}

// MARK: - Horizontal Media Shelf Row

struct MediaRowView: View {
    let row: FeedRow
    var hint: String? = nil
    var focusFirstToken: Int? = nil
    var contextMode: CardContextMenuMode = .plain
    var onRemoveContinue: ((MediaCardItem) -> Void)? = nil
    var onDismiss: ((MediaCardItem) -> Void)? = nil
    var onPlayDirect: ((MediaCardItem) -> Void)? = nil
    var onToggleWatchlist: ((MediaCardItem) -> Void)? = nil
    var onToggleWatched: ((MediaCardItem) -> Void)? = nil
    let onSelect: (MediaCardItem) -> Void

    @FocusState private var focusedCardId: String?

    private var isWideRow: Bool {
        row.isContinue == true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            // Row header
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text(row.title)
                        .font(.system(size: 30, weight: .bold))
                        .foregroundColor(PFTheme.textPrimary)
                        .lineLimit(1)

                    Text("\(row.items.count) phim")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundColor(PFTheme.textMuted)

                    if let hint, !hint.isEmpty {
                        Text(hint)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(PFTheme.textSecondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 4)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(Color.white.opacity(0.09))
                            )
                            .overlay(
                                Capsule(style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                            )
                    }
                }

                if let subtitle = row.subtitle,
                   !subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(subtitle)
                        .font(.system(size: 19, weight: .regular))
                        .foregroundColor(PFTheme.textMuted)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 56)

            // Horizontal poster / episode shelf with generous padding so focus halos never clip
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 30) {
                    ForEach(row.items) { item in
                        MediaCardView(
                            item: item,
                            isWide: isWideRow,
                            contextMode: contextMode,
                            onRemoveContinue: onRemoveContinue,
                            onDismiss: onDismiss,
                            onPlayDirect: onPlayDirect,
                            onToggleWatchlist: onToggleWatchlist,
                            onToggleWatched: onToggleWatched,
                            onSelect: onSelect
                        )
                        .focused($focusedCardId, equals: item.id)
                    }
                }
                .padding(.horizontal, 56)
                .padding(.vertical, 24)
            }
        }
        .focusSection()
        .onAppear {
            if focusFirstToken != nil, let firstId = row.items.first?.id {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                    focusedCardId = firstId
                }
            }
        }
        .onChange(of: focusFirstToken) { _, newToken in
            guard newToken != nil, let firstId = row.items.first?.id else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                focusedCardId = firstId
            }
        }
    }
}
