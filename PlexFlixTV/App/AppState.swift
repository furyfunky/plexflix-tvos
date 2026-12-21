import SwiftUI
import Combine
import TVServices

struct PFToast: Identifiable, Equatable {
    let id = UUID()
    let message: String
    let actionLabel: String?
    let actionServerId: String?
    let actionRatingKey: String?
    let openTasks: Bool
}

@MainActor
final class AppState: ObservableObject {
    @Published var serverReady: Bool = false
    @Published var discoveringServer: Bool = true
    @Published var serverError: String? = nil
    @Published var activeServerURL: String = APIClient.shared.baseURL

    // Navigation & Filtering
    @Published var activeSection: AppSection = .forYou
    /// Query handed to the Search screen by `plexflix://search?q=…` (Siri/automation); consumed once.
    @Published var pendingSearchQuery: String? = nil
    @Published var availFilter: AvailFilter = .all
    @Published var sidebarExpanded: Bool = false
    @Published var contentFocusToken: Int = 0
    /// Bumped when Search is opened (side rail or deep link) so focus lands on its keyboard.
    @Published var searchFocusToken: Int = 0

    // Feed State + SWR Cache
    @Published var feed: HomeFeedResponse? = nil
    @Published var watchlistFeed: HomeFeedResponse? = nil
    @Published var loadingFeed: Bool = false

    // System, Status, Capabilities & Jobs
    @Published var status: AppStatus? = nil
    @Published var capabilities: SystemCapabilities? = nil
    @Published var jobs: [MediaJob] = []
    @Published var appSettings: AppSettings? = nil

    // Modals & Full-Screen Presentation
    @Published var selectedDetailItem: MediaCardItem? = nil
    @Published var selectedPerson: CastMember? = nil
    @Published var activeJobSheet: JobSheetRequest? = nil
    @Published var activePlayback: ActivePlaybackLaunch? = nil
    @Published var loadingPlayback: Bool = false
    @Published var showServerSetup: Bool = false
    @Published var exploreRefreshSeq: Int = 0
    @Published var playbackRefreshSeq: Int = 0

    // Toast
    @Published var toast: PFToast? = nil

    private var feedCache: [String: (Date, HomeFeedResponse)] = [:]
    private var prevJobStatuses: [String: String] = [:]
    private var pollingTask: Task<Void, Never>? = nil
    private var toastTask: Task<Void, Never>? = nil
    private var lastPlayerClosedAt: Date = .distantPast
    private var lastTopShelfNotifyAt: Date = .distantPast
    private var pendingDeepLink: URL? = nil
    private let snapshotKey = "plexflix_tvos_home_snapshot_v3"

    var hasActiveJobs: Bool {
        jobs.contains(where: { $0.isActive })
    }

    var activeJobProgressPct: Int {
        let active = jobs.filter { $0.isActive }
        guard !active.isEmpty else { return 0 }
        let avg = active.map { $0.progressPct }.reduce(0, +) / Double(active.count)
        return max(1, min(99, Int(avg.rounded())))
    }

    var activeJobIsVoiceoverOrCombo: Bool {
        jobs.contains(where: { $0.isActive && ($0.kind == "voiceover" || $0.kind == "combo") })
    }

    init() {
        hydrateSnapshot()
    }

    // MARK: - Startup & Server Discovery

    private var bootstrapRunning = false

    func bootstrap() async {
        guard !bootstrapRunning else { return }
        bootstrapRunning = true
        defer { bootstrapRunning = false }
        discoveringServer = true
        serverError = nil
        if let found = await APIClient.shared.autoDiscoverServer() {
            activeServerURL = found
            serverReady = true
            discoveringServer = false
            showServerSetup = false
            await refreshAllInitial()
            startBackgroundPolling()
            consumePendingDeepLinkIfNeeded()
            Task { await APIClient.shared.flushConnectionFailures() }
        } else {
            discoveringServer = false
            serverReady = false
            serverError = "Không tìm thấy máy chủ PlexFlix trong mạng LAN. Hãy nhập địa chỉ server."
            showServerSetup = true
        }
    }

    /// Coming back to the app (e.g. after the TV slept): if the last connection attempt failed,
    /// try again by itself instead of leaving the error / server setup screen up.
    func handleBecameActive() {
        if !serverReady {
            guard !discoveringServer else { return }
            Task { await bootstrap() }
        } else if feed == nil {
            Task { await loadCurrentFeed(force: true) }
        } else {
            Task { await APIClient.shared.flushConnectionFailures() }
        }
    }

