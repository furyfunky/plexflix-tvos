import Foundation
import TVServices

// MARK: - Fault-Tolerant Lightweight JSON Models for Top Shelf Extension

private struct LossyArray<Element: Decodable>: Decodable {
    let elements: [Element]

    private struct SkipAnyDecodable: Decodable {
        init(from decoder: Decoder) throws {
            _ = try? decoder.singleValueContainer()
        }
    }

    init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        var out: [Element] = []
        while !container.isAtEnd {
            if let item = try? container.decode(Element.self) {
                out.append(item)
            } else {
                _ = try? container.decode(SkipAnyDecodable.self)
            }
        }
        self.elements = out
    }
}

private struct TopShelfHomeResponse: Decodable {
    let rows: [TopShelfRow]

    enum CodingKeys: String, CodingKey {
        case rows
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let lossy = try container.decodeIfPresent(LossyArray<TopShelfRow>.self, forKey: .rows)
        self.rows = lossy?.elements ?? []
    }
}

private struct TopShelfRow: Decodable {
    let id: String
    let title: String
    let items: [TopShelfItemDTO]

    enum CodingKeys: String, CodingKey {
        case id, title, items
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = (try? container.decode(String.self, forKey: .id)) ?? ""
        self.title = (try? container.decode(String.self, forKey: .title)) ?? ""
        let lossy = try? container.decode(LossyArray<TopShelfItemDTO>.self, forKey: .items)
        self.items = lossy?.elements ?? []
    }
}

private struct TopShelfPrimarySource: Decodable {
    let serverId: String?
    let ratingKey: String?
    let showRatingKey: String?

    enum CodingKeys: String, CodingKey {
        case serverId = "server_id"
        case ratingKey = "rating_key"
        case showRatingKey = "show_rating_key"
    }
}

private struct TopShelfAvailability: Decodable {
    let available: Bool?
    let primary: TopShelfPrimarySource?
}

private struct TopShelfItemDTO: Decodable {
    let id: String?
    let title: String?
    let mediaType: String?
    let year: Int?
    let tmdbId: String?
    let serverId: String?
    let ratingKey: String?
    let showRatingKey: String?
    let seasonNum: Int?
    let episodeNum: Int?
    let episodeTitle: String?
    let poster: String?
    let backdrop: String?
    let episodeThumb: String?
    let viewOffsetMs: Int64?
    let durationMs: Int64?
    let progressPct: Double?
    let availability: TopShelfAvailability?

    enum CodingKeys: String, CodingKey {
        case id, title, year, poster, backdrop, availability
        case mediaType = "media_type"
        case tmdbId = "tmdb_id"
        case serverId = "server_id"
        case ratingKey = "rating_key"
        case showRatingKey = "show_rating_key"
        case seasonNum = "season_num"
        case episodeNum = "episode_num"
        case episodeTitle = "episode_title"
        case episodeThumb = "episode_thumb"
        case viewOffsetMs = "view_offset_ms"
        case durationMs = "duration_ms"
        case progressPct = "progress_pct"
    }
}

// MARK: - Plex-Style Sectioned Top Shelf Content Provider

final class ContentProvider: TVTopShelfContentProvider {

    private let cachedPayloadKey = "plexflix_topshelf_cached_json_v1"
    private let cachedBaseURLKey = "plexflix_topshelf_cached_base_url_v1"
    private let lastServerKey = "plexflix_topshelf_last_server_v1"

    private var topShelfUserAgent: String {
        let ver = (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "24"
        return "PlexFlixTopShelf/\(ver)"
    }

    private lazy var fastSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 4.0
        cfg.timeoutIntervalForResource = 5.5
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.httpAdditionalHeaders = ["User-Agent": topShelfUserAgent]
        return URLSession(configuration: cfg)
    }()

