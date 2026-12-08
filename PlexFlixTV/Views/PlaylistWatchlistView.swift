import SwiftUI

struct PlaylistWatchlistView: View {
    @EnvironmentObject var appState: AppState

    @State private var playlists: [PlexPlaylist] = []
    @State private var loadingList: Bool = true
    @State private var selectedPlaylist: PlexPlaylist? = nil
    @State private var detail: PlexPlaylistDetail? = nil
    @State private var loadingItems: Bool = false
    @State private var removingItemId: String? = nil
    @State private var deletingPlaylist: Bool = false
    @State private var playlistToDelete: PlexPlaylist? = nil
    @State private var watchlistFilter: String = "all"
    @FocusState private var headerRefreshFocused: Bool

    private let watchlistGridColumns: [GridItem] = [
        GridItem(.adaptive(minimum: 224, maximum: 260), spacing: 30)
    ]

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 36) {
                headerBar
                    .padding(.horizontal, 56)

                playlistsSection
                    .padding(.horizontal, 56)

                watchlistSection
            }
            .padding(.top, 48)
            .padding(.bottom, 80)
        }
        .background(PFTheme.bg.ignoresSafeArea())
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                headerRefreshFocused = true
            }
        }
        .onChange(of: appState.contentFocusToken) { _, _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                headerRefreshFocused = true
            }
        }
        .task(id: appState.activeServerURL) {
            async let p: Void = loadPlaylists(refresh: false)
            async let w: Void = appState.loadWatchlistFeed()
            _ = await (p, w)
        }
        .task(id: selectedPlaylist?.id ?? "") {
            await loadSelectedPlaylistDetail()
        }
        .alert(
            "Xoá Playlist trên Plex?",
            isPresented: Binding(
                get: { playlistToDelete != nil },
                set: { if !$0 { playlistToDelete = nil } }
            ),
            presenting: playlistToDelete
        ) { pl in
            Button("Huỷ", role: .cancel) {
                playlistToDelete = nil
            }
            Button("Xoá Playlist", role: .destructive) {
                Task { await confirmDeletePlaylist(pl) }
            }
        } message: { pl in
            Text("Playlist “\(pl.title)” trên server \(pl.serverName) sẽ bị xoá vĩnh viễn trên Plex.")
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(alignment: .center, spacing: 18) {
            HStack(spacing: 14) {
                Image(systemName: "play.square.stack.fill")
                    .font(.system(size: 32, weight: .bold))
                    .foregroundColor(PFTheme.accent)
                Text("Lưu & Playlist")
                    .font(.system(size: 36, weight: .heavy))
                    .foregroundColor(PFTheme.textPrimary)
            }

            Spacer()

            Button {
                Task {
                    async let p: Void = loadPlaylists(refresh: true)
                    async let w: Void = appState.loadWatchlistFeed(force: true)
                    _ = await (p, w)
                }
            } label: {
                HStack(spacing: 10) {
                    if loadingList {
                        ProgressView()
                            .tint(PFTheme.textPrimary)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                    Text("Làm mới")
                }
            }
            .buttonStyle(CinemaGlassButtonStyle(cornerRadius: 14, horizontalPadding: 26, verticalPadding: 14))
            .focused($headerRefreshFocused)
            .disabled(loadingList)
        }
        .focusSection()
    }

    // MARK: - Plex Playlists Section

    @ViewBuilder
    private var playlistsSection: some View {
        VStack(alignment: .leading, spacing: 20) {
            if loadingList && playlists.isEmpty {
                HStack(spacing: 14) {
                    ProgressView()
                        .tint(PFTheme.accent)
                    Text("Đang tải Plex Playlists từ các server...")
                        .font(.system(size: 23, weight: .semibold))
                        .foregroundColor(PFTheme.textMuted)
                }
                .padding(.vertical, 24)
            } else if playlists.isEmpty {
                emptyPlaylistsBanner
            } else {
                // Horizontal chip rail of all Plex playlists
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 14) {
                        ForEach(playlists) { pl in
                            Button {
                                selectedPlaylist = pl
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: pl.smart ? "sparkles" : "list.and.film")
                                        .font(.system(size: 18, weight: .semibold))
                                    Text("\(pl.title) · \(pl.serverName) (\(pl.leafCount))")
                                }
                            }
                            .buttonStyle(CinemaChipButtonStyle(isSelected: selectedPlaylist?.id == pl.id))
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 12)
                }
                .scrollClipDisabled()
                .focusSection()

                if let selectedPl = selectedPlaylist {
                    selectedPlaylistCard(selectedPl)
                }
            }
        }
    }

    private var emptyPlaylistsBanner: some View {
        HStack(alignment: .top, spacing: 22) {
            Image(systemName: "list.and.film")
                .font(.system(size: 40, weight: .semibold))
                .foregroundColor(PFTheme.plex)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 8) {
                Text("Chưa có Video Playlist nào trên các server Plex")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundColor(PFTheme.textPrimary)

                Text("Mở trang Chi tiết của bất kỳ phim lẻ hoặc phim bộ nào rồi chọn “+ Playlist Plex” để tạo mới. Danh sách phát sẽ đồng bộ trực tiếp về ứng dụng Plex trên Apple TV và điện thoại.")
                    .font(.system(size: 21))
                    .foregroundColor(PFTheme.textSecondary)
                    .lineSpacing(4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 30)
        .padding(.vertical, 28)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(PFTheme.bgElevated.opacity(0.86))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(PFTheme.border, lineWidth: 1.2)
        )
    }

    private func selectedPlaylistCard(_ pl: PlexPlaylist) -> some View {
        let matchedDetail = (detail?.playlist.id == pl.id) ? detail : nil
        let items = matchedDetail?.items ?? []
        let countDisplay = matchedDetail != nil ? items.count : pl.leafCount

        return VStack(alignment: .leading, spacing: 22) {
            // Card Header
            HStack(alignment: .center, spacing: 18) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(pl.title)
                        .font(.system(size: 30, weight: .heavy))
                        .foregroundColor(PFTheme.textPrimary)

                    HStack(spacing: 12) {
                        HStack(spacing: 7) {
                            Image(systemName: "server.rack")
                                .font(.system(size: 16, weight: .bold))
                            Text(pl.serverName)
                                .font(.system(size: 19, weight: .semibold))
                        }
                        .foregroundColor(PFTheme.textSecondary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.white.opacity(0.08))
                        )

                        Text("\(countDisplay) mục")
                            .font(.system(size: 19, weight: .bold))
                            .foregroundColor(PFTheme.green)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(PFTheme.green.opacity(0.15))
                            )

                        if pl.smart {
                            Text("Smart Playlist")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundColor(PFTheme.gold)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 6)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(PFTheme.gold.opacity(0.16))
                                )
                        }
                    }
                }

                Spacer()

                HStack(spacing: 14) {
                    if let first = items.first {
                        Button {
                            playPlaylistItem(first, fallbackServerId: pl.serverId)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "play.fill")
                                Text("Phát")
                            }
                        }
                        .buttonStyle(CinemaPrimaryButtonStyle(cornerRadius: 14, horizontalPadding: 28, verticalPadding: 14))
                    }

                    if !pl.smart {
                        Button {
                            playlistToDelete = pl
                        } label: {
                            HStack(spacing: 9) {
                                Image(systemName: "trash.fill")
                                Text("Xoá Playlist")
                            }
                        }
                        .buttonStyle(CinemaGlassButtonStyle(tint: Color(hex: 0xFCA5A5), cornerRadius: 14, horizontalPadding: 22, verticalPadding: 14))
                        .disabled(deletingPlaylist)
                    }
                }
                .focusSection()
            }

            Divider()
                .overlay(PFTheme.border)

            // Playlist Items List
            if loadingItems {
                HStack(spacing: 14) {
                    ProgressView()
                        .tint(PFTheme.accent)
                    Text("Đang tải các mục trong Playlist...")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundColor(PFTheme.textMuted)
                }
                .padding(.vertical, 22)
            } else if items.isEmpty {
                Text("Playlist này hiện đang trống.")
                    .font(.system(size: 22))
                    .foregroundColor(PFTheme.textMuted)
                    .padding(.vertical, 18)
            } else {
                LazyVStack(spacing: 14) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        playlistItemRow(index: index, item: item, playlist: pl)
                    }
                }
            }
        }
        .padding(.horizontal, 30)
        .padding(.vertical, 26)
        .background {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(PFTheme.bgElevated.opacity(0.84))
                )
        }
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(PFTheme.border, lineWidth: 1.2)
        )
    }

    private func playlistItemRow(index: Int, item: PlexPlaylistItem, playlist: PlexPlaylist) -> some View {
        let durText = PFFormat.duration(item.durationMs)
        let isRemoving = removingItemId == item.playlistItemId

        return HStack(alignment: .center, spacing: 20) {
            // Index Number
            Text("\(index + 1)")
                .font(.system(size: 22, weight: .bold, design: .monospaced))
                .foregroundColor(PFTheme.textMuted)
                .frame(width: 42, alignment: .center)

            // 72x104 Poster
            CachedAsyncImage(urlString: item.poster, maxPixelSize: 240) {
                ZStack {
                    PFTheme.posterFallback
                    Image(systemName: "film")
                        .font(.system(size: 24))
                        .foregroundColor(PFTheme.textDim)
                }
            }
            .frame(width: 72, height: 104)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
            )

            // Title, Episode & Metadata
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(item.title)
                        .font(.system(size: 24, weight: .bold))
                        .foregroundColor(PFTheme.textPrimary)
                        .lineLimit(1)

                    if item.year > 0 {
                        Text("(\(item.year))")
                            .font(.system(size: 21, weight: .medium))
                            .foregroundColor(PFTheme.textMuted)
                    }
                }

                if let epTitle = item.episodeTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !epTitle.isEmpty {
                    Text(epTitle)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundColor(PFTheme.nas)
                        .lineLimit(1)
                }

                HStack(spacing: 12) {
                    Text(item.isEpisode == true ? "Tập phim" : "Phim lẻ")
                        .foregroundColor(PFTheme.textMuted)

                    if !durText.isEmpty {
                        Text("· \(durText)")
                            .foregroundColor(PFTheme.textMuted)
                    }

                    if item.availability.is4k {
                        Text(item.availability.isHdr == true ? "4K HDR" : "4K")
                            .font(.system(size: 16, weight: .heavy))
                            .foregroundColor(.black)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 3)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(PFTheme.gold)
                            )
                    }

                    if let pct = item.progressPct, pct > 1 {
                        Text("· Đã xem \(Int(pct.rounded()))%")
                            .fontWeight(.semibold)
                            .foregroundColor(PFTheme.green)
                    } else if item.watched == true {
                        Text("· Đã xem xong")
                            .fontWeight(.semibold)
                            .foregroundColor(PFTheme.green)
                    }
                }
                .font(.system(size: 19))
            }

            Spacer(minLength: 12)

            // Action Buttons
            HStack(spacing: 12) {
                Button {
                    playPlaylistItem(item, fallbackServerId: playlist.serverId)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "play.fill")
                        Text("Phát")
                    }
                }
                .buttonStyle(CinemaPrimaryButtonStyle(cornerRadius: 12, horizontalPadding: 22, verticalPadding: 12))

                if !playlist.smart && !item.playlistItemId.isEmpty {
                    Button {
                        Task { await removeItem(item, from: playlist) }
                    } label: {
                        HStack(spacing: 6) {
                            if isRemoving {
                                ProgressView()
                                    .tint(Color(hex: 0xFCA5A5))
                            } else {
                                Image(systemName: "trash")
                            }
                            Text("Gỡ")
                        }
                    }
                    .buttonStyle(CinemaGlassButtonStyle(tint: Color(hex: 0xFCA5A5), cornerRadius: 12, horizontalPadding: 18, verticalPadding: 12))
                    .disabled(isRemoving)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(PFTheme.bgCard.opacity(0.86))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        )
        .focusSection()
    }

    // MARK: - Universal Plex Watchlist Section

    private var allWatchlistItems: [MediaCardItem] {
        guard let rows = appState.watchlistFeed?.rows else { return [] }
        var seen: Set<String> = []
        var out: [MediaCardItem] = []
        for row in rows {
            for item in row.items where !seen.contains(item.id) {
                seen.insert(item.id)
                out.append(item)
            }
        }
        return out
    }

    private var filteredWatchlistItems: [MediaCardItem] {
        let all = allWatchlistItems
        switch watchlistFilter {
        case "available":
            return all.filter { $0.availability.available }
        case "missing":
            return all.filter { !$0.availability.available }
        case "show":
            return all.filter { $0.isShow }
        case "movie":
            return all.filter { !$0.isShow }
        default:
            return all
        }
    }

    @ViewBuilder
    private var watchlistSection: some View {
        let allItems = allWatchlistItems
        if !allItems.isEmpty {
            let availCount = allItems.filter { $0.availability.available }.count
            let missingCount = allItems.count - availCount
            let showCount = allItems.filter { $0.isShow }.count
            let movieCount = allItems.count - showCount
            let visibleItems = filteredWatchlistItems

            VStack(alignment: .leading, spacing: 22) {
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Image(systemName: "bookmark.fill")
                        .font(.system(size: 26, weight: .bold))
                        .foregroundColor(PFTheme.plex)
                    Text("Plex Watchlist")
                        .font(.system(size: 32, weight: .heavy))
                        .foregroundColor(PFTheme.textPrimary)
                    Text("\(visibleItems.count) / \(allItems.count) phim")
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundColor(PFTheme.textMuted)
                }
                .padding(.horizontal, 56)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        watchlistFilterChip(id: "all", label: "Tất cả (\(allItems.count))")
                        if availCount > 0 {
                            watchlistFilterChip(id: "available", label: "Có sẵn (\(availCount))")
                        }
                        if missingCount > 0 {
                            watchlistFilterChip(id: "missing", label: "Chưa có (\(missingCount))")
                        }
                        if showCount > 0 {
                            watchlistFilterChip(id: "show", label: "Phim bộ (\(showCount))")
                        }
                        if movieCount > 0 {
                            watchlistFilterChip(id: "movie", label: "Phim lẻ (\(movieCount))")
                        }
                    }
                    .padding(.horizontal, 56)
                    .padding(.vertical, 10)
                }
                .scrollClipDisabled()
                .focusSection()

                LazyVGrid(columns: watchlistGridColumns, spacing: 38) {
                    ForEach(visibleItems) { item in
                        MediaCardView(
                            item: item,
                            contextMode: .plain,
                            onPlayDirect: { appState.playPrimarySource(of: $0) },
                            onToggleWatchlist: { target in
                                Task {
                                    _ = await appState.toggleWatchlist(for: target)
                                    await appState.loadWatchlistFeed(force: false)
                                }
                            },
                            onToggleWatched: { target in
                                Task {
                                    await appState.toggleItemWatched(target)
                                    await appState.loadWatchlistFeed(force: false)
                                }
                            }
                        ) { selected in
                            appState.openItem(selected)
                        }
                    }
                }
                .padding(.horizontal, 56)
                .padding(.vertical, 12)
                .focusSection()
            }
        } else {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Image(systemName: "bookmark.fill")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundColor(PFTheme.plex)
                    Text("Plex Watchlist")
                        .font(.system(size: 30, weight: .heavy))
                        .foregroundColor(PFTheme.textPrimary)
                }
                Text("Danh sách Watchlist Plex của bạn hiện chưa có mục nào. Bấm “+ Watchlist” ở trang chi tiết phim để lưu vào tài khoản Plex.")
                    .font(.system(size: 21))
                    .foregroundColor(PFTheme.textMuted)
            }
            .padding(.horizontal, 56)
        }
    }

    private func watchlistFilterChip(id: String, label: String) -> some View {
        Button {
            watchlistFilter = id
        } label: {
            Text(label)
        }
        .buttonStyle(CinemaChipButtonStyle(isSelected: watchlistFilter == id))
    }

    // MARK: - Actions & Data Loading

    private func loadPlaylists(refresh: Bool) async {
        guard appState.serverReady else {
            loadingList = false
            return
        }
        loadingList = true
        defer { loadingList = false }
        do {
            let res = try await APIClient.shared.fetchPlaylists(refresh: refresh)
            guard !Task.isCancelled else { return }
            playlists = res.playlists
            if let curr = selectedPlaylist, let matched = res.playlists.first(where: { $0.id == curr.id }) {
                selectedPlaylist = matched
            } else {
                selectedPlaylist = res.playlists.first
            }
        } catch {
            guard !Task.isCancelled else { return }
            appState.showToast("Không tải được danh sách Plex Playlists")
        }
    }

    private func loadSelectedPlaylistDetail() async {
        guard let pl = selectedPlaylist, appState.serverReady else {
            detail = nil
            return
        }
        if detail?.playlist.id != pl.id {
            detail = nil
        }
        loadingItems = true
        defer { loadingItems = false }
        do {
            let res = try await APIClient.shared.fetchPlaylistDetail(serverId: pl.serverId, playlistId: pl.ratingKey)
            guard !Task.isCancelled else { return }
            detail = res
        } catch {
            guard !Task.isCancelled else { return }
            detail = nil
            appState.showToast("Không đọc được các mục trong Playlist “\(pl.title)”")
        }
    }

    private func playPlaylistItem(_ item: PlexPlaylistItem, fallbackServerId: String) {
        let sid = (item.serverId?.isEmpty == false ? item.serverId : nil)
            ?? item.availability.primary?.serverId
            ?? fallbackServerId
        let rk = (item.ratingKey?.isEmpty == false ? item.ratingKey : nil)
            ?? item.availability.primary?.ratingKey

        guard !sid.isEmpty, let rk, !rk.isEmpty else {
            appState.showToast("Không tìm thấy nguồn phát cho mục này")
            return
        }
        Task {
            await appState.startPlayback(serverId: sid, ratingKey: rk, startFromZero: false)
        }
    }

    private func removeItem(_ item: PlexPlaylistItem, from playlist: PlexPlaylist) async {
        guard !playlist.smart, !item.playlistItemId.isEmpty else { return }
        removingItemId = item.playlistItemId
        defer { removingItemId = nil }
        do {
            let res = try await APIClient.shared.removePlaylistItem(
                serverId: playlist.serverId,
                playlistId: playlist.ratingKey,
                playlistItemId: item.playlistItemId
            )
            if res.ok == true {
                if let current = detail {
                    let remaining = current.items.filter { $0.playlistItemId != item.playlistItemId }
                    detail = PlexPlaylistDetail(playlist: current.playlist, items: remaining)
                }
                appState.showToast("Đã gỡ “\(item.title)” khỏi Playlist “\(playlist.title)”")
                await loadPlaylists(refresh: true)
            } else {
                appState.showToast(res.error ?? "Không thể gỡ mục khỏi Playlist")
            }
        } catch {
            appState.showToast("Không thể gỡ mục khỏi Playlist: \(error.localizedDescription)")
        }
    }

    private func confirmDeletePlaylist(_ playlist: PlexPlaylist) async {
        playlistToDelete = nil
        guard !playlist.smart else {
            appState.showToast("Không thể xoá Smart Playlist từ đây")
            return
        }
        deletingPlaylist = true
        defer { deletingPlaylist = false }
        do {
            let res = try await APIClient.shared.deletePlaylist(
                serverId: playlist.serverId,
                playlistId: playlist.ratingKey
            )
            if res.ok == true {
                appState.showToast("Đã xoá Playlist “\(playlist.title)” trên \(playlist.serverName)")
                selectedPlaylist = nil
                detail = nil
                await loadPlaylists(refresh: true)
            } else {
                appState.showToast(res.error ?? "Không thể xoá Playlist trên Plex")
            }
        } catch {
            appState.showToast("Không thể xoá Playlist trên Plex: \(error.localizedDescription)")
        }
    }
}