    func connectToServer(_ rawURL: String) async -> Bool {
        let norm = APIClient.shared.normalizeBaseURL(rawURL)
        guard !norm.isEmpty else { return false }
        discoveringServer = true
        serverError = nil
        let ok = await APIClient.shared.probeServer(norm)
        discoveringServer = false
        if ok {
            APIClient.shared.setActiveServerURL(norm)
            activeServerURL = norm
            serverReady = true
            showServerSetup = false
            feedCache.removeAll()
            await refreshAllInitial()
            startBackgroundPolling()
            showToast("Đã kết nối tới \(norm)")
            return true
        } else {
            serverError = "Không kết nối được tới \(norm)"
            return false
        }
    }

    private func refreshAllInitial() async {
        async let f: Void = loadCurrentFeed(force: true)
        async let s: Void = refreshStatus()
        async let c: Void = refreshCapabilities()
        async let j: Void = refreshJobs()
        async let st: Void = refreshSettings()
        _ = await (f, s, c, j, st)
        notifyTopShelfContentChanged(force: true)
    }

    func notifyTopShelfContentChanged(force: Bool = false) {
        let now = Date()
        if !force && now.timeIntervalSince(lastTopShelfNotifyAt) < 15.0 {
            return
        }
        lastTopShelfNotifyAt = now
        TVTopShelfContentProvider.topShelfContentDidChange()
    }

    // MARK: - Navigation & Feed Loading

    func requestContentFocus() {
        sidebarExpanded = false
        contentFocusToken &+= 1
    }

    func selectSection(_ section: AppSection) {
        sidebarExpanded = false
        if section == .search {
            searchFocusToken &+= 1
        }
        if section == activeSection {
            requestContentFocus()
            if section.isFeedTab {
                Task { await loadCurrentFeed(force: true) }
            }
            return
        }
        activeSection = section
        requestContentFocus()
        if section.isFeedTab {
            Task { await loadCurrentFeed(force: false) }
        } else if section == .watchlist {
            Task { await loadWatchlistFeed(force: false) }
        } else if section == .tasks || section == .settings {
            Task {
                await refreshCapabilities()
                await refreshJobs()
                await refreshStatus()
                if section == .settings { await refreshSettings() }
            }
        }
    }

    func selectAvailFilter(_ filter: AvailFilter) {
        if activeSection == .uhd {
            activeSection = .forYou
        }
        availFilter = filter
        if activeSection.isFeedTab {
            Task { await loadCurrentFeed(force: false) }
        }
    }

    func toggle4KTab() {
        if activeSection == .uhd {
            activeSection = .forYou
        } else {
            activeSection = .uhd
        }
        Task { await loadCurrentFeed(force: false) }
    }

    func loadCurrentFeed(force: Bool = false) async {
        guard serverReady, activeSection.isFeedTab else { return }
        let tab = activeSection.rawValue
        let avail = availFilter.rawValue
        let key = "\(tab):\(avail)"

        if !force, let cached = feedCache[key], Date().timeIntervalSince(cached.0) < 60 {
            feed = cached.1
            loadingFeed = false
            return
        }

        if feed == nil || feed?.tab != tab || feed?.availFilter != avail {
            loadingFeed = true
        }
        do {
            let res = try await APIClient.shared.fetchHome(tab: tab, avail: avail)
            feedCache[key] = (Date(), res)
            if activeSection.rawValue == tab && availFilter.rawValue == avail {
                feed = res
            }
            if tab == "for_you" && avail == "all" {
                persistSnapshot(res)
                notifyTopShelfContentChanged(force: false)
            }
        } catch {
            if feed == nil {
                showToast("Không tải được danh sách phim: \(error.localizedDescription)")
            }
        }
        loadingFeed = false
    }

    func loadWatchlistFeed(force: Bool = false) async {
        guard serverReady else { return }
        if !force, let cached = feedCache["watchlist:all"], Date().timeIntervalSince(cached.0) < 45 {
            watchlistFeed = cached.1
            return
        }
        if let res = try? await APIClient.shared.fetchHome(tab: "watchlist", avail: "all", refresh: force) {
            feedCache["watchlist:all"] = (Date(), res)
            watchlistFeed = res
        }
    }

    func invalidateFeeds() {
        feedCache.removeAll()
    }

    // MARK: - Playback Trigger & Card Opening

