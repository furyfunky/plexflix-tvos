import SwiftUI

struct DetailView: View {
    let initialItem: MediaCardItem
    let onClose: () -> Void

    @EnvironmentObject var appState: AppState

    @State private var detailItem: MediaCardItem
    @State private var similar: [MediaCardItem] = []
    @State private var selectedSource: MediaSource?
    /// "Phụ đề & thuyết minh" per source (key: serverId:ratingKey), shown in the info box.
    @State private var sourceLangs: [String: SourceLangs] = [:]
    @State private var seasons: [SeasonItem] = []
    @State private var selectedSeasonIdx: Int = 0
    @State private var loadingDetail: Bool = false
    @State private var loadingSeasons: Bool = false
    @State private var inWatchlist: Bool
    @State private var isWatched: Bool
    @State private var clearedResumeOffset: Bool = false
    @State private var lastFetchedDetailId: String = ""
    @State private var seedServerId: String?
    @State private var seedSeasonNum: Int?

    // Playlist sheet state
    @State private var showPlaylistSheet: Bool = false
    @State private var playlists: [PlexPlaylist] = []
    @State private var loadingPlaylists: Bool = false
    @State private var busyPlaylist: Bool = false
    @State private var newPlaylistTitle: String = ""

    private enum DetailFocus: Hashable {
        case primaryAction
        case closeButton
    }

    @FocusState private var focusedControl: DetailFocus?

    init(initialItem: MediaCardItem, onClose: @escaping () -> Void) {
        self.initialItem = initialItem
        self.onClose = onClose
        _detailItem = State(initialValue: initialItem)
        _selectedSource = State(initialValue: initialItem.availability.primary ?? initialItem.availability.sources.first)
        _inWatchlist = State(initialValue: initialItem.inWatchlist == true)
        _isWatched = State(initialValue: initialItem.watched == true)
        _seedServerId = State(initialValue: (initialItem.serverId?.isEmpty == false ? initialItem.serverId : nil) ?? initialItem.availability.primary?.serverId)
        _seedSeasonNum = State(initialValue: initialItem.seasonNum)
    }

    // MARK: - Computed Helpers

    private var sources: [MediaSource] {
        detailItem.availability.sources
    }

    private var currentSeason: SeasonItem? {
        guard seasons.indices.contains(selectedSeasonIdx) else { return seasons.first }
        return seasons[selectedSeasonIdx]
    }

    private static func bestInProgressEpisode(in episodes: [EpisodeItem]) -> EpisodeItem? {
        let candidates = episodes.filter { $0.viewOffsetMs >= 5_000 }
        return candidates.max { lhs, rhs in
            let lhsUnwatched = (lhs.viewCount ?? 0) == 0 ? 1 : 0
            let rhsUnwatched = (rhs.viewCount ?? 0) == 0 ? 1 : 0
            if lhsUnwatched != rhsUnwatched { return lhsUnwatched < rhsUnwatched }

            let lhsTs = lhs.lastViewedAt ?? 0
            let rhsTs = rhs.lastViewedAt ?? 0
            if lhsTs != rhsTs { return lhsTs < rhsTs }

            if lhs.seasonNum != rhs.seasonNum { return lhs.seasonNum < rhs.seasonNum }
            return lhs.episodeNum < rhs.episodeNum
        }
    }

    private var activeInProgressEpisode: EpisodeItem? {
        let allEpisodes = seasons.flatMap { $0.episodes }
        if let best = Self.bestInProgressEpisode(in: allEpisodes) {
            return best
        }
        return nil
    }

    private var nextUnwatchedEpisode: EpisodeItem? {
        if let ep = currentSeason?.episodes.first(where: { !$0.watched }) {
            return ep
        }
        for season in seasons {
            if let ep = season.episodes.first(where: { !$0.watched }) {
                return ep
            }
        }
        return currentSeason?.episodes.first ?? seasons.first?.episodes.first
    }

    private var resumeMs: Int64 {
        if clearedResumeOffset { return 0 }
        if detailItem.isShow {
            if let ep = activeInProgressEpisode {
                return ep.viewOffsetMs
            }
            if !seasons.isEmpty {
                return 0
            }
        }
        if let srcOffset = selectedSource?.viewOffsetMs, srcOffset > 0 {
            return srcOffset
        }
        return detailItem.viewOffsetMs ?? 0
    }

    private var hasResume: Bool {
        resumeMs >= 5_000
    }

    private var isOnNas: Bool {
        sources.contains(where: { $0.isFunkyNas })
    }

    private var ser7Status: String {
        appState.capabilities?.ser7.status ?? "offline"
    }

    private var seasonFetchKey: String {
        guard detailItem.isShow, let src = selectedSource else { return "" }
        let showKey = (src.showRatingKey?.isEmpty == false) ? src.showRatingKey! : src.ratingKey
        return "\(src.serverId):\(showKey)"
    }

    private var activeJobForTitle: MediaJob? {
        var targetKeys = Set<String>()
        if let rk = selectedSource?.ratingKey, !rk.isEmpty { targetKeys.insert(rk) }
        if let srk = selectedSource?.showRatingKey, !srk.isEmpty { targetKeys.insert(srk) }
        if let rk = detailItem.ratingKey, !rk.isEmpty { targetKeys.insert(rk) }
        if let srk = detailItem.showRatingKey, !srk.isEmpty { targetKeys.insert(srk) }
        for s in sources {
            if !s.ratingKey.isEmpty { targetKeys.insert(s.ratingKey) }
            if let srk = s.showRatingKey, !srk.isEmpty { targetKeys.insert(srk) }
        }
        let normTitle = detailItem.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        return appState.jobs.first { job in
            guard job.isActive else { return false }
            if !job.sourceRatingKey.isEmpty && targetKeys.contains(job.sourceRatingKey) {
                return true
            }
            if !normTitle.isEmpty && job.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == normTitle {
                if detailItem.year == 0 || job.year == 0 || detailItem.year == job.year {
                    return true
                }
            }
            return false
        }
    }

