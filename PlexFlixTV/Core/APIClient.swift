import Foundation

// MARK: - Trust-All URLSession Delegate (for direct LAN/Plex self-signed HTTPS timeline sync)

private final class TrustAllSessionDelegate: NSObject, URLSessionDelegate {
    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }
}

enum PFAPIError: LocalizedError {
    case invalidURL
    case serverUnreachable
    case httpError(Int, String)
    case decodingError(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "Địa chỉ máy chủ không hợp lệ"
        case .serverUnreachable: return "Không thể kết nối máy chủ PlexFlix"
        case .httpError(let code, let msg): return msg.isEmpty ? "Lỗi HTTP \(code)" : msg
        case .decodingError(let msg): return "Lỗi dữ liệu: \(msg)"
        }
    }
}

/// Small persistent ring of connection failures (max 20), sent to the server later.
enum ConnectionFailureLog {
    private static let key = "plexflix_conn_fail_log_v1"
    private static let lock = NSLock()

    static func record(path: String, error: Error, attempts: Int) {
        let ns = error as NSError
        let ts = ISO8601DateFormatter().string(from: Date())
        let p = path.split(separator: "?").first.map(String.init) ?? path
        append("\(ts) \(p) code=\(ns.code) tries=\(attempts)")
    }

    static func recordDiscoveryRetry(rounds: Int) {
        let ts = ISO8601DateFormatter().string(from: Date())
        append("\(ts) discovery ok_after_rounds=\(rounds)")
    }

    private static func append(_ line: String) {
        lock.lock(); defer { lock.unlock() }
        var arr = UserDefaults.standard.stringArray(forKey: key) ?? []
        arr.append(line)
        if arr.count > 20 { arr.removeFirst(arr.count - 20) }
        UserDefaults.standard.set(arr, forKey: key)
    }

    static func drain() -> [String] {
        lock.lock(); defer { lock.unlock() }
        let arr = UserDefaults.standard.stringArray(forKey: key) ?? []
        UserDefaults.standard.removeObject(forKey: key)
        return arr
    }
}

struct SimpleOKResponse: Codable {
    let ok: Bool?
    let error: String?
    let scrobbled: Bool?
    let resyncStarted: Bool?
    let discoverRatingKey: String?
    let leafCount: Int?
    let job: MediaJob?
    let playlist: PlexPlaylist?

    enum CodingKeys: String, CodingKey {
        case ok, error, scrobbled, job, playlist
        case resyncStarted = "resync_started"
        case discoverRatingKey = "discover_rating_key"
        case leafCount = "leaf_count"
    }
}

final class APIClient {
    static let shared = APIClient()

    private let session: URLSession
    private let probeSession: URLSession
    private let directPlexSession: URLSession
    private let decoder = JSONDecoder()

    private let defaultsKeySavedURL = "plexflix_tvos_server_url"
    private let defaultsKeyCustomURLs = "plexflix_tvos_custom_urls"
    private let defaultsKeyClientKey = "plexflix_tvos_client_key"

    let deviceClientKey: String
    private(set) var baseURL: String = ""