    func openItem(_ item: MediaCardItem) {
        // Unified with PlexFlix Web/Android TV (v12:05): always open DetailView so Continue Watching
        // episode cards resolve cleanly to the full Show (active season, sources, NAS/Voiceover, Resume).
        selectedDetailItem = item
    }

    func playPrimarySource(of item: MediaCardItem, startFromZero: Bool = false) {
        if let p = item.availability.primary {
            Task { await startPlayback(serverId: p.serverId, ratingKey: p.ratingKey, startFromZero: startFromZero) }
        } else if let sid = item.serverId, let rk = item.ratingKey, !sid.isEmpty, !rk.isEmpty {
            Task { await startPlayback(serverId: sid, ratingKey: rk, startFromZero: startFromZero) }
        } else {
            selectedDetailItem = item
        }
    }

    func startPlayback(serverId: String, ratingKey: String, startFromZero: Bool = false, startAtSeconds: Double? = nil) async {
        // Guard against rapid double-tap or immediate relaunch within 1.1s of player exit
        guard !loadingPlayback, activePlayback == nil else { return }
        if Date().timeIntervalSince(lastPlayerClosedAt) < 1.1 {
            return
        }
        let launchStartedAt = Date()
        loadingPlayback = true
        do {
            let pb = try await APIClient.shared.fetchPlayback(serverId: serverId, ratingKey: ratingKey)
            guard lastPlayerClosedAt < launchStartedAt else {
                loadingPlayback = false
                return
            }
            if pb.mediaVersions.isEmpty {
                showToast("Không tìm thấy file media trên server Plex")
            } else {
                activePlayback = ActivePlaybackLaunch(info: pb, startFromZero: startFromZero, startAtSeconds: startAtSeconds)
            }
        } catch {
            showToast("Không mở được phim: \(error.localizedDescription)")
        }
        loadingPlayback = false
    }

    func handlePlaybackClosed() {
        lastPlayerClosedAt = Date()
        activePlayback = nil
        playbackRefreshSeq &+= 1
        if selectedDetailItem == nil {
            requestContentFocus()
        }
        invalidateFeeds()
        Task {
            // Brief settle so Plex /:/timeline stopped request commits before refreshing Home & Top Shelf
            try? await Task.sleep(nanoseconds: 450_000_000)
            await loadCurrentFeed(force: true)
            await refreshStatus()
            TVTopShelfContentProvider.topShelfContentDidChange()
        }
    }

    @discardableResult
    func markWatched(serverId: String, ratingKey: String, watched: Bool, toastLabel: String) async -> Bool {
        guard !serverId.isEmpty, !ratingKey.isEmpty else { return false }
        do {
            let res = try await APIClient.shared.setWatched(
                serverId: serverId,
                ratingKey: ratingKey,
                watched: watched
            )
            if res.ok == true {
                invalidateFeeds()
                TVTopShelfContentProvider.topShelfContentDidChange()
                showToast(toastLabel)
                Task {
                    await loadCurrentFeed(force: true)
                }
                return true
            } else {
                showToast(res.error ?? "Không thể cập nhật trạng thái xem trên Plex")
                return false
            }
        } catch {
            showToast("Lỗi cập nhật trạng thái xem: \(error.localizedDescription)")
            return false
        }
    }

    func toggleItemWatched(_ item: MediaCardItem, forceWatched: Bool? = nil) async {
        let targetServerId: String?
        let targetRatingKey: String?

        if item.isEpisode == true,
           let sid = item.serverId, !sid.isEmpty,
           let rk = item.ratingKey, !rk.isEmpty {
            targetServerId = sid
            targetRatingKey = rk
        } else if let p = item.availability.primary {
            targetServerId = p.serverId
            targetRatingKey = p.ratingKey
        } else {
            targetServerId = item.serverId
            targetRatingKey = item.ratingKey
        }

        guard let sid = targetServerId, !sid.isEmpty,
              let rk = targetRatingKey, !rk.isEmpty else {
            showToast("Phim chưa có nguồn trên server Plex")
            return
        }

        let nextWatched = forceWatched ?? !(item.watched == true)
        let titleLabel: String
        if item.isEpisode == true, let epCode = item.episodeCodeBadge {
            titleLabel = "\(item.title) \(epCode)"
        } else {
            titleLabel = item.title
        }
        let msg = nextWatched
            ? "Đã đánh dấu đã xem “\(titleLabel)”"
            : "Đã đánh dấu chưa xem “\(titleLabel)”"
        _ = await markWatched(serverId: sid, ratingKey: rk, watched: nextWatched, toastLabel: msg)
    }