    // MARK: - Body

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 36) {
                    heroBackdropSection
                        .id("detail-top")

                    VStack(alignment: .leading, spacing: 34) {
                        if let activeJob = activeJobForTitle {
                            activeJobRibbon(activeJob)
                        }

                        sourceSelectorSection

                        metadataGridSection

                        if detailItem.isShow, selectedSource != nil {
                            seasonsAndEpisodesSection
                        }

                        if !castPeople.isEmpty {
                            castAndCrewSection
                        }

                        if !similar.isEmpty {
                            similarSection(scrollProxy: proxy)
                        }
                    }
                    .padding(.horizontal, 68)
                    .padding(.bottom, 80)
                }
            }
            .background(PFTheme.bg.ignoresSafeArea())
        }
        .onExitCommand {
            onClose()
        }
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                focusedControl = .primaryAction
            }
        }
        .task(id: detailItem.id) {
            await loadDetailIfNeeded()
        }
        .task(id: seasonFetchKey) {
            await loadSeasonsForSelectedSource()
        }
        .task(id: sourceLangsTaskKey) {
            await loadSourceLangs()
        }
        .onChange(of: initialItem.id) { _, _ in
            navigateInPlace(to: initialItem)
        }
        .onChange(of: appState.playbackRefreshSeq) { _, _ in
            Task {
                // Allow Plex /:/timeline stopped request to commit before refreshing episodes & detail
                try? await Task.sleep(nanoseconds: 500_000_000)
                await reloadAfterPlayback()
            }
        }
        .onChange(of: appState.selectedPerson) { oldVal, newVal in
            if oldVal != nil && newVal == nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                    focusedControl = .primaryAction
                }
            }
        }
        .sheet(isPresented: $showPlaylistSheet) {
            playlistSheetContent
        }
    }

    // MARK: - Hero Backdrop Section

    private var heroBackdropSection: some View {
        ZStack(alignment: .bottomLeading) {
            // Backdrop artwork
            CachedAsyncImage(
                urlString: !detailItem.backdrop.isEmpty ? detailItem.backdrop : detailItem.poster,
                maxPixelSize: 1920,
                contentMode: .fill
            ) {
                PFTheme.posterFallback
            }
            .frame(maxWidth: .infinity)
            .frame(height: 520)
            .clipped()

            // Cinema scrim gradients
            LinearGradient(
                stops: [
                    .init(color: PFTheme.bg.opacity(0.25), location: 0.0),
                    .init(color: PFTheme.bg.opacity(0.52), location: 0.45),
                    .init(color: PFTheme.bg.opacity(0.94), location: 0.84),
                    .init(color: PFTheme.bg, location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            LinearGradient(
                colors: [PFTheme.bg.opacity(0.86), PFTheme.bg.opacity(0.35), Color.clear],
                startPoint: .leading,
                endPoint: .trailing
            )

            // Top-right close button
            VStack {
                HStack {
                    Spacer()
                    Button {
                        onClose()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 24, weight: .semibold))
                            Text("Đóng")
                                .font(.system(size: 20, weight: .semibold))
                        }
                    }
                    .buttonStyle(CinemaGlassButtonStyle(tint: PFTheme.textPrimary, cornerRadius: 24, horizontalPadding: 22, verticalPadding: 12))
                    .focused($focusedControl, equals: .closeButton)
                }
                .padding(.top, 44)
                .padding(.horizontal, 68)
                Spacer()
            }

            // Hero info & 3-zone action bar
            VStack(alignment: .leading, spacing: 14) {
                heroBadgesRow

                Text(detailItem.title)
                    .font(.system(size: 50, weight: .heavy))
                    .foregroundColor(PFTheme.textPrimary)
                    .lineLimit(2)
                    .shadow(color: .black.opacity(0.65), radius: 10, y: 4)

                if let orig = detailItem.originalTitle, !orig.isEmpty, orig != detailItem.title {
                    Text(orig)
                        .font(.system(size: 22, weight: .medium))
                        .foregroundColor(PFTheme.textMuted)
                        .lineLimit(1)
                }

                studioActionBar
                    .padding(.top, 10)
            }
            .padding(.horizontal, 68)
            .padding(.bottom, 32)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 520)
    }

    private var heroBadgesRow: some View {
        HStack(spacing: 12) {
            if detailItem.availability.available {
                badgePill(
                    text: "Có sẵn",
                    icon: "checkmark.circle.fill",
                    iconColor: PFTheme.green,
                    fg: PFTheme.textPrimary,
                    bg: Color.white.opacity(0.10),
                    border: Color.white.opacity(0.18)
                )
                if let activeSrc = selectedSource ?? sources.first {
                    let srcLabel: String = {
                        if let sec = activeSrc.sectionTitle, !sec.isEmpty {
                            return "\(activeSrc.serverName) · \(sec)"
                        }
                        return activeSrc.serverName
                    }()
                    badgePill(
                        text: srcLabel,
                        icon: "server.rack",
                        iconColor: PFTheme.accent,
                        fg: PFTheme.textPrimary,
                        bg: Color.white.opacity(0.09),
                        border: Color.white.opacity(0.16)
                    )
                }
            } else {
                badgePill(
                    text: "Chưa có",
                    icon: "clock.fill",
                    iconColor: PFTheme.amber,
                    fg: PFTheme.textSecondary,
                    bg: Color.white.opacity(0.08),
                    border: Color.white.opacity(0.16)
                )
            }

            if detailItem.availability.is4k {
                badgePill(
                    text: detailItem.availability.isHdr == true ? "4K HDR" : "4K",
                    icon: nil,
                    fg: PFTheme.gold,
                    bg: Color.white.opacity(0.10),
                    border: PFTheme.gold.opacity(0.42)
                )
            }

            if detailItem.effectiveRating > 0 {
                badgePill(
                    text: String(format: "%.1f", detailItem.effectiveRating),
                    icon: "star.fill",
                    iconColor: PFTheme.gold,
                    fg: PFTheme.textPrimary,
                    bg: Color.white.opacity(0.09),
                    border: Color.white.opacity(0.16)
                )
            }

            if detailItem.year > 0 {
                metaBadge(String(detailItem.year))
            }

            let dur = PFFormat.duration(detailItem.durationMs)
            if !dur.isEmpty {
                metaBadge(dur)
            }

            if let cr = detailItem.contentRating, !cr.isEmpty {
                metaBadge(cr)
            }

            if loadingDetail {
                ProgressView()
                    .scaleEffect(0.8)
                    .padding(.leading, 6)
            }
        }
    }

    // MARK: - 3-Zone Studio Action Bar

    private var studioActionBar: some View {
        HStack(spacing: 22) {
            // Zone 1: Primary Playback or Watchlist CTA
            HStack(spacing: 14) {
                if let src = selectedSource {
                    let targetEp: EpisodeItem? = detailItem.isShow
                        ? (activeInProgressEpisode ?? nextUnwatchedEpisode)
                        : nil
                    let targetServerId = targetEp?.serverId ?? src.serverId
                    let fallbackShowKey = (src.showRatingKey?.isEmpty == false) ? src.showRatingKey! : src.ratingKey
                    let targetRatingKey = targetEp?.ratingKey ?? (detailItem.isShow ? fallbackShowKey : src.ratingKey)
                    let primaryLabel: String = {
                        if hasResume {
                            let clock = PFFormat.clock(Double(resumeMs) / 1000.0)
                            if let ep = activeInProgressEpisode {
                                return "Tiếp tục T\(ep.episodeNum) (\(clock))"
                            }
                            return "Tiếp tục (\(clock))"
                        }
                        if let ep = targetEp, detailItem.isShow {
                            return "Phát Tập \(ep.episodeNum)"
                        }
                        return "Phát"
                    }()
                    Button {
                        Task {
                            await appState.startPlayback(serverId: targetServerId, ratingKey: targetRatingKey, startFromZero: false)
                        }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 22, weight: .bold))
                            Text(primaryLabel)
                        }
                    }
                    .buttonStyle(CinemaPrimaryButtonStyle())
                    .focused($focusedControl, equals: .primaryAction)

                    if hasResume {
                        Button {
                            Task {
                                await appState.startPlayback(serverId: targetServerId, ratingKey: targetRatingKey, startFromZero: true)
                            }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "arrow.counterclockwise")
                                Text("Phát lại")
                            }
                        }
                        .buttonStyle(CinemaGlassButtonStyle(tint: PFTheme.textPrimary))
                    }
                } else {
                    Button {
                        Task { await handleToggleWatchlist() }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: inWatchlist ? "checkmark" : "bookmark.fill")
                            Text(inWatchlist ? "Đã lưu" : "Lưu Watchlist")
                        }
                    }
                    .buttonStyle(CinemaPrimaryButtonStyle())
                    .focused($focusedControl, equals: .primaryAction)
                }
            }

            if let src = selectedSource {
                actionDivider

                // Zone 2: Quick toggles (Watchlist, Playlist, Watched, Dismiss)
                HStack(spacing: 12) {
                    Button {
                        Task { await handleToggleWatchlist() }
                    } label: {
                        Image(systemName: inWatchlist ? "checkmark" : "bookmark")
                            .font(.system(size: 22, weight: .semibold))
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(
                        CinemaGlassButtonStyle(
                            tint: inWatchlist ? PFTheme.gold : PFTheme.textPrimary,
                            isSelected: inWatchlist,
                            activeFill: Color.white.opacity(0.16),
                            cornerRadius: 14,
                            horizontalPadding: 18,
                            verticalPadding: 15
                        )
                    )

                    Button {
                        openPlaylistSheet()
                    } label: {
                        Image(systemName: "text.badge.plus")
                            .font(.system(size: 22, weight: .semibold))
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(
                        CinemaGlassButtonStyle(
                            tint: PFTheme.textPrimary,
                            cornerRadius: 14,
                            horizontalPadding: 18,
                            verticalPadding: 15
                        )
                    )

                    Button {
                        Task { await handleToggleWatched(source: src) }
                    } label: {
                        Image(systemName: isWatched ? "eye.slash" : "eye")
                            .font(.system(size: 22, weight: .semibold))
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(
                        CinemaGlassButtonStyle(
                            tint: isWatched ? PFTheme.green : PFTheme.textPrimary,
                            isSelected: isWatched,
                            activeFill: Color.white.opacity(0.16),
                            cornerRadius: 14,
                            horizontalPadding: 18,
                            verticalPadding: 15
                        )
                    )

                    Button {
                        let target = detailItem
                        onClose()
                        Task { await appState.dismissRecommendation(target) }
                    } label: {
                        Image(systemName: "hand.thumbsdown")
                            .font(.system(size: 22, weight: .semibold))
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(
                        CinemaGlassButtonStyle(
                            tint: PFTheme.textSecondary,
                            cornerRadius: 14,
                            horizontalPadding: 18,
                            verticalPadding: 15
                        )
                    )
                    .accessibilityLabel("Ẩn khỏi Dành cho bạn")
                }

                actionDivider

                // Zone 3: Studio Pills (NAS Download & Ser7 Voiceover — calm frosted glass)
                HStack(spacing: 14) {
                    Button {
                        openJobSheet(mode: "download", source: src, seasonNum: currentSeason?.seasonNum, episode: nil)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: isOnNas ? "checkmark.circle.fill" : "arrow.down.circle.fill")
                                .font(.system(size: 22, weight: .semibold))
                                .foregroundColor(isOnNas ? PFTheme.green : PFTheme.nas)
                            Text(isOnNas ? "Trên NAS" : "Tải NAS")
                        }
                    }
                    .buttonStyle(
                        CinemaGlassButtonStyle(
                            tint: PFTheme.textPrimary,
                            isSelected: isOnNas,
                            activeFill: Color.white.opacity(0.14),
                            cornerRadius: 14,
                            horizontalPadding: 22,
                            verticalPadding: 15
                        )
                    )

                    Button {
                        openJobSheet(mode: "voiceover", source: src, seasonNum: currentSeason?.seasonNum, episode: nil)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "mic.fill")
                                .font(.system(size: 22, weight: .semibold))
                                .foregroundColor(PFTheme.dub)
                            Text("Thuyết minh")
                            Circle()
                                .fill(ser7DotColor)
                                .frame(width: 9, height: 9)
                        }
                    }
                    .buttonStyle(
                        CinemaGlassButtonStyle(
                            tint: PFTheme.textPrimary,
                            cornerRadius: 14,
                            horizontalPadding: 22,
                            verticalPadding: 15
                        )
                    )
                }
            }
        }
        .focusSection()
    }

    private var actionDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.14))
            .frame(width: 1.5, height: 34)
    }

    private var ser7DotColor: Color {
        switch ser7Status {
        case "ready": return PFTheme.green
        case "busy": return PFTheme.amber
        default: return PFTheme.textDim
        }
    }

    // MARK: - Inline Active Job Progress Ribbon

    private func activeJobRibbon(_ job: MediaJob) -> some View {
        let accentColor: Color = job.kind == "download" ? PFTheme.nas : PFTheme.dub
        let pct = max(4.0, min(100.0, job.progressPct.isFinite ? job.progressPct : 0))

        return HStack(spacing: 24) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(accentColor.opacity(0.18))
                    .frame(width: 54, height: 54)
                Image(systemName: job.kind == "download" ? "arrow.down.circle.fill" : "mic.fill")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundColor(accentColor)
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Text(job.phaseLabel.isEmpty ? "Đang xử lý tác vụ" : job.phaseLabel)
                        .font(.system(size: 22, weight: .bold))
                        .foregroundColor(PFTheme.textPrimary)

                    if !job.currentItemLabel.isEmpty {
                        Text("· \(job.currentItemLabel)")
                            .font(.system(size: 20, weight: .medium))
                            .foregroundColor(PFTheme.textSecondary)
                            .lineLimit(1)
                    }

                    Spacer()

                    Text("\(Int(job.progressPct.rounded()))%")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundColor(accentColor)
                }

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.white.opacity(0.10))
                        Capsule()
                            .fill(job.kind == "combo" ? AnyShapeStyle(PFTheme.comboGradient) : AnyShapeStyle(accentColor))
                            .frame(width: max(12, geo.size.width * CGFloat(pct / 100.0)))
                    }
                }
                .frame(height: 10)
            }

            Button {
                onClose()
                appState.selectSection(.tasks)
            } label: {
                HStack(spacing: 8) {
                    Text("Xem tiến độ")
                    Image(systemName: "arrow.right")
                }
            }
            .buttonStyle(CinemaGlassButtonStyle(tint: accentColor, cornerRadius: 12, horizontalPadding: 20, verticalPadding: 12))
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 18)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(accentColor.opacity(0.08))
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(accentColor.opacity(0.40), lineWidth: 1.5)
        )
        .focusSection()
    }

    // MARK: - Multi-Server Source Selector

    @ViewBuilder
    private var sourceSelectorSection: some View {
        if detailItem.availability.available && !sources.isEmpty {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 10) {
                    Image(systemName: "server.rack")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundColor(PFTheme.textMuted)
                    Text(sources.count > 1 ? "Chọn nguồn (\(sources.count))" : "Nguồn phát")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundColor(PFTheme.textPrimary)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        ForEach(sources) { src in
                            let isSel = selectedSource?.id == src.id
                            Button {
                                selectedSource = src
                                clearedResumeOffset = false
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: isSel ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 17, weight: .semibold))
                                        .foregroundColor(isSel ? PFTheme.green : PFTheme.textMuted)
                                    Text(src.serverName)
                                        .font(.system(size: 20, weight: .bold))

                                    if let sec = src.sectionTitle, !sec.isEmpty {
                                        Text("· \(sec)")
                                            .font(.system(size: 18, weight: .medium))
                                            .opacity(0.78)
                                    }

                                    if let res = src.resolution, !res.isEmpty {
                                        Text(src.isHdr == true ? "\(res.uppercased()) HDR" : res.uppercased())
                                            .font(.system(size: 14, weight: .bold))
                                            .foregroundColor(PFTheme.gold)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3)
                                            .background(Capsule().fill(Color.white.opacity(0.10)))
                                            .overlay(Capsule().strokeBorder(PFTheme.gold.opacity(0.42), lineWidth: 1))
                                    } else if src.is4k == true {
                                        Text(src.isHdr == true ? "4K HDR" : "4K")
                                            .font(.system(size: 14, weight: .bold))
                                            .foregroundColor(PFTheme.gold)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3)
                                            .background(Capsule().fill(Color.white.opacity(0.10)))
                                            .overlay(Capsule().strokeBorder(PFTheme.gold.opacity(0.42), lineWidth: 1))
                                    }
                                }
                            }
                            .buttonStyle(CinemaChipButtonStyle(isSelected: isSel))
                        }
                    }
                    .padding(.vertical, 10)
                    .padding(.horizontal, 6)
                }
            }
            .padding(24)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(PFTheme.bgElevated)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(PFTheme.border, lineWidth: 1)
            )
            .focusSection()
        } else if !detailItem.availability.available {
            HStack(spacing: 14) {
                Image(systemName: "clock.fill")
                    .font(.system(size: 22))
                    .foregroundColor(PFTheme.amber)
                Text("Chưa có trong thư viện Plex — bấm Lưu Watchlist để theo dõi khi phim về server.")
                    .font(.system(size: 21, weight: .medium))
                    .foregroundColor(PFTheme.amber)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(PFTheme.amber.opacity(0.10))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(PFTheme.amber.opacity(0.35), lineWidth: 1.2)
            )
        }
    }

    // MARK: - 2-Column Metadata Grid

    private var metadataGridSection: some View {
        HStack(alignment: .top, spacing: 48) {
            // Left column (~2/3): Tagline + Full Summary
            VStack(alignment: .leading, spacing: 14) {
                if let tagline = detailItem.tagline, !tagline.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("“\(tagline)”")
                        .font(.system(size: 24, weight: .semibold).italic())
                        .foregroundColor(PFTheme.gold)
                }

                Text(detailItem.summary.isEmpty ? "Chưa có mô tả chi tiết cho phim này." : detailItem.summary)
                    .font(.system(size: 23, weight: .regular))
                    .foregroundColor(PFTheme.textSecondary)
                    .lineSpacing(8)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Right column (~1/3): Credits & Details
            if hasRightMetadata {
                VStack(alignment: .leading, spacing: 14) {
                    if let langs = sourceLangsRowValue {
                        metadataRow(label: "Phụ đề & thuyết minh", value: langs)
                    }
                    if let genres = detailItem.genres, !genres.isEmpty {
                        metadataRow(label: "Thể loại", value: genres.joined(separator: ", "))
                    }
                    if let countries = detailItem.countries, !countries.isEmpty {
                        metadataRow(label: "Quốc gia", value: countries.joined(separator: ", "))
                    }
                    if let directors = detailItem.directors, !directors.isEmpty {
                        metadataRow(label: "Đạo diễn", value: directors.joined(separator: ", "))
                    }
                    if castPeople.isEmpty, let cast = detailItem.cast, !cast.isEmpty {
                        metadataRow(label: "Diễn viên", value: Array(cast.prefix(6)).joined(separator: ", "))
                    }
                    if let studio = detailItem.studio, !studio.isEmpty {
                        metadataRow(label: "Hãng phim", value: studio)
                    }
                    if let imdb = detailItem.imdbId, !imdb.isEmpty {
                        metadataRow(label: "IMDb", value: imdb)
                    }
                }
                .padding(24)
                .frame(width: 520, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(PFTheme.bgElevated)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(PFTheme.border, lineWidth: 1)
                )
            }
        }
    }

    private var hasRightMetadata: Bool {
        sourceLangsRowValue != nil
            || !(detailItem.genres ?? []).isEmpty
            || !(detailItem.countries ?? []).isEmpty
            || !(detailItem.directors ?? []).isEmpty
            || !(detailItem.cast ?? []).isEmpty
            || !(detailItem.studio ?? "").isEmpty
            || !(detailItem.imdbId ?? "").isEmpty
    }

    // MARK: - Per-source subtitles / Vietnamese audio ("Phụ đề & thuyết minh")

    private func sourceLangKey(_ src: MediaSource) -> String {
        let showKey = (src.showRatingKey?.isEmpty == false) ? src.showRatingKey! : src.ratingKey
        return "\(src.serverId):\(detailItem.isShow ? showKey : src.ratingKey)"
    }

    private var sourceLangsTaskKey: String {
        sources.prefix(8).map { sourceLangKey($0) }.joined(separator: "|")
    }

    private var sourceLangsRowValue: String? {
        guard detailItem.availability.available, let src = selectedSource ?? sources.first else { return nil }
        guard let info = sourceLangs[sourceLangKey(src)] else { return "Đang kiểm tra…" }
        if info.ok {
            return info.scopeNote.isEmpty ? info.label : "\(info.label) (\(info.scopeNote))"
        }
        return info.error.isEmpty ? "Không kiểm tra được" : info.error
    }

    /// The source on screen first, the others 0.4 s later (slow shared servers answer in turn).
    private func loadSourceLangs() async {
        let mediaType = detailItem.isShow ? "show" : ""
        let firstKey = (selectedSource ?? sources.first).map { sourceLangKey($0) } ?? ""
        let pending = sources.prefix(8)
            .map { src -> (serverId: String, ratingKey: String, key: String) in
                let showKey = (src.showRatingKey?.isEmpty == false) ? src.showRatingKey! : src.ratingKey
                return (src.serverId, detailItem.isShow ? showKey : src.ratingKey, sourceLangKey(src))
            }
            .filter { sourceLangs[$0.key] == nil }
            .sorted { $0.key == firstKey && $1.key != firstKey }
        guard !pending.isEmpty else { return }
        await withTaskGroup(of: (String, SourceLangs)?.self) { group in
            for (idx, src) in pending.enumerated() {
                group.addTask { () -> (String, SourceLangs)? in
                    if idx > 0 { try? await Task.sleep(nanoseconds: 400_000_000) }
                    // Cancelled (sources changed / view left): store nothing so the next run retries.
                    guard !Task.isCancelled else { return nil }
                    do {
                        let res = try await APIClient.shared.fetchSourceLangs(
                            serverId: src.serverId, ratingKey: src.ratingKey, mediaType: mediaType
                        )
                        return (src.key, res)
                    } catch {
                        return Task.isCancelled ? nil : (src.key, SourceLangs(ok: false))
                    }
                }
            }
            for await result in group {
                if let r = result {
                    sourceLangs[r.0] = r.1
                }
            }
        }
    }

    private func metadataRow(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(PFTheme.textDim)
                .textCase(.uppercase)
            Text(value)
                .font(.system(size: 20, weight: .medium))
                .foregroundColor(PFTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Seasons & Episodes Section (Horizontal Cinema Shelf for effortless downward scrolling)

    private var seasonsAndEpisodesSection: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 12) {
                Text("Danh sách tập")
                    .font(.system(size: 32, weight: .bold))
                    .foregroundColor(PFTheme.textPrimary)

                if sources.count > 1, let srcName = selectedSource?.serverName {
                    Text("· \(srcName)")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundColor(PFTheme.textMuted)
                }

                Spacer()

                Text("Giữ OK trên Season / Tập để đánh dấu đã xem, tải NAS, thuyết minh")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundColor(PFTheme.textDim)
            }

            if loadingSeasons {
                HStack(spacing: 14) {
                    ProgressView()
                    Text("Đang tải danh sách tập từ Plex...")
                        .font(.system(size: 22))
                        .foregroundColor(PFTheme.textMuted)
                }
                .padding(.vertical, 20)
            } else if !seasons.isEmpty {
                seasonTabsAndBulkBar

                if let activeSeason = currentSeason, let src = selectedSource {
                    let focusEpId = preferredScrollEpisodeId(in: activeSeason)
                    ScrollViewReader { epProxy in
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(alignment: .top, spacing: 26) {
                                ForEach(activeSeason.episodes) { ep in
                                    episodeCardView(episode: ep, source: src)
                                        .id(ep.id)
                                }
                            }
                            .padding(.vertical, 14)
                            .padding(.horizontal, 6)
                        }
                        .scrollClipDisabled()
                        .focusSection()
                        .onAppear {
                            if let targetId = focusEpId {
                                DispatchQueue.main.async {
                                    epProxy.scrollTo(targetId, anchor: .leading)
                                }
                            }
                        }
                        .onChange(of: selectedSeasonIdx) { _, _ in
                            if let season = currentSeason, let targetId = preferredScrollEpisodeId(in: season) {
                                DispatchQueue.main.async {
                                    withAnimation(.easeOut(duration: 0.2)) {
                                        epProxy.scrollTo(targetId, anchor: .leading)
                                    }
                                }
                            }
                        }
                    }
                }
            } else {
                Text("Không tải được danh sách tập từ server này.")
                    .font(.system(size: 21))
                    .foregroundColor(PFTheme.textMuted)
                    .padding(.vertical, 10)
            }
        }
    }

    private func preferredScrollEpisodeId(in season: SeasonItem) -> String? {
        if let inProgress = Self.bestInProgressEpisode(in: season.episodes) {
            return inProgress.id
        }
        if let epNum = initialItem.episodeNum,
           initialItem.seasonNum == season.seasonNum,
           let seeded = season.episodes.first(where: { $0.episodeNum == epNum }) {
            return seeded.id
        }
        if let firstUnwatched = season.episodes.first(where: { !$0.watched }) {
            return firstUnwatched.id
        }
        return season.episodes.first?.id
    }

    private var seasonTabsAndBulkBar: some View {
        HStack(alignment: .center, spacing: 20) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(Array(seasons.enumerated()), id: \.element.id) { idx, season in
                        let epCount = season.episodeCount > 0 ? season.episodeCount : season.episodes.count
                        let labelTitle = season.title.isEmpty ? "Season \(season.seasonNum)" : season.title
                        let chipLabel = season.allWatched
                            ? "✓ \(labelTitle) (\(epCount) tập)"
                            : "\(labelTitle) (\(epCount) tập)"
                        Button {
                            selectedSeasonIdx = idx
                        } label: {
                            Text(chipLabel)
                        }
                        .buttonStyle(CinemaChipButtonStyle(isSelected: idx == selectedSeasonIdx))
                        .contextMenu {
                            if let src = selectedSource {
                                if !season.ratingKey.isEmpty {
                                    if !season.allWatched {
                                        Button {
                                            Task { await handleSetSeasonWatched(season, source: src, watched: true) }
                                        } label: {
                                            Label("Đánh dấu đã xem cả \(labelTitle)", systemImage: "checkmark.circle.fill")
                                        }
                                    }
                                    if season.watchedCount > 0 || season.episodes.contains(where: { $0.viewOffsetMs >= 5_000 }) {
                                        Button {
                                            Task { await handleSetSeasonWatched(season, source: src, watched: false) }
                                        } label: {
                                            Label("Đánh dấu chưa xem cả \(labelTitle)", systemImage: "arrow.uturn.backward.circle")
                                        }
                                    }
                                }
                                Button {
                                    openJobSheet(mode: "download", source: src, seasonNum: season.seasonNum, episode: nil)
                                } label: {
                                    Label("Tải cả \(labelTitle) về NAS", systemImage: "arrow.down.circle.fill")
                                }
                                Button {
                                    openJobSheet(mode: "voiceover", source: src, seasonNum: season.seasonNum, episode: nil)
                                } label: {
                                    Label("Thuyết minh cả \(labelTitle)", systemImage: "mic.fill")
                                }
                            }
                        }
                    }
                }
                .padding(.vertical, 10)
                .padding(.horizontal, 4)
            }
            .scrollClipDisabled()

            if let season = currentSeason, let src = selectedSource {
                HStack(spacing: 12) {
                    Button {
                        openJobSheet(mode: "download", source: src, seasonNum: season.seasonNum, episode: nil)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.down.circle.fill")
                            Text("Tải Season")
                        }
                        .font(.system(size: 20, weight: .semibold))
                    }
                    .buttonStyle(
                        CinemaGlassButtonStyle(
                            tint: PFTheme.nas,
                            cornerRadius: 12,
                            horizontalPadding: 20,
                            verticalPadding: 12
                        )
                    )

                    Button {
                        openJobSheet(mode: "voiceover", source: src, seasonNum: season.seasonNum, episode: nil)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "mic.fill")
                            Text("Thuyết minh Season")
                        }
                        .font(.system(size: 20, weight: .semibold))
                    }
                    .buttonStyle(
                        CinemaGlassButtonStyle(
                            tint: PFTheme.dub,
                            cornerRadius: 12,
                            horizontalPadding: 20,
                            verticalPadding: 12
                        )
                    )
                }
            }
        }
        .focusSection()
    }

    private func episodeCardView(episode ep: EpisodeItem, source src: MediaSource) -> some View {
        let cardWidth: CGFloat = 388
        let thumbHeight: CGFloat = 218

        return Button {
            Task {
                await appState.startPlayback(serverId: ep.serverId, ratingKey: ep.ratingKey, startFromZero: false)
            }
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                // 16:9 Thumbnail + Episode Pill + 4K/Watched Badge + Play Icon + Progress Bar
                ZStack(alignment: .bottomLeading) {
                    CachedAsyncImage(
                        urlString: !ep.thumb.isEmpty ? ep.thumb : detailItem.backdrop,
                        maxPixelSize: 640,
                        contentMode: .fill
                    ) {
                        ZStack {
                            PFTheme.posterFallback
                            VStack(spacing: 6) {
                                Image(systemName: "film")
                                    .font(.system(size: 30))
                                    .foregroundColor(PFTheme.textDim)
                                Text(String(format: "E%02d", ep.episodeNum))
                                    .font(.system(size: 20, weight: .bold))
                                    .foregroundColor(PFTheme.textMuted)
                            }
                        }
                    }
                    .frame(width: cardWidth, height: thumbHeight)
                    .clipped()

                    // Subtle vignette for crisp badges
                    LinearGradient(
                        colors: [Color.black.opacity(0.45), Color.clear, Color.black.opacity(0.55)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(width: cardWidth, height: thumbHeight)

                    // Top badges row: Tập N left + 4K/Watched right
                    VStack {
                        HStack(spacing: 8) {
                            Text("Tập \(ep.episodeNum)")
                                .font(.system(size: 16, weight: .black))
                                .foregroundColor(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(Color.black.opacity(0.68), in: Capsule(style: .continuous))
                                .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 1))

                            Spacer()

                            if ep.is4k == true {
                                Text("4K")
                                    .font(.system(size: 13, weight: .heavy))
                                    .foregroundColor(PFTheme.gold)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Color.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(PFTheme.gold.opacity(0.45), lineWidth: 1))
                            }

                            if ep.watched {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 22, weight: .bold))
                                    .foregroundColor(PFTheme.green)
                                    .shadow(color: Color.black.opacity(0.7), radius: 6)
                            }
                        }
                        .padding(12)
                        Spacer()
                    }
                    .frame(width: cardWidth, height: thumbHeight)

                    // Centered Play Circle
                    ZStack {
                        Circle()
                            .fill(Color.black.opacity(0.56))
                            .frame(width: 54, height: 54)
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.36), lineWidth: 1.6))
                        Image(systemName: "play.fill")
                            .font(.system(size: 22, weight: .bold))
                            .foregroundColor(.white)
                            .offset(x: 2)
                    }
                    .frame(width: cardWidth, height: thumbHeight)

                    // Bottom Netflix-red resume bar (visible even for early partial progress >= 5s)
                    if ep.computedProgress > 0.002 {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Rectangle().fill(Color.white.opacity(0.24))
                                Rectangle()
                                    .fill(PFTheme.accent)
                                    .frame(width: max(14, geo.size.width * CGFloat(ep.computedProgress)))
                            }
                        }
                        .frame(height: 6)
                    }
                }
                .frame(width: cardWidth, height: thumbHeight)
                .clipped()

                // Compact Episode Info Block
                VStack(alignment: .leading, spacing: 6) {
                    Text(ep.displayHeading)
                        .font(.system(size: 21, weight: .bold))
                        .foregroundColor(PFTheme.textPrimary)
                        .lineLimit(1)

                    HStack(spacing: 8) {
                        let dur = PFFormat.duration(ep.durationMs)
                        if !dur.isEmpty {
                            Text(dur)
                        }
                        if ep.viewOffsetMs >= 5_000 {
                            Text("· Dở tại \(PFFormat.clock(Double(ep.viewOffsetMs) / 1000.0))")
                                .foregroundColor(PFTheme.accentHover)
                        } else if ep.watched {
                            Text("· Đã xem")
                                .foregroundColor(PFTheme.green)
                        }
                    }
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(PFTheme.textMuted)
                    .lineLimit(1)

                    if let sum = ep.summary, !sum.isEmpty {
                        Text(sum)
                            .font(.system(size: 17, weight: .regular))
                            .foregroundColor(PFTheme.textSecondary.opacity(0.84))
                            .lineLimit(2)
                            .frame(minHeight: 42, alignment: .topLeading)
                    } else {
                        Spacer().frame(height: 42)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .frame(width: cardWidth, alignment: .leading)
                .background(PFTheme.bgElevated)
            }
            .frame(width: cardWidth)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(PFTheme.border, lineWidth: 1)
            )
        }
        .buttonStyle(CinemaCardButtonStyle(cornerRadius: 16, focusScale: 1.04))
        .contextMenu {
            Button {
                Task {
                    await appState.startPlayback(serverId: ep.serverId, ratingKey: ep.ratingKey, startFromZero: false)
                }
            } label: {
                Label(ep.viewOffsetMs >= 5_000 ? "Tiếp tục xem Tập \(ep.episodeNum)" : "Phát Tập \(ep.episodeNum)", systemImage: "play.fill")
            }

            if ep.viewOffsetMs >= 5_000 || ep.watched {
                Button {
                    Task {
                        await appState.startPlayback(serverId: ep.serverId, ratingKey: ep.ratingKey, startFromZero: true)
                    }
                } label: {
                    Label("Phát từ đầu", systemImage: "arrow.counterclockwise")
                }
            }

            if !ep.watched {
                Button {
                    Task { await handleSetEpisodeWatched(ep, watched: true) }
                } label: {
                    Label("Đánh dấu đã xem Tập \(ep.episodeNum)", systemImage: "checkmark.circle.fill")
                }
            }

            if ep.watched || ep.viewOffsetMs >= 5_000 {
                Button {
                    Task { await handleSetEpisodeWatched(ep, watched: false) }
                } label: {
                    Label("Đánh dấu chưa xem Tập \(ep.episodeNum)", systemImage: "arrow.uturn.backward.circle")
                }
            }

            Button {
                openJobSheet(mode: "download", source: src, seasonNum: ep.seasonNum, episode: ep)
            } label: {
                Label("Tải Tập \(ep.episodeNum) về NAS", systemImage: "arrow.down.circle.fill")
            }

            Button {
                openJobSheet(mode: "voiceover", source: src, seasonNum: ep.seasonNum, episode: ep)
            } label: {
                Label("Tạo Thuyết minh Tập \(ep.episodeNum)", systemImage: "mic.fill")
            }
        }
    }

    // MARK: - Plex-Style Cast & Crew Carousel (Clickable -> PersonModalView)

    private var castPeople: [CastMember] {
        var out: [CastMember] = []
        var seen = Set<String>()

        let rawCast: [CastMember] = {
            if let details = detailItem.castDetails, !details.isEmpty {
                return details
            }
            return (detailItem.cast ?? []).map {
                CastMember(name: $0, role: nil, thumb: nil, tagKey: nil, kind: "actor")
            }
        }()
        for c in rawCast {
            let k = c.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !k.isEmpty, seen.insert(k).inserted else { continue }
            out.append(c)
        }

        let rawDirs: [CastMember] = {
            if let details = detailItem.directorsDetails, !details.isEmpty {
                return details
            }
            return (detailItem.directors ?? []).map {
                CastMember(name: $0, role: "Đạo diễn", thumb: nil, tagKey: nil, kind: "director")
            }
        }()
        for d in rawDirs {
            let k = d.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !k.isEmpty, seen.insert(k).inserted else { continue }
            out.append(
                CastMember(
                    name: d.name,
                    role: (d.role?.isEmpty == false) ? d.role : "Đạo diễn",
                    thumb: d.thumb,
                    tagKey: d.tagKey,
                    kind: "director"
                )
            )
        }
        return Array(out.prefix(22))
    }

    private var castAndCrewSection: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Diễn viên & Đạo diễn")
                .font(.system(size: 32, weight: .bold))
                .foregroundColor(PFTheme.textPrimary)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 26) {
                    ForEach(castPeople) { person in
                        Button {
                            appState.selectedPerson = person
                        } label: {
                            VStack(spacing: 12) {
                                ZStack {
                                    if let thumb = person.thumb, !thumb.isEmpty {
                                        CachedAsyncImage(urlString: thumb, maxPixelSize: 320, contentMode: .fill) {
                                            castInitialsBadge(person.name)
                                        }
                                    } else {
                                        castInitialsBadge(person.name)
                                    }
                                }
                                .frame(width: 146, height: 146)
                                .clipShape(Circle())
                                .overlay(Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 2))

                                VStack(spacing: 4) {
                                    Text(person.name)
                                        .font(.system(size: 20, weight: .bold))
                                        .foregroundColor(PFTheme.textPrimary)
                                        .lineLimit(1)

                                    if let role = person.role?.trimmingCharacters(in: .whitespacesAndNewlines), !role.isEmpty {
                                        Text(role)
                                            .font(.system(size: 16, weight: .medium))
                                            .foregroundColor(PFTheme.textMuted)
                                            .lineLimit(1)
                                    }
                                }
                                .frame(width: 168)
                            }
                            .padding(.vertical, 14)
                            .padding(.horizontal, 10)
                            .background(
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .fill(PFTheme.bgElevated.opacity(0.88))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .strokeBorder(PFTheme.border, lineWidth: 1)
                            )
                        }
                        .buttonStyle(CinemaCardButtonStyle(cornerRadius: 18, focusScale: 1.07))
                    }
                }
                .padding(.vertical, 22)
                .padding(.horizontal, 10)
            }
            .focusSection()
        }
    }

    private func castInitialsBadge(_ name: String) -> some View {
        let parts = name.trimmingCharacters(in: .whitespacesAndNewlines).split(whereSeparator: { $0.isWhitespace })
        let text: String = {
            guard let first = parts.first else { return "?" }
            if parts.count == 1 { return String(first.prefix(2)).uppercased() }
            return "\(first.prefix(1))\(parts.last?.prefix(1) ?? "")".uppercased()
        }()
        return ZStack {
            PFTheme.posterFallback
            Text(text)
                .font(.system(size: 46, weight: .black))
                .foregroundColor(PFTheme.textSecondary)
        }
    }

    // MARK: - Similar Recommendations

    private func similarSection(scrollProxy: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Phim tương tự đề xuất cho bạn")
                .font(.system(size: 32, weight: .bold))
                .foregroundColor(PFTheme.textPrimary)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 28) {
                    ForEach(similar) { sim in
                        MediaCardView(
                            item: sim,
                            isWide: false,
                            contextMode: .plain,
                            onPlayDirect: { appState.playPrimarySource(of: $0) },
                            onToggleWatchlist: { target in
                                Task { _ = await appState.toggleWatchlist(for: target) }
                            },
                            onToggleWatched: { target in
                                Task { await appState.toggleItemWatched(target) }
                            }
                        ) { selected in
                            navigateInPlace(to: selected)
                            withAnimation(.easeOut(duration: 0.35)) {
                                scrollProxy.scrollTo("detail-top", anchor: .top)
                            }
                        }
                    }
                }
                .padding(.vertical, 26)
                .padding(.horizontal, 10)
            }
            .focusSection()
        }
    }

    // MARK: - Playlist Sheet

    private var playlistSheetContent: some View {
        let serverPlaylists: [PlexPlaylist] = {
            guard let sid = selectedSource?.serverId else { return [] }
            return playlists.filter { $0.serverId == sid && !$0.smart }
        }()

        return ZStack {
            PFTheme.bgModal.ignoresSafeArea()

            VStack(alignment: .leading, spacing: 28) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Thêm vào Playlist Plex")
                            .font(.system(size: 36, weight: .heavy))
                            .foregroundColor(PFTheme.textPrimary)
                        if let src = selectedSource {
                            Text("\(detailItem.title) · Server \(src.serverName)")
                                .font(.system(size: 21, weight: .medium))
                                .foregroundColor(PFTheme.textMuted)
                        }
                    }
                    Spacer()
                    Button {
                        showPlaylistSheet = false
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "xmark")
                            Text("Đóng")
                        }
                    }
                    .buttonStyle(CinemaGlassButtonStyle(tint: PFTheme.textPrimary))
                }

                Divider().background(PFTheme.border)

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 26) {
                        if loadingPlaylists {
                            HStack(spacing: 14) {
                                ProgressView()
                                Text("Đang tải danh sách Playlist từ Plex...")
                                    .font(.system(size: 22))
                                    .foregroundColor(PFTheme.textMuted)
                            }
                            .padding(.vertical, 16)
                        } else if serverPlaylists.isEmpty {
                            Text("Chưa có Playlist thủ công nào trên server này — tạo nhanh bên dưới:")
                                .font(.system(size: 22))
                                .foregroundColor(PFTheme.textMuted)
                                .padding(.vertical, 8)
                        } else {
                            VStack(alignment: .leading, spacing: 14) {
                                Text("Chọn Playlist có sẵn")
                                    .font(.system(size: 22, weight: .bold))
                                    .foregroundColor(PFTheme.textSecondary)

                                LazyVStack(spacing: 12) {
                                    ForEach(serverPlaylists) { pl in
                                        Button {
                                            Task { await handleAddToPlaylist(pl) }
                                        } label: {
                                            HStack(spacing: 16) {
                                                Image(systemName: "text.badge.plus")
                                                    .font(.system(size: 22, weight: .bold))
                                                    .foregroundColor(PFTheme.plex)
                                                Text(pl.title)
                                                    .font(.system(size: 24, weight: .semibold))
                                                Spacer()
                                                Text("\(pl.leafCount) mục")
                                                    .font(.system(size: 20, weight: .medium))
                                                    .opacity(0.8)
                                            }
                                            .frame(maxWidth: .infinity)
                                        }
                                        .buttonStyle(CinemaGlassButtonStyle(tint: PFTheme.textPrimary))
                                        .disabled(busyPlaylist)
                                    }
                                }
                            }
                        }

                        // Create new playlist row
                        VStack(alignment: .leading, spacing: 14) {
                            Text("Tạo Playlist mới & thêm phim này")
                                .font(.system(size: 22, weight: .bold))
                                .foregroundColor(PFTheme.textSecondary)

                            HStack(spacing: 18) {
                                TextField("Tên Playlist mới...", text: $newPlaylistTitle)
                                    .font(.system(size: 24, weight: .medium))
                                    .foregroundColor(PFTheme.textPrimary)
                                    .frame(maxWidth: .infinity)

                                Button {
                                    Task { await handleCreatePlaylist() }
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: "plus.circle.fill")
                                        Text(busyPlaylist ? "Đang tạo..." : "Tạo & Thêm")
                                    }
                                }
                                .buttonStyle(CinemaPrimaryButtonStyle())
                                .disabled(busyPlaylist || newPlaylistTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                                .opacity(busyPlaylist || newPlaylistTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.5 : 1.0)
                            }
                        }
                        .padding(24)
                        .background(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .fill(PFTheme.bgElevated)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .strokeBorder(PFTheme.border, lineWidth: 1)
                        )
                    }
                    .padding(.vertical, 8)
                }
            }
            .padding(54)
        }
        .onExitCommand {
            showPlaylistSheet = false
        }
    }

    // MARK: - Badge Helpers

    private func badgePill(text: String, icon: String?, iconColor: Color? = nil, fg: Color, bg: Color, border: Color) -> some View {
        HStack(spacing: 6) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(iconColor ?? fg)
            }
            Text(text)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(fg)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 6)
        .background(Capsule().fill(bg))
        .overlay(Capsule().strokeBorder(border, lineWidth: 1))
    }

    private func metaBadge(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 16, weight: .bold))
            .foregroundColor(PFTheme.textSecondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Capsule().fill(Color.white.opacity(0.11)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
    }

    // MARK: - Actions & Networking

    private func navigateInPlace(to item: MediaCardItem) {
        lastFetchedDetailId = ""
        detailItem = item
        similar = []
        seasons = []
        selectedSeasonIdx = 0
        selectedSource = item.availability.primary ?? item.availability.sources.first
        seedServerId = (item.serverId?.isEmpty == false ? item.serverId : nil) ?? item.availability.primary?.serverId
        seedSeasonNum = item.seasonNum
        inWatchlist = item.inWatchlist == true
        isWatched = item.watched == true
        clearedResumeOffset = false
        showPlaylistSheet = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            focusedControl = .primaryAction
        }
    }

    private func loadDetailIfNeeded() async {
        let seed = detailItem
        guard lastFetchedDetailId != seed.id else { return }
        lastFetchedDetailId = seed.id
        loadingDetail = true

        do {
            let res = try await APIClient.shared.fetchDetail(for: seed)
            if Task.isCancelled { return }
            let enriched = res.item.merged(withFallback: seed)
            lastFetchedDetailId = enriched.id
            detailItem = enriched
            similar = res.similar
            inWatchlist = enriched.inWatchlist ?? inWatchlist
            isWatched = enriched.watched ?? isWatched

            let preferredServerId = seedServerId ?? selectedSource?.serverId
            if let currentId = selectedSource?.id,
               let exactMatch = enriched.availability.sources.first(where: { $0.id == currentId }) {
                selectedSource = exactMatch
            } else if let sid = preferredServerId, !sid.isEmpty,
                      let serverMatch = enriched.availability.sources.first(where: { $0.serverId == sid }) {
                selectedSource = serverMatch
            } else if let primary = enriched.availability.primary ?? enriched.availability.sources.first {
                selectedSource = primary
            }
        } catch {
            // Keep initial seed metadata gracefully
        }

        if !Task.isCancelled {
            loadingDetail = false
        }
    }

    private func loadSeasonsForSelectedSource() async {
        guard detailItem.isShow, let src = selectedSource else {
            seasons = []
            loadingSeasons = false
            return
        }
        let showKey = (src.showRatingKey?.isEmpty == false) ? src.showRatingKey! : src.ratingKey
        guard !showKey.isEmpty else {
            seasons = []
            return
        }
        loadingSeasons = true
        do {
            let res = try await APIClient.shared.fetchSeasons(serverId: src.serverId, showRatingKey: showKey)
            if !Task.isCancelled {
                seasons = res.seasons
                if let targetSeason = seedSeasonNum, targetSeason > 0,
                   let matchIdx = res.seasons.firstIndex(where: { $0.seasonNum == targetSeason }) {
                    selectedSeasonIdx = matchIdx
                } else {
                    selectedSeasonIdx = 0
                }
            }
        } catch {
            if !Task.isCancelled {
                seasons = []
            }
        }
        if !Task.isCancelled {
            loadingSeasons = false
        }
    }

    private func reloadSeasonsSilently() async {
        guard detailItem.isShow, let src = selectedSource else { return }
        let showKey = (src.showRatingKey?.isEmpty == false) ? src.showRatingKey! : src.ratingKey
        guard !showKey.isEmpty else { return }
        let prevSeasonNum = currentSeason?.seasonNum
        let prevIdx = selectedSeasonIdx
        do {
            let res = try await APIClient.shared.fetchSeasons(serverId: src.serverId, showRatingKey: showKey)
            if !Task.isCancelled {
                seasons = res.seasons
                if let prevSeasonNum,
                   let matchIdx = res.seasons.firstIndex(where: { $0.seasonNum == prevSeasonNum }) {
                    selectedSeasonIdx = matchIdx
                } else if res.seasons.indices.contains(prevIdx) {
                    selectedSeasonIdx = prevIdx
                } else {
                    selectedSeasonIdx = 0
                }
            }
        } catch {
            // Keep existing seasons list gracefully if silent refresh fails
        }
    }

    private func reloadAfterPlayback() async {
        clearedResumeOffset = false
        if detailItem.isShow {
            await reloadSeasonsSilently()
        }
        let seed = detailItem
        do {
            let res = try await APIClient.shared.fetchDetail(for: seed)
            if Task.isCancelled { return }
            let enriched = res.item.merged(withFallback: seed)
            detailItem = enriched
            isWatched = enriched.watched ?? isWatched
            if let currentId = selectedSource?.id,
               let exactMatch = enriched.availability.sources.first(where: { $0.id == currentId }) {
                selectedSource = exactMatch
            } else if let sid = selectedSource?.serverId,
                      let serverMatch = enriched.availability.sources.first(where: { $0.serverId == sid }) {
                selectedSource = serverMatch
            }
        } catch {
            // Keep existing detail gracefully
        }
    }

    private func handleToggleWatchlist() async {
        var payloadItem = detailItem
        payloadItem.inWatchlist = inWatchlist
        let updatedState = await appState.toggleWatchlist(for: payloadItem)
        inWatchlist = updatedState
        detailItem.inWatchlist = updatedState
    }

    private func handleToggleWatched(source: MediaSource) async {
        let nextWatched = !isWatched
        let targetKey = detailItem.isShow
            ? ((source.showRatingKey?.isEmpty == false) ? source.showRatingKey! : source.ratingKey)
            : source.ratingKey
        let msg = nextWatched
            ? "Đã đánh dấu đã xem “\(detailItem.title)”"
            : "Đã đánh dấu chưa xem “\(detailItem.title)”"
        let ok = await appState.markWatched(
            serverId: source.serverId,
            ratingKey: targetKey,
            watched: nextWatched,
            toastLabel: msg
        )
        if ok {
            isWatched = nextWatched
            clearedResumeOffset = true
            if detailItem.isShow {
                await reloadSeasonsSilently()
            }
        }
    }

    private func handleSetEpisodeWatched(_ ep: EpisodeItem, watched: Bool) async {
        let msg = watched
            ? "Đã đánh dấu đã xem Tập \(ep.episodeNum)"
            : "Đã đánh dấu chưa xem Tập \(ep.episodeNum)"
        let ok = await appState.markWatched(
            serverId: ep.serverId,
            ratingKey: ep.ratingKey,
            watched: watched,
            toastLabel: msg
        )
        if ok {
            clearedResumeOffset = false
            await reloadSeasonsSilently()
            if !seasons.isEmpty {
                isWatched = seasons.allSatisfy { $0.allWatched }
            }
        }
    }

    private func handleSetSeasonWatched(_ season: SeasonItem, source: MediaSource, watched: Bool) async {
        guard !season.ratingKey.isEmpty else { return }
        let labelTitle = season.title.isEmpty ? "Season \(season.seasonNum)" : season.title
        let msg = watched
            ? "Đã đánh dấu đã xem cả \(labelTitle)"
            : "Đã đánh dấu chưa xem cả \(labelTitle)"
        let ok = await appState.markWatched(
            serverId: source.serverId,
            ratingKey: season.ratingKey,
            watched: watched,
            toastLabel: msg
        )
        if ok {
            clearedResumeOffset = false
            await reloadSeasonsSilently()
            if !seasons.isEmpty {
                isWatched = seasons.allSatisfy { $0.allWatched }
            }
        }
    }

    private func openJobSheet(mode: String, source: MediaSource, seasonNum: Int?, episode: EpisodeItem?) {
        appState.activeJobSheet = JobSheetRequest(
            mode: mode,
            item: detailItem,
            source: source,
            seasons: seasons,
            initialSeasonNum: seasonNum,
            initialEpisode: episode
        )
    }

    private func openPlaylistSheet() {
        showPlaylistSheet = true
        loadingPlaylists = true
        Task {
            do {
                let res = try await APIClient.shared.fetchPlaylists(refresh: false)
                playlists = res.playlists
            } catch {
                playlists = []
            }
            loadingPlaylists = false
        }
    }

    private func handleAddToPlaylist(_ pl: PlexPlaylist) async {
        guard let src = selectedSource else { return }
        busyPlaylist = true
        defer { busyPlaylist = false }
        do {
            let res = try await APIClient.shared.addPlaylistItem(
                serverId: pl.serverId,
                playlistId: pl.ratingKey,
                ratingKey: src.ratingKey
            )
            if res.ok == true {
                appState.showToast("Đã thêm “\(detailItem.title)” vào Playlist “\(pl.title)” trên Plex")
                showPlaylistSheet = false
            } else {
                appState.showToast(res.error ?? "Không thể thêm vào Playlist")
            }
        } catch {
            appState.showToast("Lỗi khi thêm vào Plex Playlist: \(error.localizedDescription)")
        }
    }

    private func handleCreatePlaylist() async {
        let trimmed = newPlaylistTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let src = selectedSource, !trimmed.isEmpty else { return }
        busyPlaylist = true
        defer { busyPlaylist = false }
        do {
            let res = try await APIClient.shared.createPlaylist(
                serverId: src.serverId,
                title: trimmed,
                ratingKey: src.ratingKey
            )
            if res.ok == true {
                appState.showToast("Đã tạo Playlist “\(trimmed)” trên \(src.serverName) & đồng bộ về Plex!")
                newPlaylistTitle = ""
                showPlaylistSheet = false
            } else {
                appState.showToast(res.error ?? "Không thể tạo Playlist mới")
            }
        } catch {
            appState.showToast("Lỗi tạo Plex Playlist: \(error.localizedDescription)")
        }
    }
}