    private init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 30
        cfg.timeoutIntervalForResource = 120
        cfg.httpMaximumConnectionsPerHost = 12
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: cfg)

        let pcfg = URLSessionConfiguration.ephemeral
        pcfg.timeoutIntervalForRequest = 2.8
        pcfg.timeoutIntervalForResource = 3.5
        probeSession = URLSession(configuration: pcfg)

        let dcfg = URLSessionConfiguration.ephemeral
        dcfg.timeoutIntervalForRequest = 8
        dcfg.timeoutIntervalForResource = 12
        directPlexSession = URLSession(configuration: dcfg, delegate: TrustAllSessionDelegate(), delegateQueue: nil)

        if let existingKey = UserDefaults.standard.string(forKey: defaultsKeyClientKey)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !existingKey.isEmpty {
            deviceClientKey = existingKey
        } else {
            let shortHex = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8).lowercased()
            let freshKey = "tvos-\(shortHex)"
            UserDefaults.standard.set(freshKey, forKey: defaultsKeyClientKey)
            deviceClientKey = freshKey
        }

        baseURL = savedServerURL ?? defaultCandidateURLs().first ?? "http://192.168.1.24:8192"
    }

    // MARK: - Server Discovery & URL Management

    var savedServerURL: String? {
        get {
            let s = UserDefaults.standard.string(forKey: defaultsKeySavedURL)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (s?.isEmpty == false) ? normalizeBaseURL(s!) : nil
        }
        set {
            if let v = newValue, !v.isEmpty {
                let norm = normalizeBaseURL(v)
                UserDefaults.standard.set(norm, forKey: defaultsKeySavedURL)
                baseURL = norm
            } else {
                UserDefaults.standard.removeObject(forKey: defaultsKeySavedURL)
            }
        }
    }

    var customServerURLs: [String] {
        get {
            UserDefaults.standard.stringArray(forKey: defaultsKeyCustomURLs) ?? []
        }
        set {
            let cleaned = Array(NSOrderedSet(array: newValue.map { normalizeBaseURL($0) }.filter { !$0.isEmpty })) as? [String] ?? []
            UserDefaults.standard.set(cleaned, forKey: defaultsKeyCustomURLs)
        }
    }

    func defaultCandidateURLs() -> [String] {
        var list: [String] = []
        if let saved = savedServerURL { list.append(saved) }
        list.append(contentsOf: customServerURLs)
        if let plistArr = Bundle.main.object(forInfoDictionaryKey: "PlexFlixDefaultServers") as? [String] {
            list.append(contentsOf: plistArr)
        }
        list.append("http://192.168.1.24:8192")
        list.append("http://192.168.1.13:8192")
        var seen = Set<String>()
        return list.map { normalizeBaseURL($0) }.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    func normalizeBaseURL(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return "" }
        if !s.hasPrefix("http://") && !s.hasPrefix("https://") {
            s = "http://" + s
        }
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }

    func setActiveServerURL(_ raw: String) {
        let norm = normalizeBaseURL(raw)
        guard !norm.isEmpty else { return }
        savedServerURL = norm
        if !customServerURLs.contains(norm) {
            var arr = customServerURLs
            arr.insert(norm, at: 0)
            customServerURLs = Array(arr.prefix(8))
        }
    }

    func probeServer(_ rawURL: String) async -> Bool {
        let norm = normalizeBaseURL(rawURL)
        guard let url = URL(string: "\(norm)/api/health") else { return false }
        var req = URLRequest(url: url)
        req.timeoutInterval = 2.8
        do {
            let (_, res) = try await probeSession.data(for: req)
            return (res as? HTTPURLResponse)?.statusCode == 200
        } catch {
            return false
        }
    }

    func autoDiscoverServer() async -> String? {
        let candidates = defaultCandidateURLs()
        // The TV's network can take several seconds to come back after sleep, so keep
        // trying all candidates for ~25 s before giving up.
        let deadline = Date().addingTimeInterval(25)
        var round = 0
        repeat {
            round += 1
            // Try saved URL first for fastest cold start
            if let first = candidates.first, await probeServer(first) {
                baseURL = first
                if round > 1 { ConnectionFailureLog.recordDiscoveryRetry(rounds: round) }
                return first
            }
            // Probe remaining candidates sequentially in priority order (LAN first)
            for cand in candidates.dropFirst() {
                if await probeServer(cand) {
                    savedServerURL = cand
                    if round > 1 { ConnectionFailureLog.recordDiscoveryRetry(rounds: round) }
                    return cand
                }
            }
            if Task.isCancelled { break }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
        } while Date() < deadline
        ConnectionFailureLog.record(path: "discovery", error: URLError(.cannotConnectToHost), attempts: round)
        return nil
    }

    /// Send connection failures stored while the server was unreachable (they could not be
    /// logged at the time) so they show up in the PlexFlix journal as [ClientLog] conn_fail.
    func flushConnectionFailures() async {
        let items = ConnectionFailureLog.drain()
        guard !items.isEmpty else { return }
        await logClientEvent(event: "conn_fail", detail: items.joined(separator: " | "))
    }

    func resolveURL(_ pathOrURL: String?) -> URL? {
        guard let raw = pathOrURL?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        let combined: String
        if raw.hasPrefix("http://") || raw.hasPrefix("https://") {
            combined = raw
        } else {
            let prefix = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
            let suffix = raw.hasPrefix("/") ? raw : "/\(raw)"
            combined = prefix + suffix
        }
        if let direct = URL(string: combined) {
            return direct
        }
        if let encoded = combined.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) {
            return URL(string: encoded)
        }
        return nil
    }

    // MARK: - Generic Request Helper

    private func request<T: Decodable>(
        _ path: String,
        method: String = "GET",
        body: [String: Any]? = nil,
        timeout: TimeInterval = 20
    ) async throws -> T {
        guard let url = resolveURL(path) else {
            throw PFAPIError.invalidURL
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = timeout
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        var fetched: (Data, URLResponse)? = nil
        // Right after the Apple TV wakes from sleep its network (and any kept-alive socket)
        // is often not usable for a few seconds: retry transient failures of GET requests
        // instead of surfacing "Không thể kết nối máy chủ PlexFlix" at once.
        var attempt = 0
        while true {
            do {
                fetched = try await session.data(for: req)
                break
            } catch {
                let code = (error as? URLError)?.code
                if code == .cancelled || Task.isCancelled {
                    throw PFAPIError.serverUnreachable
                }
                let transient: Set<URLError.Code> = [
                    .networkConnectionLost, .notConnectedToInternet, .cannotConnectToHost,
                    .cannotFindHost, .dnsLookupFailed, .timedOut, .resourceUnavailable
                ]
                // a long request that timed out already waited long enough: don't repeat it
                let slowTimeout = code == .timedOut && timeout > 10
                if method == "GET", let code, transient.contains(code), !slowTimeout, attempt < 3 {
                    attempt += 1
                    try? await Task.sleep(nanoseconds: UInt64(attempt) * 1_200_000_000)
                    continue
                }
                if path != "/api/client-log" {
                    ConnectionFailureLog.record(path: path, error: error, attempts: attempt + 1)
                }
                throw PFAPIError.serverUnreachable
            }
        }
        guard let result = fetched, let http = result.1 as? HTTPURLResponse else {
            throw PFAPIError.serverUnreachable
        }
        let data = result.0
        guard (200...299).contains(http.statusCode) else {
            var msg = String(data: data, encoding: .utf8) ?? ""
            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let d = json["detail"] as? String { msg = d }
                else if let e = json["error"] as? String { msg = e }
            }
            throw PFAPIError.httpError(http.statusCode, msg)
        }
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw PFAPIError.decodingError(error.localizedDescription)
        }
    }

    // MARK: - Discovery, Feeds & Catalog

    func fetchHome(tab: String, avail: String, refresh: Bool = false) async throws -> HomeFeedResponse {
        var comps = URLComponents()
        comps.path = "/api/home"
        var q: [URLQueryItem] = [
            URLQueryItem(name: "tab", value: tab),
            URLQueryItem(name: "avail", value: avail)
        ]
        if refresh {
            q.append(URLQueryItem(name: "refresh", value: "1"))
        }
        comps.queryItems = q
        return try await request(comps.string ?? "/api/home", timeout: refresh ? 35 : 22)
    }

    func fetchTaxonomy() async throws -> TaxonomyResponse {
        try await request("/api/taxonomy")
    }

    func fetchExplore(country: String, genre: String, mediaType: String, avail: String, sort: String, limit: Int = 60) async throws -> ExploreFeedResponse {
        var comps = URLComponents()
        comps.path = "/api/explore"
        comps.queryItems = [
            URLQueryItem(name: "country", value: country),
            URLQueryItem(name: "genre", value: genre),
            URLQueryItem(name: "media_type", value: mediaType),
            URLQueryItem(name: "avail", value: avail),
            URLQueryItem(name: "sort", value: sort),
            URLQueryItem(name: "limit", value: String(limit))
        ]
        return try await request(comps.string ?? "/api/explore")
    }

    func searchMedia(query: String, avail: String, limit: Int = 40, discoverWait: Double = 0.7) async throws -> SearchResponse {
        var comps = URLComponents()
        comps.path = "/api/search"
        comps.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "avail", value: avail),
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "wait", value: String(format: "%.1f", discoverWait))
        ]
        return try await request(comps.string ?? "/api/search")
    }

    func fetchDetail(for item: MediaCardItem) async throws -> DetailResponse {
        var comps = URLComponents()
        comps.path = "/api/detail"
        var q: [URLQueryItem] = [URLQueryItem(name: "media_type", value: item.mediaType)]
        // Continue Watching episode cards carry the EPISODE's IMDb/TMDB IDs, not the parent Show's.
        // Omit them when isEpisode == true so the backend resolves the full parent Show across all servers.
        if item.isEpisode != true {
            if let v = item.imdbId, !v.isEmpty { q.append(URLQueryItem(name: "imdb_id", value: v)) }
            if let v = item.tmdbId, !v.isEmpty { q.append(URLQueryItem(name: "tmdb_id", value: v)) }
        }
        let sid = [item.serverId, item.availability.primary?.serverId]
            .compactMap { $0 }
            .first(where: { !$0.isEmpty })
        if let sid {
            q.append(URLQueryItem(name: "server_id", value: sid))
        }
        let rk = [
            item.showRatingKey,
            item.ratingKey,
            item.availability.primary?.showRatingKey,
            item.availability.primary?.ratingKey
        ]
            .compactMap { $0 }
            .first(where: { !$0.isEmpty })
        if let rk {
            q.append(URLQueryItem(name: "rating_key", value: rk))
        }
        if !item.title.isEmpty { q.append(URLQueryItem(name: "title", value: item.title)) }
        if item.year > 0 { q.append(URLQueryItem(name: "year", value: String(item.year))) }
        if let drk = item.discoverRatingKey, !drk.isEmpty {
            q.append(URLQueryItem(name: "discover_rating_key", value: drk))
        }
        comps.queryItems = q
        return try await request(comps.string ?? "/api/detail")
    }

    func fetchPersonDetail(name: String, tagKey: String = "") async throws -> PersonDetailResponse {
        var comps = URLComponents()
        comps.path = "/api/person"
        var q: [URLQueryItem] = []
        if !name.isEmpty { q.append(URLQueryItem(name: "name", value: name)) }
        if !tagKey.isEmpty { q.append(URLQueryItem(name: "tag_key", value: tagKey)) }
        comps.queryItems = q
        return try await request(comps.string ?? "/api/person", timeout: 25)
    }

    func dismissRecommendation(item: MediaCardItem, tab: String, avail: String) async throws -> DismissRecommendationResponse {
        try await request("/api/recommendations/dismiss", method: "POST", body: [
            "item_id": item.id,
            "media_type": item.mediaType,
            "title": item.title,
            "original_title": item.originalTitle ?? "",
            "year": item.year,
            "imdb_id": item.imdbId ?? "",
            "tmdb_id": item.tmdbId ?? "",
            "tab": tab,
            "avail": avail
        ])
    }

    func removeContinueWatching(item: MediaCardItem, tab: String, avail: String) async throws -> RemoveContinueResponse {
        let primary = item.availability.primary
        return try await request("/api/continue/remove", method: "POST", body: [
            "server_id": (item.serverId?.isEmpty == false ? item.serverId! : (primary?.serverId ?? "")),
            "rating_key": (item.ratingKey?.isEmpty == false ? item.ratingKey! : (primary?.ratingKey ?? "")),
            "show_rating_key": (item.showRatingKey?.isEmpty == false ? item.showRatingKey! : (primary?.showRatingKey ?? "")),
            "title": item.title,
            "tab": tab,
            "avail": avail
        ])
    }

    func fetchDismissedRecommendations() async throws -> DismissedRecommendationsResponse {
        try await request("/api/recommendations/dismissed")
    }

    func clearDismissedRecommendations() async throws -> ClearDismissedResponse {
        try await request("/api/recommendations/dismiss", method: "DELETE")
    }

    func fetchSeasons(serverId: String, showRatingKey: String) async throws -> SeasonsResponse {
        let sid = serverId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? serverId
        let rk = showRatingKey.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? showRatingKey
        return try await request("/api/seasons/\(sid)/\(rk)")
    }

    // MARK: - Playback, Progress & Track Prefs

    func fetchSourceLangs(serverId: String, ratingKey: String, mediaType: String) async throws -> SourceLangs {
        let sid = serverId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? serverId
        let rk = ratingKey.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ratingKey
        let q = mediaType.isEmpty ? "" : "?media_type=\(mediaType)"
        // The server waits up to 25 s per Plex call on slow shared servers (2 calls for a series).
        return try await request("/api/source-langs/\(sid)/\(rk)\(q)", timeout: 60)
    }

    func fetchPlayback(serverId: String, ratingKey: String) async throws -> PlaybackInfo {
        let sid = serverId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? serverId
        let rk = ratingKey.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ratingKey
        return try await request("/api/playback/\(sid)/\(rk)", timeout: 25)
    }

    func startAppleHLS(
        serverId: String,
        ratingKey: String,
        partId: String,
        start: Double,
        audioOrdinal: Int,
        clientKey: String,
        subStreamId: String = "",
        audioOffsetMs: Int = 0
    ) async throws -> AppleHLSSessionResponse {
        let sid = serverId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? serverId
        let rk = ratingKey.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ratingKey
        let pid = partId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? partId
        var comps = URLComponents()
        comps.path = "/api/apple-hls/\(sid)/\(rk)/\(pid)/session"
        var qItems = [
            URLQueryItem(name: "start", value: String(format: "%.3f", max(0.0, start))),
            URLQueryItem(name: "audio_ordinal", value: String(max(0, audioOrdinal))),
            URLQueryItem(name: "client_key", value: clientKey),
            URLQueryItem(name: "abs_subs", value: "1")
        ]
        if !subStreamId.isEmpty {
            qItems.append(URLQueryItem(name: "sub_stream_id", value: subStreamId))
        }
        if audioOffsetMs != 0 {
            qItems.append(URLQueryItem(name: "audio_offset_ms", value: String(max(-2000, min(2000, audioOffsetMs)))))
        }
        comps.queryItems = qItems
        return try await request(comps.string ?? "/api/apple-hls/\(sid)/\(rk)/\(pid)/session", timeout: 80)
    }

    func stopAppleHLS(sessionId: String) async {
        let sid = sessionId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? sessionId
        guard !sid.isEmpty else { return }
        let _: SimpleOKResponse? = try? await request("/api/apple-hls/s/\(sid)", method: "DELETE", timeout: 6)
    }

    func fetchSubtitleVTT(pathOrURL: String) async throws -> (text: String, isComplete: Bool, isPartial: Bool, windowEndSec: Double) {
        guard let url = resolveURL(pathOrURL) else {
            throw PFAPIError.invalidURL
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 25
        req.setValue("text/vtt, text/plain, */*", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw PFAPIError.httpError(code, "Không tải được phụ đề WebVTT")
        }
        let text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        let hlsFlag = http.value(forHTTPHeaderField: "X-HLS-Complete")
        let partialFlag = http.value(forHTTPHeaderField: "X-Sub-Partial")
        let winEnd = Double(http.value(forHTTPHeaderField: "X-Sub-Window-End") ?? "") ?? 0.0
        let isPartial = (partialFlag == "1")
        // Non-HLS endpoints omit X-HLS-Complete and return full VTT once -> treat as complete unless partial window
        let isComplete = !isPartial && ((hlsFlag == nil) || (hlsFlag == "1"))
        return (text, isComplete, isPartial, winEnd)
    }

    /// Chinese + pinyin + Vietnamese cues. The server answers with the part around `start` first and says
    /// `complete: false` until the whole film has been read.
    func fetchDualSubtitle(path: String, start: Double, hlsSessionId: String) async throws -> DualSubResponse {
        let sep = path.contains("?") ? "&" : "?"
        var full = "\(path)\(sep)start=\(Int(max(0.0, start)))"
        if !hlsSessionId.isEmpty {
            full += "&hls=\(hlsSessionId)"
        }
        return try await request(full, timeout: 30)
    }

    func fetchSubtitleBitmap(pathOrURL: String, since: Int = 0) async throws -> BitmapSubtitleResponse {
        var resolvedPath = pathOrURL
        if since > 0 {
            let sep = pathOrURL.contains("?") ? "&" : "?"
            resolvedPath = "\(pathOrURL)\(sep)since=\(since)"
        }
        return try await request(resolvedPath, timeout: 75)
    }

    @discardableResult
    func reportProgress(
        serverId: String,
        ratingKey: String,
        state: String,
        timeMs: Int64,
        durationMs: Int64,
        clientName: String = "PlexFlix Apple TV"
    ) async throws -> SimpleOKResponse {
        try await request("/api/progress", method: "POST", body: [
            "server_id": serverId,
            "rating_key": ratingKey,
            "state": state,
            "time_ms": timeMs,
            "duration_ms": durationMs,
            "client_name": clientName
        ])
    }

    /// Direct-to-Plex timeline & auto-scrobble sync (zero middleman, matching Android PlexSyncClient).
    func syncDirectToPlex(
        sync: PlexSyncInfo,
        state: String,
        timeMs: Int64,
        durationMs: Int64,
        allowScrobble: Bool = true
    ) async {
        guard !sync.timelineUrl.isEmpty, !sync.token.isEmpty else { return }
        guard var comps = URLComponents(string: sync.timelineUrl) else { return }
        let reachedEnd = durationMs > 0 && Double(timeMs) / Double(durationMs) >= 0.90
        let timelineTimeMs: Int64 = (reachedEnd && state == "stopped") ? 0 : max(0, timeMs)
        comps.queryItems = [
            URLQueryItem(name: "ratingKey", value: sync.ratingKey),
            URLQueryItem(name: "key", value: "/library/metadata/\(sync.ratingKey)"),
            URLQueryItem(name: "identifier", value: "com.plexapp.plugins.library"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "time", value: String(timelineTimeMs)),
            URLQueryItem(name: "duration", value: String(max(0, durationMs))),
            URLQueryItem(name: "playbackTime", value: String(timelineTimeMs))
        ]
        if let url = comps.url {
            var req = URLRequest(url: url)
            req.setValue(sync.token, forHTTPHeaderField: "X-Plex-Token")
            req.setValue(sync.clientId.isEmpty ? "plexflix-appletv-001" : sync.clientId, forHTTPHeaderField: "X-Plex-Client-Identifier")
            req.setValue("PlexFlix Apple TV", forHTTPHeaderField: "X-Plex-Product")
            req.setValue("1.0.0", forHTTPHeaderField: "X-Plex-Version")
            req.setValue("tvOS", forHTTPHeaderField: "X-Plex-Platform")
            req.setValue("Apple TV 4K", forHTTPHeaderField: "X-Plex-Device-Name")
            req.setValue("plexflix-tvos-\(sync.ratingKey)", forHTTPHeaderField: "X-Plex-Session-Identifier")
            _ = try? await directPlexSession.data(for: req)
        }

        if allowScrobble, reachedEnd,
           !sync.scrobbleUrl.isEmpty,
           var sComps = URLComponents(string: sync.scrobbleUrl) {
            sComps.queryItems = [
                URLQueryItem(name: "identifier", value: "com.plexapp.plugins.library"),
                URLQueryItem(name: "key", value: sync.ratingKey)
            ]
            if let sUrl = sComps.url {
                var sReq = URLRequest(url: sUrl)
                sReq.setValue(sync.token, forHTTPHeaderField: "X-Plex-Token")
                sReq.setValue(sync.clientId.isEmpty ? "plexflix-appletv-001" : sync.clientId, forHTTPHeaderField: "X-Plex-Client-Identifier")
                _ = try? await directPlexSession.data(for: sReq)
            }
        }
    }

    func saveTrackPrefs(_ payload: [String: Any]) async {
        let _: SimpleOKResponse? = try? await request("/api/track-prefs", method: "POST", body: payload)
    }

    func setWatched(serverId: String, ratingKey: String, watched: Bool) async throws -> SimpleOKResponse {
        try await request("/api/watched", method: "POST", body: [
            "server_id": serverId,
            "rating_key": ratingKey,
            "watched": watched
        ])
    }

    func toggleWatchlist(action: String, item: MediaCardItem) async throws -> SimpleOKResponse {
        var body: [String: Any] = [
            "action": action,
            "title": item.title,
            "year": item.year,
            "media_type": item.mediaType
        ]
        if let v = item.discoverRatingKey, !v.isEmpty { body["discover_rating_key"] = v }
        if let v = item.imdbId, !v.isEmpty { body["imdb_id"] = v }
        if let v = item.tmdbId, !v.isEmpty { body["tmdb_id"] = v }
        if let v = item.plexGuid, !v.isEmpty { body["plex_guid"] = v }
        return try await request("/api/watchlist", method: "POST", body: body)
    }

    // MARK: - Playlists

    func fetchPlaylists(refresh: Bool = false) async throws -> PlaylistsResponse {
        try await request("/api/playlists?refresh=\(refresh ? "1" : "0")")
    }

    func fetchPlaylistDetail(serverId: String, playlistId: String) async throws -> PlexPlaylistDetail {
        let sid = serverId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? serverId
        let pid = playlistId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? playlistId
        return try await request("/api/playlists/\(sid)/\(pid)")
    }

    func createPlaylist(serverId: String, title: String, ratingKey: String) async throws -> SimpleOKResponse {
        try await request("/api/playlists", method: "POST", body: [
            "server_id": serverId,
            "title": title,
            "rating_key": ratingKey
        ])
    }

    func addPlaylistItem(serverId: String, playlistId: String, ratingKey: String) async throws -> SimpleOKResponse {
        let sid = serverId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? serverId
        let pid = playlistId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? playlistId
        return try await request("/api/playlists/\(sid)/\(pid)/items", method: "POST", body: [
            "rating_key": ratingKey
        ])
    }

    func removePlaylistItem(serverId: String, playlistId: String, playlistItemId: String) async throws -> SimpleOKResponse {
        let sid = serverId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? serverId
        let pid = playlistId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? playlistId
        let iid = playlistItemId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? playlistItemId
        return try await request("/api/playlists/\(sid)/\(pid)/items/\(iid)", method: "DELETE")
    }

    func deletePlaylist(serverId: String, playlistId: String) async throws -> SimpleOKResponse {
        let sid = serverId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? serverId
        let pid = playlistId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? playlistId
        return try await request("/api/playlists/\(sid)/\(pid)", method: "DELETE")
    }

    // MARK: - Status, Settings & Plex PIN

    func fetchStatus() async throws -> AppStatus {
        try await request("/api/status")
    }

    func triggerSync() async throws -> SimpleOKResponse {
        try await request("/api/sync", method: "POST")
    }

    func fetchSettings() async throws -> AppSettings {
        try await request("/api/settings")
    }

    func updateSettings(_ payload: [String: Any]) async throws -> SimpleOKResponse {
        try await request("/api/settings", method: "POST", body: payload)
    }

    func createPlexPin() async throws -> PlexPinResponse {
        try await request("/api/auth/pin", method: "POST")
    }

    func checkPlexPin(pinId: Int) async throws -> PlexPinCheckResponse {
        try await request("/api/auth/pin/\(pinId)")
    }

    // MARK: - System Capabilities & Media Jobs (Funky_NAS / Ser7 GPU)

    func fetchCapabilities(refresh: Bool = false) async throws -> SystemCapabilities {
        try await request("/api/system/capabilities?refresh=\(refresh ? "1" : "0")")
    }

    func fetchJobPreflight(
        serverId: String,
        ratingKey: String,
        mediaType: String,
        seasonNum: Int? = nil,
        episodeRange: String? = nil
    ) async throws -> JobPreflight {
        var comps = URLComponents()
        comps.path = "/api/jobs/preflight"
        var q: [URLQueryItem] = [
            URLQueryItem(name: "server_id", value: serverId),
            URLQueryItem(name: "rating_key", value: ratingKey),
            URLQueryItem(name: "media_type", value: mediaType)
        ]
        if let s = seasonNum, s > 0 { q.append(URLQueryItem(name: "season_num", value: String(s))) }
        if let r = episodeRange, !r.isEmpty { q.append(URLQueryItem(name: "episode_range", value: r)) }
        comps.queryItems = q
        return try await request(comps.string ?? "/api/jobs/preflight", timeout: 25)
    }

    func fetchJobs(refreshCaps: Bool = false) async throws -> JobsResponse {
        try await request("/api/jobs?refresh_caps=\(refreshCaps ? "1" : "0")")
    }

    func enqueueDownloadJob(_ payload: [String: Any]) async throws -> SimpleOKResponse {
        try await request("/api/jobs/download", method: "POST", body: payload)
    }

    func enqueueVoiceoverJob(_ payload: [String: Any]) async throws -> SimpleOKResponse {
        try await request("/api/jobs/voiceover", method: "POST", body: payload)
    }

    func stopJob(_ jobId: String) async throws -> SimpleOKResponse {
        let jid = jobId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? jobId
        return try await request("/api/jobs/\(jid)/stop", method: "POST")
    }

    func retryJob(_ jobId: String) async throws -> SimpleOKResponse {
        let jid = jobId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? jobId
        return try await request("/api/jobs/\(jid)/retry", method: "POST")
    }

    func deleteJob(_ jobId: String) async throws -> SimpleOKResponse {
        let jid = jobId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? jobId
        return try await request("/api/jobs/\(jid)", method: "DELETE")
    }

    func fetchJobLog(_ jobId: String, tail: Int = 120) async throws -> JobLogResponse {
        let jid = jobId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? jobId
        return try await request("/api/jobs/\(jid)/log?tail=\(tail)")
    }

    func logClientEvent(event: String, detail: String, sessionId: String = "", ratingKey: String = "") async {
        let body: [String: Any] = [
            "event": event,
            "detail": detail,
            "session_id": sessionId,
            "rating_key": ratingKey
        ]
        let _: SimpleOKResponse? = try? await request("/api/client-log", method: "POST", body: body, timeout: 4.0)
    }
}