    // MARK: - Top Shelf Deep-Link Routing (`plexflix://play?...` & `plexflix://detail?...`)

    func handleDeepLink(_ url: URL) {
        guard url.scheme?.lowercased() == "plexflix" else { return }
        if !serverReady {
            pendingDeepLink = url
            return
        }
        executeDeepLink(url)
    }

    private func consumePendingDeepLinkIfNeeded() {
        guard let url = pendingDeepLink else { return }
        pendingDeepLink = nil
        executeDeepLink(url)
    }

    private func executeDeepLink(_ url: URL) {
        guard let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
        var params: [String: String] = [:]
        for item in comps.queryItems ?? [] {
            if let v = item.value, !v.isEmpty {
                params[item.name] = v
            }
        }
        let host = (comps.host ?? "").lowercased()

        if host == "search" {
            selectedPerson = nil
            selectedDetailItem = nil
            pendingSearchQuery = params["q"] ?? ""
            activeSection = .search
            sidebarExpanded = false
            searchFocusToken &+= 1
            return
        }

        if host == "play",
           let sid = params["server_id"], !sid.isEmpty,
           let rk = params["rating_key"], !rk.isEmpty {
            selectedPerson = nil
            selectedDetailItem = nil
            lastPlayerClosedAt = .distantPast
            Task {
                let start = params["start"].flatMap(Double.init)
                await startPlayback(serverId: sid, ratingKey: rk, startAtSeconds: start.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil })
            }
            return
        }