    private lazy var raceSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 2.8
        cfg.timeoutIntervalForResource = 3.5
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.httpAdditionalHeaders = ["User-Agent": topShelfUserAgent]
        return URLSession(configuration: cfg)
    }()

    override func loadTopShelfContent(completionHandler: @escaping (TVTopShelfContent?) -> Void) {
        Task {
            let content = await fetchSectionedContent()
            completionHandler(content)
        }
    }

    // MARK: - Fetch & Build Sections

    private func fetchSectionedContent() async -> TVTopShelfContent? {
        let candidates = serverCandidates()

        // 1. Fast path: try the primary / last-known-good LAN server first via lightweight `/api/topshelf` (~18 KB, <5ms)
        if let first = candidates.first,
           let (decoded, rawData) = await fetchFromServer(baseURL: first, session: fastSession) {
            cacheSnapshot(data: rawData, baseURL: first)
            if let content = buildSectionedContent(from: decoded, baseURL: first) {
                return content
            }
        }

        // 2. Parallel fallback race across remaining candidate servers (so unreachable IPs NEVER stack sequentially!)
        let remaining = Array(candidates.dropFirst())
        if !remaining.isEmpty {
            let winner: (String, TopShelfHomeResponse, Data)? = await withTaskGroup(
                of: (String, TopShelfHomeResponse, Data)?.self
            ) { group in
                for baseURL in remaining {
                    group.addTask { [weak self] in
                        guard let self else { return nil }
                        if let (decoded, rawData) = await self.fetchFromServer(baseURL: baseURL, session: self.raceSession) {
                            return (baseURL, decoded, rawData)
                        }
                        return nil
                    }
                }
                for await result in group {
                    if let hit = result {
                        group.cancelAll()
                        return hit
                    }
                }
                return nil
            }

            if let (baseURL, decoded, rawData) = winner {
                cacheSnapshot(data: rawData, baseURL: baseURL)
                if let content = buildSectionedContent(from: decoded, baseURL: baseURL) {
                    return content
                }
            }
        }

        // 3. Offline / brief server-restart fallback: serve last valid ~18 KB snapshot from extension UserDefaults
        if let (cachedData, cachedBase) = loadCachedSnapshot(),
           let decoded = try? JSONDecoder().decode(TopShelfHomeResponse.self, from: cachedData),
           let content = buildSectionedContent(from: decoded, baseURL: cachedBase) {
            return content
        }

        return nil
    }

    private func fetchFromServer(baseURL: String, session: URLSession) async -> (TopShelfHomeResponse, Data)? {
        let endpoints = [
            "\(baseURL)/api/topshelf",
            "\(baseURL)/api/home?tab=for_you&avail=all"
        ]
        for endpoint in endpoints {
            guard let url = URL(string: endpoint) else { continue }
            do {
                let (data, response) = try await session.data(from: url)
                guard let http = response as? HTTPURLResponse else { continue }
                if http.statusCode == 404 {
                    // Older backend without /api/topshelf -> try /api/home fallback
                    continue
                }
                guard (200...299).contains(http.statusCode) else {
                    return nil
                }
                let decoded = try JSONDecoder().decode(TopShelfHomeResponse.self, from: data)
                if !decoded.rows.isEmpty {
                    return (decoded, data)
                }
            } catch {
                // Connection refused / timeout on this server -> don't retry second path on dead host
                return nil
            }
        }
        return nil
    }

    private func cacheSnapshot(data: Data, baseURL: String) {
        let defaults = UserDefaults.standard
        defaults.set(baseURL, forKey: lastServerKey)
        // Only persist compact payloads (< 128 KB) to stay super light inside extension sandbox
        if data.count <= 131_072 {
            defaults.set(data, forKey: cachedPayloadKey)
            defaults.set(baseURL, forKey: cachedBaseURLKey)
        }
    }

    private func loadCachedSnapshot() -> (Data, String)? {
        let defaults = UserDefaults.standard
        guard let data = defaults.data(forKey: cachedPayloadKey),
              let base = defaults.string(forKey: cachedBaseURLKey),
              !base.isEmpty else {
            return nil
        }
        return (data, base)
    }

    private func buildSectionedContent(from home: TopShelfHomeResponse, baseURL: String) -> TVTopShelfSectionedContent? {
        var sections: [TVTopShelfItemCollection<TVTopShelfSectionedItem>] = []

        // Section 1: Tiếp tục xem (16:9 widescreen HDTV cards with native Apple TV progress bars — exact Plex style!)
        if let cwRow = home.rows.first(where: { $0.id == "continue_watching" }), !cwRow.items.isEmpty {
            let cwItems = cwRow.items.prefix(12).compactMap { dto in
                makeSectionedItem(dto: dto, baseURL: baseURL, isContinueWatching: true)
            }
            if !cwItems.isEmpty {
                let col = TVTopShelfItemCollection(items: cwItems)
                col.title = cwRow.title.isEmpty ? "Tiếp tục xem" : cwRow.title
                sections.append(col)
            }
        }

        // Section 2: Dành cho bạn (or Đang hot nhất hiện nay) — 2:3 vertical posters
        let preferredSecondIds = ["for_you", "hot_now", "recently_added", "cn_series_hot"]
        let secondRow = preferredSecondIds.compactMap { id in
            home.rows.first(where: { $0.id == id && !$0.items.isEmpty })
        }.first ?? home.rows.first(where: { $0.id != "continue_watching" && !$0.items.isEmpty })

        if let recRow = secondRow {
            let sortedDTOs = recRow.items.sorted { a, b in
                let aAvail = a.availability?.available == true ? 1 : 0
                let bAvail = b.availability?.available == true ? 1 : 0
                return aAvail > bAvail
            }
            let recItems = sortedDTOs.prefix(12).compactMap { dto in
                makeSectionedItem(dto: dto, baseURL: baseURL, isContinueWatching: false)
            }
            if !recItems.isEmpty {
                let col = TVTopShelfItemCollection(items: recItems)
                col.title = recRow.title.isEmpty ? "Dành cho bạn" : recRow.title
                sections.append(col)
            }
        }

        guard !sections.isEmpty else { return nil }
        return TVTopShelfSectionedContent(sections: sections)
    }

    private func makeSectionedItem(
        dto: TopShelfItemDTO,
        baseURL: String,
        isContinueWatching: Bool
    ) -> TVTopShelfSectionedItem? {
        let rawTitle = (dto.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawTitle.isEmpty else { return nil }

        let identifier = (dto.id?.isEmpty == false ? dto.id! : UUID().uuidString)
            + (isContinueWatching ? ":cw" : ":rec")
        let item = TVTopShelfSectionedItem(identifier: identifier)
        item.imageShape = isContinueWatching ? .hdtv : .poster

        // Format display title cleanly (e.g. "100 Ngày Lừa Dối · S01E06" for CW episodes)
        if isContinueWatching, let s = dto.seasonNum, let e = dto.episodeNum, (s > 0 || e > 0) {
            let epCode = String(format: "S%02dE%02d", max(0, s), max(0, e))
            item.title = "\(rawTitle) · \(epCode)"
        } else {
            item.title = rawTitle
        }

        // Artwork resolution — remote HTTP LAN URLs (proven working directly in HeadBoard on tvOS 4K)
        let img1xPath: String?
        let img2xPath: String?
        if isContinueWatching {
            let rawImg = nonEmpty(dto.backdrop) ?? nonEmpty(dto.episodeThumb) ?? nonEmpty(dto.poster)
            img1xPath = rawImg.map { adjustImageWidth($0, width: 640) }
            img2xPath = rawImg.map { adjustImageWidth($0, width: 1280) }
        } else {
            let rawImg = nonEmpty(dto.poster) ?? nonEmpty(dto.backdrop)
            img1xPath = rawImg.map { adjustImageWidth($0, width: 400) }
            img2xPath = rawImg.map { adjustImageWidth($0, width: 800) }
        }

        if let p1 = img1xPath, let u1 = resolveURL(p1, baseURL: baseURL) {
            item.setImageURL(u1, for: .screenScale1x)
        }
        if let p2 = img2xPath, let u2 = resolveURL(p2, baseURL: baseURL) {
            item.setImageURL(u2, for: .screenScale2x)
        }

        // Native Apple TV Top Shelf resume progress bar (0.0...1.0)
        if isContinueWatching {
            if let dur = dto.durationMs, dur > 0, let off = dto.viewOffsetMs, off > 0 {
                let ratio = Double(off) / Double(dur)
                if ratio > 0.01 && ratio < 0.99 {
                    item.playbackProgress = ratio
                }
            } else if let pct = dto.progressPct, pct > 1.0 && pct < 99.0 {
                item.playbackProgress = pct / 100.0
            }
        }

        // Deep-link actions (OK -> DetailView, Play -> Direct Play immediately!)
        let resolvedServerId = nonEmpty(dto.serverId) ?? nonEmpty(dto.availability?.primary?.serverId)
        let resolvedRatingKey = nonEmpty(dto.ratingKey) ?? nonEmpty(dto.availability?.primary?.ratingKey)
        let resolvedShowKey = nonEmpty(dto.showRatingKey) ?? nonEmpty(dto.availability?.primary?.showRatingKey)

        if let detailURL = makeDetailURL(
            dto: dto,
            title: rawTitle,
            serverId: resolvedServerId,
            ratingKey: resolvedRatingKey,
            showRatingKey: resolvedShowKey
        ) {
            item.displayAction = TVTopShelfAction(url: detailURL)
        }

        if let sid = resolvedServerId, let rk = resolvedRatingKey,
           let playURL = makePlayURL(serverId: sid, ratingKey: rk) {
            item.playAction = TVTopShelfAction(url: playURL)
        } else {
            item.playAction = item.displayAction
        }

        return item
    }

    // MARK: - Deep Link & URL Helpers

    private func makePlayURL(serverId: String, ratingKey: String) -> URL? {
        var comps = URLComponents()
        comps.scheme = "plexflix"
        comps.host = "play"
        comps.queryItems = [
            URLQueryItem(name: "server_id", value: serverId),
            URLQueryItem(name: "rating_key", value: ratingKey)
        ]
        return comps.url
    }

    private func makeDetailURL(
        dto: TopShelfItemDTO,
        title: String,
        serverId: String?,
        ratingKey: String?,
        showRatingKey: String?
    ) -> URL? {
        var comps = URLComponents()
        comps.scheme = "plexflix"
        comps.host = "detail"
        var q: [URLQueryItem] = [
            URLQueryItem(name: "title", value: title),
            URLQueryItem(name: "media_type", value: dto.mediaType ?? "movie")
        ]
        if let id = nonEmpty(dto.id) { q.append(URLQueryItem(name: "id", value: id)) }
        if let sid = serverId { q.append(URLQueryItem(name: "server_id", value: sid)) }
        if let rk = ratingKey { q.append(URLQueryItem(name: "rating_key", value: rk)) }
        if let srk = showRatingKey { q.append(URLQueryItem(name: "show_rating_key", value: srk)) }
        if let tmdb = nonEmpty(dto.tmdbId) { q.append(URLQueryItem(name: "tmdb_id", value: tmdb)) }
        if let yr = dto.year, yr > 0 { q.append(URLQueryItem(name: "year", value: "\(yr)")) }
        if let s = dto.seasonNum, s > 0 { q.append(URLQueryItem(name: "season_num", value: "\(s)")) }
        if let e = dto.episodeNum, e > 0 { q.append(URLQueryItem(name: "episode_num", value: "\(e)")) }
        if let poster = nonEmpty(dto.poster) { q.append(URLQueryItem(name: "poster", value: poster)) }
        if let backdrop = nonEmpty(dto.backdrop) { q.append(URLQueryItem(name: "backdrop", value: backdrop)) }
        comps.queryItems = q
        return comps.url
    }

    private func serverCandidates() -> [String] {
        var out: [String] = []
        if let last = UserDefaults.standard.string(forKey: lastServerKey) {
            let norm = normalizeBaseURL(last)
            if !norm.isEmpty {
                out.append(norm)
            }
        }
        if let list = Bundle.main.infoDictionary?["PlexFlixDefaultServers"] as? [String] {
            for raw in list {
                let norm = normalizeBaseURL(raw)
                if !norm.isEmpty && !out.contains(norm) {
                    out.append(norm)
                }
            }
        }
        for fallback in ["http://192.168.1.24:8192", "http://192.168.1.13:8192"] {
            if !out.contains(fallback) {
                out.append(fallback)
            }
        }
        return out
    }

    private func normalizeBaseURL(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        if !s.isEmpty && !s.hasPrefix("http://") && !s.hasPrefix("https://") {
            s = "http://\(s)"
        }
        return s
    }

    private func adjustImageWidth(_ path: String, width: Int) -> String {
        guard path.contains("/api/img?") else { return path }
        if path.contains("&w=") || path.contains("?w=") {
            return path
        }
        return "\(path)&w=\(width)"
    }

    private func resolveURL(_ raw: String, baseURL: String) -> URL? {
        let full: String
        if raw.hasPrefix("http://") || raw.hasPrefix("https://") {
            full = raw
        } else if raw.hasPrefix("/") {
            full = baseURL + raw
        } else {
            full = baseURL + "/" + raw
        }
        if let direct = URL(string: full) {
            return direct
        }
        if let encoded = full.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            return URL(string: encoded)
        }
        return nil
    }

    private func nonEmpty(_ value: String?) -> String? {
        guard let v = value?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty else {
            return nil
        }
        return v
    }
}