        if host == "detail" {
            let itemId = params["id"] ?? ""
            let sid = params["server_id"]
            let rk = params["rating_key"]

            // Try matching an already-loaded card from the feed first for full artwork & metadata
            if let rows = feed?.rows {
                for row in rows {
                    if let hit = row.items.first(where: { card in
                        (!itemId.isEmpty && card.id == itemId)
                            || (sid != nil && rk != nil && card.serverId == sid && card.ratingKey == rk)
                            || (sid != nil && rk != nil && card.availability.primary?.serverId == sid && card.availability.primary?.ratingKey == rk)
                    }) {
                        selectedPerson = nil
                        selectedDetailItem = hit
                        return
                    }
                }
            }

            // Otherwise build a clean JSON-decoded seed item so DetailView hydrates full metadata via /api/detail
            var dict: [String: Any] = [
                "id": itemId.isEmpty ? "deeplink:\(sid ?? "x"):\(rk ?? UUID().uuidString)" : itemId,
                "media_type": params["media_type"] ?? "movie",
                "title": params["title"] ?? "PlexFlix",
                "year": Int(params["year"] ?? "0") ?? 0,
                "poster": params["poster"] ?? "",
                "backdrop": params["backdrop"] ?? ""
            ]
            if let sid { dict["server_id"] = sid }
            if let rk { dict["rating_key"] = rk }
            if let srk = params["show_rating_key"] { dict["show_rating_key"] = srk }
            if let tmdb = params["tmdb_id"] { dict["tmdb_id"] = tmdb }
            if let s = Int(params["season_num"] ?? ""), s > 0 { dict["season_num"] = s }
            if let e = Int(params["episode_num"] ?? ""), e > 0 { dict["episode_num"] = e }

            if let sid, let rk {
                let src: [String: Any] = [
                    "server_id": sid,
                    "server_name": "Plex",
                    "rating_key": rk,
                    "show_rating_key": params["show_rating_key"] ?? ""
                ]
                dict["availability"] = [
                    "available": true,
                    "server_count": 1,
                    "primary": src,
                    "sources": [src]
                ]
            }

            if let jsonData = try? JSONSerialization.data(withJSONObject: dict),
               let seed = try? JSONDecoder().decode(MediaCardItem.self, from: jsonData) {
                selectedPerson = nil
                selectedDetailItem = seed
            }
        }
    }

    // MARK: - Dismiss Recommendation ("Bỏ khỏi Dành cho bạn") + Instant Auto-Refill

    func dismissRecommendation(_ item: MediaCardItem) async {
        guard serverReady else { return }
        let targetTab = activeSection.isFeedTab ? activeSection.rawValue : "for_you"
        let targetAvail = availFilter.rawValue
        do {
            let res = try await APIClient.shared.dismissRecommendation(
                item: item,
                tab: targetTab,
                avail: targetAvail
            )
            invalidateFeeds()
            if let updated = res.feed, activeSection.isFeedTab {
                let cacheKey = "\(targetTab):\(targetAvail)"
                feedCache[cacheKey] = (Date(), updated)
                feed = updated
                if targetTab == "for_you" && targetAvail == "all" {
                    persistSnapshot(updated)
                }
            } else if activeSection.isFeedTab {
                await loadCurrentFeed(force: true)
            }
            if activeSection == .explore {
                exploreRefreshSeq &+= 1
            }
            showToast("Đã loại “\(item.title)” và tự đổi phim mới")
        } catch {
            showToast("Không loại được phim khỏi danh sách")
        }
    }

    func removeContinueWatching(_ item: MediaCardItem) async {
        guard serverReady else { return }
        let targetTab = activeSection.isFeedTab ? activeSection.rawValue : "for_you"
        let targetAvail = availFilter.rawValue
        do {
            let res = try await APIClient.shared.removeContinueWatching(
                item: item,
                tab: targetTab,
                avail: targetAvail
            )
            invalidateFeeds()
            if let updated = res.feed, activeSection.isFeedTab {
                let cacheKey = "\(targetTab):\(targetAvail)"
                feedCache[cacheKey] = (Date(), updated)
                feed = updated
                if targetTab == "for_you" && targetAvail == "all" {
                    persistSnapshot(updated)
                }
            } else if activeSection.isFeedTab {
                await loadCurrentFeed(force: true)
            }
            showToast("Đã loại “\(item.title)” khỏi Tiếp tục xem")
            TVTopShelfContentProvider.topShelfContentDidChange()
        } catch {
            showToast("Không loại được khỏi Tiếp tục xem")
        }
    }

    // MARK: - Watchlist Toggle (Optimistic Feed Sync)

    func toggleWatchlist(for item: MediaCardItem) async -> Bool {
        let wasSaved = item.inWatchlist == true
        let nextSaved = !wasSaved
        let action = wasSaved ? "remove" : "add"

        applyOptimisticWatchlist(itemId: item.id, saved: nextSaved)

        do {
            let res = try await APIClient.shared.toggleWatchlist(action: action, item: item)
            if res.ok == true {
                invalidateFeeds()
                showToast(wasSaved ? "Đã bỏ lưu “\(item.title)”" : "Đã lưu “\(item.title)”")
                Task { await loadCurrentFeed(force: true) }
                return nextSaved
            } else {
                applyOptimisticWatchlist(itemId: item.id, saved: wasSaved)
                showToast(res.error ?? "Không cập nhật được Watchlist")
            }
        } catch {
            applyOptimisticWatchlist(itemId: item.id, saved: wasSaved)
            showToast("Lỗi Watchlist: \(error.localizedDescription)")
        }
        return wasSaved
    }

    private func applyOptimisticWatchlist(itemId: String, saved: Bool) {
        guard let current = feed else { return }
        let updatedHero = current.hero.map { card -> MediaCardItem in
            guard card.id == itemId else { return card }
            var copy = card
            copy.inWatchlist = saved
            return copy
        }
        let updatedRows = current.rows.map { row -> FeedRow in
            let updatedItems = row.items.map { card -> MediaCardItem in
                guard card.id == itemId else { return card }
                var copy = card
                copy.inWatchlist = saved
                return copy
            }
            return FeedRow(id: row.id, title: row.title, subtitle: row.subtitle, isContinue: row.isContinue, items: updatedItems)
        }
        feed = HomeFeedResponse(
            tab: current.tab,
            availFilter: current.availFilter,
            stats: current.stats,
            hero: updatedHero,
            rows: updatedRows
        )
    }

    // MARK: - Status, Capabilities & Jobs Polling

    func refreshStatus() async {
        guard serverReady else { return }
        if let st = try? await APIClient.shared.fetchStatus() {
            status = st
        }
    }

    func refreshSettings() async {
        guard serverReady else { return }
        if let st = try? await APIClient.shared.fetchSettings() {
            appSettings = st
            UserDefaults.standard.set(st.autoPlayNext, forKey: PFPrefsKey.autoPlayNext)
            UserDefaults.standard.set(st.skipIntroAuto, forKey: PFPrefsKey.skipIntroAuto)
            UserDefaults.standard.set(st.preferredSubLang, forKey: PFPrefsKey.preferredSubLang)
            UserDefaults.standard.set(st.preferredAudioLang, forKey: PFPrefsKey.preferredAudioLang)
        }
    }

    func refreshCapabilities(force: Bool = false) async {
        guard serverReady else { return }
        if let cap = try? await APIClient.shared.fetchCapabilities(refresh: force) {
            capabilities = cap
        }
    }

    func refreshJobs(refreshCaps: Bool = false) async {
        guard serverReady else { return }
        guard let res = try? await APIClient.shared.fetchJobs(refreshCaps: refreshCaps) else { return }
        if let nas = res.nas, let ser7 = res.ser7 {
            capabilities = SystemCapabilities(nas: nas, ser7: ser7)
        }
        var completedAny = false
        for job in res.jobs {
            let prev = prevJobStatuses[job.id]
            if let prev, !["done", "completed", "failed", "error", "stopped", "cancelled"].contains(prev) {
                if job.isDone {
                    completedAny = true
                    let label = job.kind == "download"
                        ? "Đã tải xong về NAS"
                        : (job.kind == "combo" ? "Hoàn tất Tải NAS & Thuyết minh" : "Hoàn tất Thuyết minh Việt")
                    if !job.resultServerId.isEmpty && !job.resultRatingKey.isEmpty {
                        showToast("\(label): “\(job.title)”", actionLabel: "Phát ngay", serverId: job.resultServerId, ratingKey: job.resultRatingKey)
                    } else {
                        showToast("\(label): “\(job.title)”")
                    }
                } else if job.isFailed {
                    showToast("Tác vụ “\(job.title)” gặp lỗi — mở Tác vụ để xem chi tiết", actionLabel: "Xem tác vụ", openTasks: true)
                }
            }
        }
        var nextMap: [String: String] = [:]
        for j in res.jobs { nextMap[j.id] = j.status.lowercased() }
        prevJobStatuses = nextMap
        jobs = res.jobs

        if completedAny {
            invalidateFeeds()
            await refreshStatus()
            await loadCurrentFeed(force: true)
        }
    }

    func triggerLibrarySync() async {
        do {
            _ = try await APIClient.shared.triggerSync()
            showToast("Đang đồng bộ thư viện Plex…")
            await refreshStatus()
        } catch {
            showToast("Không đồng bộ được: \(error.localizedDescription)")
        }
    }

    private func startBackgroundPolling() {
        pollingTask?.cancel()
        pollingTask = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                guard let self else { return }
                let sleepSec: UInt64 = self.hasActiveJobs ? 3 : 15
                try? await Task.sleep(nanoseconds: sleepSec * 1_000_000_000)
                if Task.isCancelled { break }
                if self.activePlayback != nil { continue }
                tick += 1
                await self.refreshJobs()
                if tick % 2 == 0 {
                    await self.refreshStatus()
                }
                if tick % 4 == 0 {
                    await self.refreshCapabilities()
                }
            }
        }
    }

    // MARK: - Toasts & Local Snapshot Cache

    func showToast(
        _ message: String,
        actionLabel: String? = nil,
        serverId: String? = nil,
        ratingKey: String? = nil,
        openTasks: Bool = false,
        durationSec: Double = 4.2
    ) {
        toastTask?.cancel()
        let item = PFToast(
            message: message,
            actionLabel: actionLabel,
            actionServerId: serverId,
            actionRatingKey: ratingKey,
            openTasks: openTasks
        )
        withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
            toast = item
        }
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(durationSec * 1_000_000_000))
            if !Task.isCancelled {
                withAnimation(.easeOut(duration: 0.25)) {
                    if self?.toast?.id == item.id {
                        self?.toast = nil
                    }
                }
            }
        }
    }

    private func hydrateSnapshot() {
        guard let data = UserDefaults.standard.data(forKey: snapshotKey),
              let snap = try? JSONDecoder().decode(HomeFeedResponse.self, from: data) else { return }
        feed = snap
    }

    private func persistSnapshot(_ res: HomeFeedResponse) {
        let slim = HomeFeedResponse(
            tab: res.tab,
            availFilter: res.availFilter,
            stats: res.stats,
            hero: Array(res.hero.prefix(5)),
            rows: res.rows.prefix(8).map {
                FeedRow(id: $0.id, title: $0.title, subtitle: $0.subtitle, isContinue: $0.isContinue, items: Array($0.items.prefix(12)))
            }
        )
        if let data = try? JSONEncoder().encode(slim) {
            UserDefaults.standard.set(data, forKey: snapshotKey)
        }
    }
}
