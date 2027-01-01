import Foundation

// MARK: - Flexible Bool (handles JSON booleans AND SQLite 0/1 integers)

struct FlexBool: Codable, Hashable {
    let value: Bool

    init(_ value: Bool = false) {
        self.value = value
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let b = try? container.decode(Bool.self) {
            self.value = b
        } else if let i = try? container.decode(Int.self) {
            self.value = i != 0
        } else if let s = try? container.decode(String.self) {
            self.value = (s == "1" || s.lowercased() == "true")
        } else {
            self.value = false
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(value)
    }
}

// MARK: - Navigation & Filter Enums

enum AppSection: String, CaseIterable, Identifiable {
    case search
    case forYou = "for_you"
    case cnPrestige = "cn_prestige"
    case explore
    case movies
    case series
    case watchlist
    case uhd
    case tasks
    case settings

    var id: String { rawValue }

    var label: String {
        switch self {
        case .search: return "Tìm kiếm"
        case .forYou: return "For You"
        case .cnPrestige: return "Chính Kịch"
        case .explore: return "Khám phá"
        case .movies: return "Phim Lẻ"
        case .series: return "Phim Bộ"
        case .watchlist: return "Lưu & List"
        case .uhd: return "4K"
        case .tasks: return "Tác vụ"
        case .settings: return "Cài đặt"
        }
    }

    var symbolName: String {
        switch self {
        case .search: return "magnifyingglass"
        case .forYou: return "house.fill"
        case .cnPrestige: return "rosette"
        case .explore: return "safari.fill"
        case .movies: return "film.fill"
        case .series: return "tv.fill"
        case .watchlist: return "bookmark.fill"
        case .uhd: return "4k.tv.fill"
        case .tasks: return "square.stack.3d.up.fill"
        case .settings: return "gearshape.fill"
        }
    }

    var isFeedTab: Bool {
        switch self {
        case .forYou, .cnPrestige, .movies, .series, .uhd:
            return true
        default:
            return false
        }
    }

    static let mainRailItems: [AppSection] = [
        .search, .forYou, .cnPrestige, .explore, .movies, .series, .watchlist
    ]
}

enum AvailFilter: String, CaseIterable, Identifiable {
    case all
    case available
    case unavailable

    var id: String { rawValue }

    var label: String {
        switch self {
        case .all: return "Tất cả"
        case .available: return "Có sẵn"
        case .unavailable: return "Chưa có"
        }
    }
}

// MARK: - Media Catalog & Feeds

struct MediaSource: Codable, Hashable, Identifiable {
    var id: String { "\(serverId):\(ratingKey)" }
    let serverId: String
    let serverName: String
    let sectionTitle: String?
    let ratingKey: String
    let showRatingKey: String?
    let resolution: String?
    let is4k: Bool?
    let isHdr: Bool?
    let videoCodec: String?
    let audioCodec: String?
    let audioChannels: Int?
    let viewOffsetMs: Int64?
    let viewCount: Int?

    enum CodingKeys: String, CodingKey {
        case serverId = "server_id"
        case serverName = "server_name"
        case sectionTitle = "section_title"
        case ratingKey = "rating_key"
        case showRatingKey = "show_rating_key"
        case resolution
        case is4k = "is_4k"
        case isHdr = "is_hdr"
        case videoCodec = "video_codec"
        case audioCodec = "audio_codec"
        case audioChannels = "audio_channels"
        case viewOffsetMs = "view_offset_ms"
        case viewCount = "view_count"
    }

    var isFunkyNas: Bool {
        let low = serverName.lowercased()
        return low.contains("funky") && low.contains("nas")
    }
}

/// /api/source-langs: Vietnamese audio / Vietnamese & English subtitles of one source (detail info box).
struct SourceLangs: Decodable, Hashable {
    let ok: Bool
    let label: String
    let scopeNote: String
    let error: String

    enum CodingKeys: String, CodingKey {
        case ok, label, error
        case scopeNote = "scope_note"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = (try? c.decode(Bool.self, forKey: .ok)) ?? false
        label = (try? c.decode(String.self, forKey: .label)) ?? ""
        scopeNote = (try? c.decode(String.self, forKey: .scopeNote)) ?? ""
        error = (try? c.decode(String.self, forKey: .error)) ?? ""
    }

    init(ok: Bool, label: String = "", scopeNote: String = "", error: String = "") {
        self.ok = ok
        self.label = label
        self.scopeNote = scopeNote
        self.error = error
    }
}

struct Availability: Codable, Hashable {
    let available: Bool
    let serverCount: Int
    let bestResolution: String?
    let is4k: Bool
    let isHdr: Bool?
    let primary: MediaSource?
    let sources: [MediaSource]

    enum CodingKeys: String, CodingKey {
        case available
        case serverCount = "server_count"
        case bestResolution = "best_resolution"
        case is4k = "is_4k"
        case isHdr = "is_hdr"
        case primary
        case sources
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        available = (try? c.decode(Bool.self, forKey: .available)) ?? false
        serverCount = (try? c.decode(Int.self, forKey: .serverCount)) ?? 0
        bestResolution = try? c.decode(String.self, forKey: .bestResolution)
        is4k = (try? c.decode(Bool.self, forKey: .is4k)) ?? false
        isHdr = try? c.decode(Bool.self, forKey: .isHdr)
        primary = try? c.decode(MediaSource.self, forKey: .primary)
        sources = (try? c.decode([MediaSource].self, forKey: .sources)) ?? []
    }

    static let empty = Availability(available: false, serverCount: 0, bestResolution: nil, is4k: false, isHdr: false, primary: nil, sources: [])

    init(available: Bool, serverCount: Int, bestResolution: String?, is4k: Bool, isHdr: Bool?, primary: MediaSource?, sources: [MediaSource]) {
        self.available = available
        self.serverCount = serverCount
        self.bestResolution = bestResolution
        self.is4k = is4k
        self.isHdr = isHdr
        self.primary = primary
        self.sources = sources
    }
}

struct CastMember: Codable, Hashable, Identifiable {
    var id: String { "\(kind ?? "actor"):\(tagKey?.isEmpty == false ? tagKey! : name.lowercased())" }
    let name: String
    let role: String?
    let thumb: String?
    let tagKey: String?
    let kind: String?

    enum CodingKeys: String, CodingKey {
        case name, role, thumb, kind
        case tagKey = "tag_key"
    }

    init(name: String, role: String? = nil, thumb: String? = nil, tagKey: String? = nil, kind: String? = "actor") {
        self.name = name
        self.role = role
        self.thumb = thumb
        self.tagKey = tagKey
        self.kind = kind
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        role = try? c.decode(String.self, forKey: .role)
        thumb = try? c.decode(String.self, forKey: .thumb)
        tagKey = try? c.decode(String.self, forKey: .tagKey)
        kind = try? c.decode(String.self, forKey: .kind)
    }
}

struct PersonInfo: Codable, Hashable {
    let name: String
    let tagKey: String?
    let thumb: String?
    let knownFor: String?
    let birthday: String?
    let deathday: String?
    let birthplace: String?
    let summary: String?
    let libraryCount: Int
    let creditsCount: Int

    enum CodingKeys: String, CodingKey {
        case name, thumb, birthday, deathday, birthplace, summary
        case tagKey = "tag_key"
        case knownFor = "known_for"
        case libraryCount = "library_count"
        case creditsCount = "credits_count"
    }

    init(
        name: String,
        tagKey: String? = nil,
        thumb: String? = nil,
        knownFor: String? = nil,
        birthday: String? = nil,
        deathday: String? = nil,
        birthplace: String? = nil,
        summary: String? = nil,
        libraryCount: Int = 0,
        creditsCount: Int = 0
    ) {
        self.name = name
        self.tagKey = tagKey
        self.thumb = thumb
        self.knownFor = knownFor
        self.birthday = birthday
        self.deathday = deathday
        self.birthplace = birthplace
        self.summary = summary
        self.libraryCount = libraryCount
        self.creditsCount = creditsCount
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        tagKey = try? c.decode(String.self, forKey: .tagKey)
        thumb = try? c.decode(String.self, forKey: .thumb)
        knownFor = try? c.decode(String.self, forKey: .knownFor)
        birthday = try? c.decode(String.self, forKey: .birthday)
        deathday = try? c.decode(String.self, forKey: .deathday)
        birthplace = try? c.decode(String.self, forKey: .birthplace)
        summary = try? c.decode(String.self, forKey: .summary)
        libraryCount = (try? c.decode(Int.self, forKey: .libraryCount)) ?? 0
        creditsCount = (try? c.decode(Int.self, forKey: .creditsCount)) ?? 0
    }
}

struct PersonDetailResponse: Codable {
    let person: PersonInfo
    let libraryItems: [MediaCardItem]
    let discoverItems: [MediaCardItem]

    enum CodingKeys: String, CodingKey {
        case person
        case libraryItems = "library_items"
        case discoverItems = "discover_items"
    }

    init(person: PersonInfo, libraryItems: [MediaCardItem], discoverItems: [MediaCardItem]) {
        self.person = person
        self.libraryItems = libraryItems
        self.discoverItems = discoverItems
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        person = (try? c.decode(PersonInfo.self, forKey: .person)) ?? PersonInfo(name: "")
        libraryItems = (try? c.decode([MediaCardItem].self, forKey: .libraryItems)) ?? []
        discoverItems = (try? c.decode([MediaCardItem].self, forKey: .discoverItems)) ?? []
    }
}

struct MediaCardItem: Codable, Hashable, Identifiable {
    let id: String
    let mediaType: String
    let title: String
    let originalTitle: String?
    let episodeTitle: String?
    let seasonNum: Int?
    let episodeNum: Int?
    let isEpisode: Bool?
    let serverId: String?
    let serverName: String?
    let ratingKey: String?
    let showRatingKey: String?
    let year: Int
    let imdbId: String?
    let tmdbId: String?
    let plexGuid: String?
    let discoverRatingKey: String?
    let rating: Double
    let imdbRating: Double?
    let summary: String
    let tagline: String?
    let contentRating: String?
    let studio: String?
    let genres: [String]?
    let countries: [String]?
    let directors: [String]?
    let cast: [String]?
    let castDetails: [CastMember]?
    let directorsDetails: [CastMember]?
    let characterRole: String?
    let durationMs: Int64?
    let leafCount: Int?
    let watched: Bool?
    let viewOffsetMs: Int64?
    let progressPct: Double?
    let poster: String
    let backdrop: String
    let episodeThumb: String?
    var inWatchlist: Bool?
    let matchScore: Int?
    let badgeHint: String?
    let trailerYoutubeId: String?
    let availability: Availability

    enum CodingKeys: String, CodingKey {
        case id
        case mediaType = "media_type"
        case title
        case originalTitle = "original_title"
        case episodeTitle = "episode_title"
        case seasonNum = "season_num"
        case episodeNum = "episode_num"
        case isEpisode = "is_episode"
        case serverId = "server_id"
        case serverName = "server_name"
        case ratingKey = "rating_key"
        case showRatingKey = "show_rating_key"
        case year
        case imdbId = "imdb_id"
        case tmdbId = "tmdb_id"
        case plexGuid = "plex_guid"
        case discoverRatingKey = "discover_rating_key"
        case rating
        case imdbRating = "imdb_rating"
        case summary
        case tagline
        case contentRating = "content_rating"
        case studio
        case genres
        case countries
        case directors
        case cast
        case castDetails = "cast_details"
        case directorsDetails = "directors_details"
        case characterRole = "character_role"
        case durationMs = "duration_ms"
        case leafCount = "leaf_count"
        case watched
        case viewOffsetMs = "view_offset_ms"
        case progressPct = "progress_pct"
        case poster
        case backdrop
        case episodeThumb = "episode_thumb"
        case inWatchlist = "in_watchlist"
        case matchScore = "match_score"
        case badgeHint = "badge_hint"
        case trailerYoutubeId = "trailer_youtube_id"
        case availability
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? UUID().uuidString
        mediaType = (try? c.decode(String.self, forKey: .mediaType)) ?? "movie"
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        originalTitle = try? c.decode(String.self, forKey: .originalTitle)
        episodeTitle = try? c.decode(String.self, forKey: .episodeTitle)
        seasonNum = try? c.decode(Int.self, forKey: .seasonNum)
        episodeNum = try? c.decode(Int.self, forKey: .episodeNum)
        isEpisode = try? c.decode(Bool.self, forKey: .isEpisode)
        serverId = try? c.decode(String.self, forKey: .serverId)
        serverName = try? c.decode(String.self, forKey: .serverName)
        ratingKey = try? c.decode(String.self, forKey: .ratingKey)
        showRatingKey = try? c.decode(String.self, forKey: .showRatingKey)
        year = (try? c.decode(Int.self, forKey: .year)) ?? 0
        imdbId = try? c.decode(String.self, forKey: .imdbId)
        tmdbId = try? c.decode(String.self, forKey: .tmdbId)
        plexGuid = try? c.decode(String.self, forKey: .plexGuid)
        discoverRatingKey = try? c.decode(String.self, forKey: .discoverRatingKey)
        rating = (try? c.decode(Double.self, forKey: .rating)) ?? 0
        imdbRating = try? c.decode(Double.self, forKey: .imdbRating)
        summary = (try? c.decode(String.self, forKey: .summary)) ?? ""
        tagline = try? c.decode(String.self, forKey: .tagline)
        contentRating = try? c.decode(String.self, forKey: .contentRating)
        studio = try? c.decode(String.self, forKey: .studio)
        genres = try? c.decode([String].self, forKey: .genres)
        countries = try? c.decode([String].self, forKey: .countries)
        directors = try? c.decode([String].self, forKey: .directors)
        cast = try? c.decode([String].self, forKey: .cast)
        castDetails = try? c.decode([CastMember].self, forKey: .castDetails)
        directorsDetails = try? c.decode([CastMember].self, forKey: .directorsDetails)
        characterRole = try? c.decode(String.self, forKey: .characterRole)
        durationMs = try? c.decode(Int64.self, forKey: .durationMs)
        leafCount = try? c.decode(Int.self, forKey: .leafCount)
        watched = try? c.decode(Bool.self, forKey: .watched)
        viewOffsetMs = try? c.decode(Int64.self, forKey: .viewOffsetMs)
        progressPct = try? c.decode(Double.self, forKey: .progressPct)
        poster = (try? c.decode(String.self, forKey: .poster)) ?? ""
        backdrop = (try? c.decode(String.self, forKey: .backdrop)) ?? ""
        episodeThumb = try? c.decode(String.self, forKey: .episodeThumb)
        inWatchlist = try? c.decode(Bool.self, forKey: .inWatchlist)
        matchScore = try? c.decode(Int.self, forKey: .matchScore)
        badgeHint = try? c.decode(String.self, forKey: .badgeHint)
        trailerYoutubeId = try? c.decode(String.self, forKey: .trailerYoutubeId)
        availability = (try? c.decode(Availability.self, forKey: .availability)) ?? .empty
    }

    var effectiveRating: Double {
        if let r = imdbRating, r > 0 { return r }
        return rating
    }

    var isShow: Bool { mediaType == "show" }

    var episodeCodeBadge: String? {
        guard isEpisode == true, let s = seasonNum, let e = episodeNum, s > 0 || e > 0 else { return nil }
        return String(format: "S%02dE%02d", s, e)
    }

    var formattedEpisodeSubtitle: String? {
        guard isEpisode == true else { return nil }
        let raw = (episodeTitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty {
            if let e = episodeNum, e > 0 { return "Tập \(e)" }
            return episodeCodeBadge
        }
        if let regex = try? NSRegularExpression(pattern: "^(?:episode|ep\\.?|tập|tap)\\s*0*(\\d+)$", options: [.caseInsensitive]),
           let match = regex.firstMatch(in: raw, range: NSRange(raw.startIndex..., in: raw)),
           let numRange = Range(match.range(at: 1), in: raw),
           let num = Int(raw[numRange]) {
            return "Tập \(num)"
        }
        return raw
    }

    var effectiveProgress: Double {
        let bestOffset = max(viewOffsetMs ?? 0, availability.primary?.viewOffsetMs ?? 0)
        if watched == true && bestOffset < 5_000 {
            return 0.0
        }
        if let pct = progressPct, pct > 0.1 {
            return min(1.0, max(0.0, pct / 100.0))
        }
        if bestOffset >= 5_000, let dur = durationMs, dur > 0 {
            return min(1.0, max(0.015, Double(bestOffset) / Double(dur)))
        }
        return 0.0
    }

    var hasResumeProgress: Bool {
        let primaryOffset = availability.primary?.viewOffsetMs ?? 0
        if max(viewOffsetMs ?? 0, primaryOffset) >= 5_000 { return true }
        if effectiveProgress > 0.002 { return true }
        return false
    }

    init(
        id: String,
        mediaType: String,
        title: String,
        originalTitle: String?,
        episodeTitle: String?,
        seasonNum: Int?,
        episodeNum: Int?,
        isEpisode: Bool?,
        serverId: String?,
        serverName: String?,
        ratingKey: String?,
        showRatingKey: String?,
        year: Int,
        imdbId: String?,
        tmdbId: String?,
        plexGuid: String?,
        discoverRatingKey: String?,
        rating: Double,
        imdbRating: Double?,
        summary: String,
        tagline: String?,
        contentRating: String?,
        studio: String?,
        genres: [String]?,
        countries: [String]?,
        directors: [String]?,
        cast: [String]?,
        castDetails: [CastMember]? = nil,
        directorsDetails: [CastMember]? = nil,
        characterRole: String? = nil,
        durationMs: Int64?,
        leafCount: Int?,
        watched: Bool?,
        viewOffsetMs: Int64?,
        progressPct: Double?,
        poster: String,
        backdrop: String,
        episodeThumb: String?,
        inWatchlist: Bool?,
        matchScore: Int?,
        badgeHint: String?,
        trailerYoutubeId: String?,
        availability: Availability
    ) {
        self.id = id
        self.mediaType = mediaType
        self.title = title
        self.originalTitle = originalTitle
        self.episodeTitle = episodeTitle
        self.seasonNum = seasonNum
        self.episodeNum = episodeNum
        self.isEpisode = isEpisode
        self.serverId = serverId
        self.serverName = serverName
        self.ratingKey = ratingKey
        self.showRatingKey = showRatingKey
        self.year = year
        self.imdbId = imdbId
        self.tmdbId = tmdbId
        self.plexGuid = plexGuid
        self.discoverRatingKey = discoverRatingKey
        self.rating = rating
        self.imdbRating = imdbRating
        self.summary = summary
        self.tagline = tagline
        self.contentRating = contentRating
        self.studio = studio
        self.genres = genres
        self.countries = countries
        self.directors = directors
        self.cast = cast
        self.castDetails = castDetails
        self.directorsDetails = directorsDetails
        self.characterRole = characterRole
        self.durationMs = durationMs
        self.leafCount = leafCount
        self.watched = watched
        self.viewOffsetMs = viewOffsetMs
        self.progressPct = progressPct
        self.poster = poster
        self.backdrop = backdrop
        self.episodeThumb = episodeThumb
        self.inWatchlist = inWatchlist
        self.matchScore = matchScore
        self.badgeHint = badgeHint
        self.trailerYoutubeId = trailerYoutubeId
        self.availability = availability
    }

    /// Preserves seed metadata (poster/backdrop/summary/genres/countries/rating/watchlist)
    /// when `/api/detail` returns sparser fields (e.g. external Douban/AniList/JustWatch cards).
    func merged(withFallback seed: MediaCardItem) -> MediaCardItem {
        MediaCardItem(
            id: id.isEmpty ? seed.id : id,
            mediaType: mediaType.isEmpty ? seed.mediaType : mediaType,
            title: title.isEmpty ? seed.title : title,
            originalTitle: (originalTitle?.isEmpty == false) ? originalTitle : seed.originalTitle,
            episodeTitle: (episodeTitle?.isEmpty == false) ? episodeTitle : seed.episodeTitle,
            seasonNum: seasonNum ?? seed.seasonNum,
            episodeNum: episodeNum ?? seed.episodeNum,
            isEpisode: isEpisode ?? seed.isEpisode,
            serverId: (serverId?.isEmpty == false) ? serverId : seed.serverId,
            serverName: (serverName?.isEmpty == false) ? serverName : seed.serverName,
            ratingKey: (ratingKey?.isEmpty == false) ? ratingKey : seed.ratingKey,
            showRatingKey: (showRatingKey?.isEmpty == false) ? showRatingKey : seed.showRatingKey,
            year: year > 0 ? year : seed.year,
            imdbId: (imdbId?.isEmpty == false) ? imdbId : seed.imdbId,
            tmdbId: (tmdbId?.isEmpty == false) ? tmdbId : seed.tmdbId,
            plexGuid: (plexGuid?.isEmpty == false) ? plexGuid : seed.plexGuid,
            discoverRatingKey: (discoverRatingKey?.isEmpty == false) ? discoverRatingKey : seed.discoverRatingKey,
            rating: rating > 0 ? rating : seed.rating,
            imdbRating: (imdbRating ?? 0) > 0 ? imdbRating : seed.imdbRating,
            summary: summary.isEmpty ? seed.summary : summary,
            tagline: (tagline?.isEmpty == false) ? tagline : seed.tagline,
            contentRating: (contentRating?.isEmpty == false) ? contentRating : seed.contentRating,
            studio: (studio?.isEmpty == false) ? studio : seed.studio,
            genres: (genres?.isEmpty == false) ? genres : seed.genres,
            countries: (countries?.isEmpty == false) ? countries : seed.countries,
            directors: (directors?.isEmpty == false) ? directors : seed.directors,
            cast: (cast?.isEmpty == false) ? cast : seed.cast,
            castDetails: (castDetails?.isEmpty == false) ? castDetails : seed.castDetails,
            directorsDetails: (directorsDetails?.isEmpty == false) ? directorsDetails : seed.directorsDetails,
            characterRole: (characterRole?.isEmpty == false) ? characterRole : seed.characterRole,
            durationMs: (durationMs ?? 0) > 0 ? durationMs : seed.durationMs,
            leafCount: (leafCount ?? 0) > 0 ? leafCount : seed.leafCount,
            watched: watched ?? seed.watched,
            viewOffsetMs: (watched == true && (viewOffsetMs ?? 0) < 5_000)
                ? 0
                : ((viewOffsetMs ?? 0) > 0 ? viewOffsetMs : seed.viewOffsetMs),
            progressPct: (watched == true && (viewOffsetMs ?? 0) < 5_000)
                ? 0
                : ((progressPct ?? 0) > 0 ? progressPct : seed.progressPct),
            poster: poster.isEmpty ? seed.poster : poster,
            backdrop: backdrop.isEmpty ? seed.backdrop : backdrop,
            episodeThumb: (episodeThumb?.isEmpty == false) ? episodeThumb : seed.episodeThumb,
            inWatchlist: inWatchlist ?? seed.inWatchlist,
            matchScore: matchScore ?? seed.matchScore,
            badgeHint: (badgeHint?.isEmpty == false) ? badgeHint : seed.badgeHint,
            trailerYoutubeId: (trailerYoutubeId?.isEmpty == false) ? trailerYoutubeId : seed.trailerYoutubeId,
            availability: availability.available || !seed.availability.available ? availability : seed.availability
        )
    }
}

struct FeedRow: Codable, Hashable, Identifiable {
    let id: String
    let title: String
    let subtitle: String?
    let isContinue: Bool?
    let items: [MediaCardItem]

    enum CodingKeys: String, CodingKey {
        case id, title, subtitle, items
        case isContinue = "is_continue"
    }
}

struct HomeFeedStats: Codable, Hashable {
    let totalIndexed: Int
    let uniqueTitles: Int
    let watchlistCount: Int
    let continueCount: Int

    enum CodingKeys: String, CodingKey {
        case totalIndexed = "total_indexed"
        case uniqueTitles = "unique_titles"
        case watchlistCount = "watchlist_count"
        case continueCount = "continue_count"
    }
}

struct HomeFeedResponse: Codable, Hashable {
    let tab: String
    let availFilter: String
    let stats: HomeFeedStats
    let hero: [MediaCardItem]
    let rows: [FeedRow]

    enum CodingKeys: String, CodingKey {
        case tab
        case availFilter = "avail_filter"
        case stats, hero, rows
    }
}

struct DetailResponse: Codable {
    let item: MediaCardItem
    let similar: [MediaCardItem]
}

struct SearchResponse: Codable {
    let query: String
    let items: [MediaCardItem]
    /// Grouped results (Phim lẻ, Phim bộ, Diễn viên & đạo diễn, ...). Absent on old servers.
    let sections: [SearchSection]?
    let discoverPending: Bool?

    enum CodingKeys: String, CodingKey {
        case query, items, sections
        case discoverPending = "discover_pending"
    }
}

struct SearchSection: Codable, Hashable, Identifiable {
    let id: String
    let kind: String
    let title: String
    let items: [MediaCardItem]?
    let people: [SearchPerson]?
}

struct SearchPerson: Codable, Hashable, Identifiable {
    var id: String { tagKey?.isEmpty == false ? tagKey! : name.lowercased() }
    let name: String
    let alias: String?
    let thumb: String?
    let tagKey: String?
    let role: String?
    let libraryCount: Int?

    enum CodingKeys: String, CodingKey {
        case name, alias, thumb, role
        case tagKey = "tag_key"
        case libraryCount = "library_count"
    }

    var castMember: CastMember {
        CastMember(name: name, role: role, thumb: thumb, tagKey: tagKey,
                   kind: role == "Đạo diễn" ? "director" : "actor")
    }
}

// MARK: - Taxonomy & Explore

struct TaxonomyCountry: Codable, Hashable, Identifiable {
    let id: String
    let label: String
    let flag: String
    let count: Int
}

struct TaxonomyGenre: Codable, Hashable, Identifiable {
    let id: String
    let label: String
    let icon: String
    let count: Int
}

struct TaxonomyResponse: Codable {
    let countries: [TaxonomyCountry]
    let genres: [TaxonomyGenre]
}

struct ExploreFeedResponse: Codable {
    let country: String
    let genre: String
    let mediaType: String
    let availFilter: String
    let sortBy: String
    let scopeLabel: String
    let totalMatched: Int
    let hero: [MediaCardItem]
    let rows: [FeedRow]
    let items: [MediaCardItem]

    enum CodingKeys: String, CodingKey {
        case country, genre, hero, rows, items
        case mediaType = "media_type"
        case availFilter = "avail_filter"
        case sortBy = "sort_by"
        case scopeLabel = "scope_label"
        case totalMatched = "total_matched"
    }
}

// MARK: - Seasons & Episodes

struct EpisodeItem: Codable, Hashable, Identifiable {
    var id: String { "\(serverId):\(ratingKey)" }
    let ratingKey: String
    let serverId: String
    let serverName: String?
    let title: String
    let seasonNum: Int
    let episodeNum: Int
    let summary: String?
    let durationMs: Int64
    let viewOffsetMs: Int64
    let viewCount: Int?
    let lastViewedAt: Int64?
    let progressPct: Double?
    let watched: Bool
    let resolution: String?
    let is4k: Bool?
    let thumb: String
    let originallyAvailableAt: String?

    enum CodingKeys: String, CodingKey {
        case ratingKey = "rating_key"
        case serverId = "server_id"
        case serverName = "server_name"
        case title
        case seasonNum = "season_num"
        case episodeNum = "episode_num"
        case summary
        case durationMs = "duration_ms"
        case viewOffsetMs = "view_offset_ms"
        case viewCount = "view_count"
        case lastViewedAt = "last_viewed_at"
        case progressPct = "progress_pct"
        case watched, resolution
        case is4k = "is_4k"
        case thumb
        case originallyAvailableAt = "originally_available_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ratingKey = (try? c.decode(String.self, forKey: .ratingKey)) ?? ""
        serverId = (try? c.decode(String.self, forKey: .serverId)) ?? ""
        serverName = try? c.decode(String.self, forKey: .serverName)
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        seasonNum = (try? c.decode(Int.self, forKey: .seasonNum)) ?? 1
        episodeNum = (try? c.decode(Int.self, forKey: .episodeNum)) ?? 1
        summary = try? c.decode(String.self, forKey: .summary)
        durationMs = (try? c.decode(Int64.self, forKey: .durationMs)) ?? 0
        viewOffsetMs = (try? c.decode(Int64.self, forKey: .viewOffsetMs)) ?? 0
        viewCount = try? c.decode(Int.self, forKey: .viewCount)
        lastViewedAt = try? c.decode(Int64.self, forKey: .lastViewedAt)
        progressPct = try? c.decode(Double.self, forKey: .progressPct)
        watched = (try? c.decode(Bool.self, forKey: .watched)) ?? false
        resolution = try? c.decode(String.self, forKey: .resolution)
        is4k = try? c.decode(Bool.self, forKey: .is4k)
        thumb = (try? c.decode(String.self, forKey: .thumb)) ?? ""
        originallyAvailableAt = try? c.decode(String.self, forKey: .originallyAvailableAt)
    }

    var displayHeading: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let low = trimmed.lowercased()
        if trimmed.isEmpty
            || low == "episode \(episodeNum)"
            || low == "ep \(episodeNum)"
            || low == "ep. \(episodeNum)"
            || low == "tập \(episodeNum)"
            || low == "tap \(episodeNum)" {
            return "Tập \(episodeNum)"
        }
        return "Tập \(episodeNum): \(trimmed)"
    }

    var computedProgress: Double {
        if watched && viewOffsetMs < 5_000 { return 0 }
        if let p = progressPct, p > 0.1 { return min(1.0, p / 100.0) }
        guard durationMs > 0, viewOffsetMs >= 5_000 else { return 0 }
        return min(1.0, max(0.015, Double(viewOffsetMs) / Double(durationMs)))
    }
}

struct SeasonItem: Codable, Hashable, Identifiable {
    var id: String { ratingKey }
    let ratingKey: String
    let title: String
    let seasonNum: Int
    let episodeCount: Int
    let episodes: [EpisodeItem]

    var watchedCount: Int {
        episodes.filter { $0.watched }.count
    }

    var allWatched: Bool {
        !episodes.isEmpty && episodes.allSatisfy { $0.watched }
    }

    enum CodingKeys: String, CodingKey {
        case ratingKey = "rating_key"
        case title
        case seasonNum = "season_num"
        case episodeCount = "episode_count"
        case episodes
    }
}

struct SeasonsResponse: Codable {
    let serverId: String
    let serverName: String
    let showRatingKey: String
    let seasons: [SeasonItem]

    enum CodingKeys: String, CodingKey {
        case serverId = "server_id"
        case serverName = "server_name"
        case showRatingKey = "show_rating_key"
        case seasons
    }
}

// MARK: - Playback Info & Streams

struct VideoStreamInfo: Codable, Hashable, Identifiable {
    let id: String
    let index: Int
    let codec: String
    let profile: String
    let width: Int
    let height: Int
    let bitrate: Int
    let frameRate: Double
    let bitDepth: Int
    let colorSpace: String
    let colorTrc: String
    let dovi: Bool
    let hdr: Bool
    let displayTitle: String

    enum CodingKeys: String, CodingKey {
        case id, index, codec, profile, width, height, bitrate, dovi, hdr
        case frameRate = "frame_rate"
        case bitDepth = "bit_depth"
        case colorSpace = "color_space"
        case colorTrc = "color_trc"
        case displayTitle = "display_title"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? "0"
        index = (try? c.decode(Int.self, forKey: .index)) ?? 0
        codec = (try? c.decode(String.self, forKey: .codec)) ?? ""
        profile = (try? c.decode(String.self, forKey: .profile)) ?? ""
        width = (try? c.decode(Int.self, forKey: .width)) ?? 0
        height = (try? c.decode(Int.self, forKey: .height)) ?? 0
        bitrate = (try? c.decode(Int.self, forKey: .bitrate)) ?? 0
        frameRate = (try? c.decode(Double.self, forKey: .frameRate)) ?? 23.976
        bitDepth = (try? c.decode(Int.self, forKey: .bitDepth)) ?? 8
        colorSpace = (try? c.decode(String.self, forKey: .colorSpace)) ?? ""
        colorTrc = (try? c.decode(String.self, forKey: .colorTrc)) ?? ""
        dovi = (try? c.decode(FlexBool.self, forKey: .dovi))?.value ?? false
        hdr = (try? c.decode(FlexBool.self, forKey: .hdr))?.value ?? false
        displayTitle = (try? c.decode(String.self, forKey: .displayTitle)) ?? ""
    }
}

struct AudioStreamInfo: Codable, Hashable, Identifiable {
    let id: String
    let index: Int
    let audioOrdinal: Int
    let codec: String
    let channels: Int
    let language: String
    let languageCode: String
    let title: String
    let displayTitle: String
    let selected: Bool
    let isDefault: Bool
    let bitrate: Int

    enum CodingKeys: String, CodingKey {
        case id, index, codec, channels, language, title, selected, bitrate
        case audioOrdinal = "audio_ordinal"
        case languageCode = "language_code"
        case displayTitle = "display_title"
        case isDefault = "default"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? "0"
        index = (try? c.decode(Int.self, forKey: .index)) ?? 0
        audioOrdinal = (try? c.decode(Int.self, forKey: .audioOrdinal)) ?? 0
        codec = (try? c.decode(String.self, forKey: .codec)) ?? ""
        channels = (try? c.decode(Int.self, forKey: .channels)) ?? 2
        language = (try? c.decode(String.self, forKey: .language)) ?? ""
        languageCode = (try? c.decode(String.self, forKey: .languageCode)) ?? ""
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        displayTitle = (try? c.decode(String.self, forKey: .displayTitle)) ?? ""
        selected = (try? c.decode(FlexBool.self, forKey: .selected))?.value ?? false
        isDefault = (try? c.decode(FlexBool.self, forKey: .isDefault))?.value ?? false
        bitrate = (try? c.decode(Int.self, forKey: .bitrate)) ?? 0
    }

    var channelLabel: String {
        switch channels {
        case 8: return "7.1"
        case 6: return "5.1"
        case 2: return "Stereo"
        case 1: return "Mono"
        default: return channels > 0 ? "\(channels)ch" : ""
        }
    }

    var cleanLabel: String {
        let base = !displayTitle.isEmpty ? displayTitle : (!title.isEmpty ? title : (!language.isEmpty ? language : "Audio #\(audioOrdinal + 1)"))
        let upperCodec = codec.uppercased()
        if !upperCodec.isEmpty && !base.uppercased().contains(upperCodec) {
            let ch = channelLabel.isEmpty ? "" : " \(channelLabel)"
            return "\(base) (\(upperCodec)\(ch))"
        }
        return base
    }

    var isVietnamese: Bool {
        let code = Self.fold(languageCode)
        if code == "vi" || code == "vie" || code == "vn" || code.hasPrefix("vi-") || code.hasPrefix("vi_") {
            return true
        }
        let combined = [language, title, displayTitle].map(Self.fold).joined(separator: " ")
        if combined.contains("viet") { return true }
        let tokens = combined.split { !$0.isLetter && !$0.isNumber }
        return tokens.contains { $0 == "vi" || $0 == "vie" || $0 == "vn" }
    }

    var isVietnameseDub: Bool {
        let combined = [language, title, displayTitle].map(Self.fold).joined(separator: " ")
        let hasDubWord = combined.contains("thuyet minh")
            || combined.contains("thuyetminh")
            || combined.contains("long tieng")
            || combined.contains("longtieng")
            || combined.contains("dub")
            || combined.contains("voiceover")
        return isVietnamese || hasDubWord
    }

    private static func fold(_ raw: String) -> String {
        raw.replacingOccurrences(of: "đ", with: "d")
            .replacingOccurrences(of: "Đ", with: "D")
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct SubtitleStreamInfo: Codable, Hashable, Identifiable {
    let id: String
    let index: Int
    let subOrdinal: Int
    let embeddedSubOrdinal: Int
    let codec: String
    let language: String
    let languageCode: String
    let languageTag: String?
    let title: String
    let displayTitle: String
    let selected: Bool
    let isDefault: Bool
    let forced: Bool
    let external: Bool
    let imageBased: Bool
    let directSubUrl: String
    let vttUrl: String

    enum CodingKeys: String, CodingKey {
        case id, index, codec, language, title, selected, forced, external
        case subOrdinal = "sub_ordinal"
        case embeddedSubOrdinal = "embedded_sub_ordinal"
        case languageCode = "language_code"
        case languageTag = "language_tag"
        case displayTitle = "display_title"
        case isDefault = "default"
        case imageBased = "image_based"
        case directSubUrl = "direct_sub_url"
        case vttUrl = "vtt_url"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? "0"
        index = (try? c.decode(Int.self, forKey: .index)) ?? 0
        subOrdinal = (try? c.decode(Int.self, forKey: .subOrdinal)) ?? 0
        embeddedSubOrdinal = (try? c.decode(Int.self, forKey: .embeddedSubOrdinal)) ?? -1
        codec = (try? c.decode(String.self, forKey: .codec)) ?? ""
        language = (try? c.decode(String.self, forKey: .language)) ?? ""
        languageCode = (try? c.decode(String.self, forKey: .languageCode)) ?? ""
        languageTag = try? c.decode(String.self, forKey: .languageTag)
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        displayTitle = (try? c.decode(String.self, forKey: .displayTitle)) ?? ""
        selected = (try? c.decode(FlexBool.self, forKey: .selected))?.value ?? false
        isDefault = (try? c.decode(FlexBool.self, forKey: .isDefault))?.value ?? false
        forced = (try? c.decode(FlexBool.self, forKey: .forced))?.value ?? false
        external = (try? c.decode(FlexBool.self, forKey: .external))?.value ?? false
        imageBased = (try? c.decode(FlexBool.self, forKey: .imageBased))?.value ?? false
        directSubUrl = (try? c.decode(String.self, forKey: .directSubUrl)) ?? ""
        vttUrl = (try? c.decode(String.self, forKey: .vttUrl)) ?? ""
    }

    var cleanLabel: String {
        let base = !displayTitle.isEmpty ? displayTitle : (!title.isEmpty ? title : (!language.isEmpty ? language : "Sub #\(subOrdinal + 1)"))
        let badge = codec.uppercased()
        var result = base
        if !badge.isEmpty && !result.uppercased().contains(badge) {
            result += " (\(badge))"
        }
        if external { result += " · Rời" }
        if forced && !result.lowercased().contains("forced") { result += " · Forced" }
        return result
    }
}

/// Chinese + Vietnamese text pair of one media version; missing when the option must not be offered.
struct DualSubInfo: Codable, Hashable {
    let label: String
    let zhId: String
    let viId: String
    let url: String

    enum CodingKeys: String, CodingKey {
        case label, url
        case zhId = "zh_id"
        case viId = "vi_id"
    }
}

struct MediaVersionInfo: Codable, Hashable, Identifiable {
    var id: String { "\(mediaId):\(partId)" }
    let mediaId: String
    let partId: String
    let partKey: String
    let fileName: String
    let sizeBytes: Int64
    let container: String
    let resolution: String
    let is4k: Bool
    let isHdr: Bool
    let bitrate: Int
    let videoCodec: String
    let audioCodec: String
    let audioChannels: Int
    let label: String
    let directUrl: String
    let proxyUrl: String
    let remuxUrl: String
    let smooth60Url: String?
    let webDirectCompatible: Bool
    let videoStreams: [VideoStreamInfo]
    let audioStreams: [AudioStreamInfo]
    let subtitleStreams: [SubtitleStreamInfo]
    let dualSub: DualSubInfo?

    enum CodingKeys: String, CodingKey {
        case mediaId = "media_id"
        case partId = "part_id"
        case partKey = "part_key"
        case fileName = "file_name"
        case sizeBytes = "size_bytes"
        case container, resolution, bitrate, label
        case is4k = "is_4k"
        case isHdr = "is_hdr"
        case videoCodec = "video_codec"
        case audioCodec = "audio_codec"
        case audioChannels = "audio_channels"
        case directUrl = "direct_url"
        case proxyUrl = "proxy_url"
        case remuxUrl = "remux_url"
        case smooth60Url = "smooth60_url"
        case webDirectCompatible = "web_direct_compatible"
        case videoStreams = "video_streams"
        case audioStreams = "audio_streams"
        case subtitleStreams = "subtitle_streams"
        case dualSub = "dual_sub"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mediaId = (try? c.decode(String.self, forKey: .mediaId)) ?? ""
        partId = (try? c.decode(String.self, forKey: .partId)) ?? ""
        partKey = (try? c.decode(String.self, forKey: .partKey)) ?? ""
        fileName = (try? c.decode(String.self, forKey: .fileName)) ?? ""
        sizeBytes = (try? c.decode(Int64.self, forKey: .sizeBytes)) ?? 0
        container = (try? c.decode(String.self, forKey: .container)) ?? "mkv"
        resolution = (try? c.decode(String.self, forKey: .resolution)) ?? ""
        is4k = (try? c.decode(FlexBool.self, forKey: .is4k))?.value ?? false
        isHdr = (try? c.decode(FlexBool.self, forKey: .isHdr))?.value ?? false
        bitrate = (try? c.decode(Int.self, forKey: .bitrate)) ?? 0
        videoCodec = (try? c.decode(String.self, forKey: .videoCodec)) ?? ""
        audioCodec = (try? c.decode(String.self, forKey: .audioCodec)) ?? ""
        audioChannels = (try? c.decode(Int.self, forKey: .audioChannels)) ?? 2
        label = (try? c.decode(String.self, forKey: .label)) ?? ""
        directUrl = (try? c.decode(String.self, forKey: .directUrl)) ?? ""
        proxyUrl = (try? c.decode(String.self, forKey: .proxyUrl)) ?? ""
        remuxUrl = (try? c.decode(String.self, forKey: .remuxUrl)) ?? ""
        smooth60Url = try? c.decode(String.self, forKey: .smooth60Url)
        webDirectCompatible = (try? c.decode(FlexBool.self, forKey: .webDirectCompatible))?.value ?? false
        videoStreams = (try? c.decode([VideoStreamInfo].self, forKey: .videoStreams)) ?? []
        audioStreams = (try? c.decode([AudioStreamInfo].self, forKey: .audioStreams)) ?? []
        subtitleStreams = (try? c.decode([SubtitleStreamInfo].self, forKey: .subtitleStreams)) ?? []
        dualSub = try? c.decode(DualSubInfo.self, forKey: .dualSub)
    }

    var videoHeightEstimate: Int {
        if let h = videoStreams.first?.height, h > 0 { return h }
        let res = resolution.lowercased()
        if is4k || res.contains("4k") || res.contains("2160") { return 2160 }
        if res.contains("1080") { return 1080 }
        if res.contains("720") { return 720 }
        return 480
    }

    var hasVietnameseAudio: Bool {
        audioStreams.contains { $0.isVietnamese }
    }

    var isDubbedVersion: Bool {
        if audioStreams.contains(where: { $0.isVietnameseDub }) { return true }
        let fn = Self.asciiFold(fileName)
        return fn.contains("thuyetminh")
            || fn.contains("thuyet minh")
            || fn.contains("longtieng")
            || fn.contains("long tieng")
            || fn.contains(".vi.")
            || fn.contains("_vi.")
            || fn.contains("vietdub")
            || fn.contains("vi-dub")
    }

    var enrichedLabel: String {
        let base = label.isEmpty ? "\(resolution) · \(videoCodec.uppercased())" : label
        if isDubbedVersion && !Self.asciiFold(base).contains("thuyet minh") {
            return "🎙 Thuyết minh VI · \(base)"
        }
        if hasVietnameseAudio && !Self.asciiFold(base).contains("viet") {
            return "Tiếng Việt · \(base)"
        }
        return base
    }

    var audioLanguagesSummary: String {
        if audioStreams.isEmpty {
            return isDubbedVersion ? "Tiếng Việt (Thuyết minh)" : ""
        }
        var seen = Set<String>()
        var parts: [String] = []
        for a in audioStreams {
            let text: String
            if a.isVietnameseDub {
                text = "🎙 Tiếng Việt (Thuyết minh)"
            } else if !a.language.isEmpty {
                text = a.language
            } else if !a.title.isEmpty {
                text = a.title
            } else {
                text = a.languageCode.uppercased()
            }
            if !text.isEmpty && seen.insert(text.lowercased()).inserted {
                parts.append(text)
            }
        }
        return parts.joined(separator: " · ")
    }

    private static func asciiFold(_ raw: String) -> String {
        raw.replacingOccurrences(of: "đ", with: "d")
            .replacingOccurrences(of: "Đ", with: "D")
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct SavedTrackPrefs: Codable, Hashable {
    var scopeKey: String
    var audioLang: String
    var audioTitleHint: String
    var audioCodec: String
    var audioOrdinal: Int
    var subSet: Bool
    var subDisabled: Bool
    var subLang: String
    var subTitleHint: String
    var subForced: Bool
    var subDual: Bool

    enum CodingKeys: String, CodingKey {
        case scopeKey = "scope_key"
        case audioLang = "audio_lang"
        case audioTitleHint = "audio_title_hint"
        case audioCodec = "audio_codec"
        case audioOrdinal = "audio_ordinal"
        case subSet = "sub_set"
        case subDisabled = "sub_disabled"
        case subLang = "sub_lang"
        case subTitleHint = "sub_title_hint"
        case subForced = "sub_forced"
        case subDual = "sub_dual"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        scopeKey = (try? c.decode(String.self, forKey: .scopeKey)) ?? ""
        audioLang = (try? c.decode(String.self, forKey: .audioLang)) ?? ""
        audioTitleHint = (try? c.decode(String.self, forKey: .audioTitleHint)) ?? ""
        audioCodec = (try? c.decode(String.self, forKey: .audioCodec)) ?? ""
        audioOrdinal = (try? c.decode(Int.self, forKey: .audioOrdinal)) ?? -1
        subSet = (try? c.decode(FlexBool.self, forKey: .subSet))?.value ?? false
        subDisabled = (try? c.decode(FlexBool.self, forKey: .subDisabled))?.value ?? false
        subLang = (try? c.decode(String.self, forKey: .subLang)) ?? ""
        subTitleHint = (try? c.decode(String.self, forKey: .subTitleHint)) ?? ""
        subForced = (try? c.decode(FlexBool.self, forKey: .subForced))?.value ?? false
        subDual = (try? c.decode(FlexBool.self, forKey: .subDual))?.value ?? false
    }
}

struct AltServerSource: Codable, Hashable, Identifiable {
    var id: String { "\(serverId):\(ratingKey)" }
    let serverId: String
    let serverName: String
    let sectionTitle: String
    let ratingKey: String
    let resolution: String
    let is4k: Bool
    let isHdr: Bool
    let videoCodec: String
    let audioCodec: String

    enum CodingKeys: String, CodingKey {
        case serverId = "server_id"
        case serverName = "server_name"
        case sectionTitle = "section_title"
        case ratingKey = "rating_key"
        case resolution
        case is4k = "is_4k"
        case isHdr = "is_hdr"
        case videoCodec = "video_codec"
        case audioCodec = "audio_codec"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        serverId = (try? c.decode(String.self, forKey: .serverId)) ?? ""
        serverName = (try? c.decode(String.self, forKey: .serverName)) ?? ""
        sectionTitle = (try? c.decode(String.self, forKey: .sectionTitle)) ?? ""
        ratingKey = (try? c.decode(String.self, forKey: .ratingKey)) ?? ""
        resolution = (try? c.decode(String.self, forKey: .resolution)) ?? ""
        is4k = (try? c.decode(FlexBool.self, forKey: .is4k))?.value ?? false
        isHdr = (try? c.decode(FlexBool.self, forKey: .isHdr))?.value ?? false
        videoCodec = (try? c.decode(String.self, forKey: .videoCodec)) ?? ""
        audioCodec = (try? c.decode(String.self, forKey: .audioCodec)) ?? ""
    }
}

struct ChapterInfo: Codable, Hashable, Identifiable {
    let id: String
    let title: String
    let startMs: Int64
    let endMs: Int64

    enum CodingKeys: String, CodingKey {
        case id, title
        case startMs = "start_ms"
        case endMs = "end_ms"
    }
}

struct MarkerInfo: Codable, Hashable, Identifiable {
    var id: String { "\(type):\(startMs)" }
    let type: String // intro | credits
    let startMs: Int64
    let endMs: Int64
    let final: Bool

    enum CodingKeys: String, CodingKey {
        case type, final
        case startMs = "start_ms"
        case endMs = "end_ms"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = (try? c.decode(String.self, forKey: .type)) ?? "intro"
        startMs = (try? c.decode(Int64.self, forKey: .startMs)) ?? 0
        endMs = (try? c.decode(Int64.self, forKey: .endMs)) ?? 0
        final = (try? c.decode(FlexBool.self, forKey: .final))?.value ?? false
    }
}

struct PlexSyncInfo: Codable, Hashable {
    let timelineUrl: String
    let scrobbleUrl: String
    let token: String
    let clientId: String
    let ratingKey: String

    enum CodingKeys: String, CodingKey {
        case timelineUrl = "timeline_url"
        case scrobbleUrl = "scrobble_url"
        case token
        case clientId = "client_id"
        case ratingKey = "rating_key"
    }
}

struct PlayerPrefsInfo: Codable, Hashable {
    let seekBackwardSec: Int
    let seekForwardSec: Int
    let preferredSubLang: String?
    let preferredAudioLang: String?
    let subPosPct: Double?
    let subScale: Double?
    let subColor: String?
    let subBgOpacity: Double?
    let subEdgeStyle: String?

    enum CodingKeys: String, CodingKey {
        case seekBackwardSec = "seek_backward_sec"
        case seekForwardSec = "seek_forward_sec"
        case preferredSubLang = "preferred_sub_lang"
        case preferredAudioLang = "preferred_audio_lang"
        case subPosPct = "sub_pos_pct"
        case subScale = "sub_scale"
        case subColor = "sub_color"
        case subBgOpacity = "sub_bg_opacity"
        case subEdgeStyle = "sub_edge_style"
    }
}

struct PlaybackInfo: Codable, Hashable, Identifiable {
    var id: String { "\(serverId):\(ratingKey)" }
    let serverId: String
    let serverName: String
    let serverBaseUrl: String
    let ratingKey: String
    let showRatingKey: String
    let trackScopeKey: String?
    var savedTrackPrefs: SavedTrackPrefs?
    let mediaType: String
    let title: String
    let episodeTitle: String
    let seasonNum: Int
    let episodeNum: Int
    let year: Int
    let summary: String
    let durationMs: Int64
    let viewOffsetMs: Int64
    let viewCount: Int
    let poster: String
    let backdrop: String
    let mediaVersions: [MediaVersionInfo]
    let altServers: [AltServerSource]
    let chapters: [ChapterInfo]
    let markers: [MarkerInfo]
    let seasonEpisodes: [EpisodeItem]
    let nextEpisode: EpisodeItem?
    let prevEpisode: EpisodeItem?
    let plexSync: PlexSyncInfo?
    let playerPrefs: PlayerPrefsInfo?
    /// Household A/V baseline the server applies to every Apple HLS session (ms, negative = audio earlier).
    let avSyncBaseMs: Int?

    enum CodingKeys: String, CodingKey {
        case serverId = "server_id"
        case serverName = "server_name"
        case serverBaseUrl = "server_base_url"
        case ratingKey = "rating_key"
        case showRatingKey = "show_rating_key"
        case trackScopeKey = "track_scope_key"
        case savedTrackPrefs = "saved_track_prefs"
        case mediaType = "media_type"
        case title
        case episodeTitle = "episode_title"
        case seasonNum = "season_num"
        case episodeNum = "episode_num"
        case year, summary
        case durationMs = "duration_ms"
        case viewOffsetMs = "view_offset_ms"
        case viewCount = "view_count"
        case poster, backdrop
        case mediaVersions = "media_versions"
        case altServers = "alt_servers"
        case chapters, markers
        case seasonEpisodes = "season_episodes"
        case nextEpisode = "next_episode"
        case prevEpisode = "prev_episode"
        case plexSync = "plex_sync"
        case playerPrefs = "player_prefs"
        case avSyncBaseMs = "av_sync_base_ms"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        serverId = (try? c.decode(String.self, forKey: .serverId)) ?? ""
        serverName = (try? c.decode(String.self, forKey: .serverName)) ?? ""
        serverBaseUrl = (try? c.decode(String.self, forKey: .serverBaseUrl)) ?? ""
        ratingKey = (try? c.decode(String.self, forKey: .ratingKey)) ?? ""
        showRatingKey = (try? c.decode(String.self, forKey: .showRatingKey)) ?? ""
        trackScopeKey = try? c.decode(String.self, forKey: .trackScopeKey)
        savedTrackPrefs = try? c.decode(SavedTrackPrefs.self, forKey: .savedTrackPrefs)
        mediaType = (try? c.decode(String.self, forKey: .mediaType)) ?? "movie"
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        episodeTitle = (try? c.decode(String.self, forKey: .episodeTitle)) ?? ""
        seasonNum = (try? c.decode(Int.self, forKey: .seasonNum)) ?? 0
        episodeNum = (try? c.decode(Int.self, forKey: .episodeNum)) ?? 0
        year = (try? c.decode(Int.self, forKey: .year)) ?? 0
        summary = (try? c.decode(String.self, forKey: .summary)) ?? ""
        durationMs = (try? c.decode(Int64.self, forKey: .durationMs)) ?? 0
        viewOffsetMs = (try? c.decode(Int64.self, forKey: .viewOffsetMs)) ?? 0
        viewCount = (try? c.decode(Int.self, forKey: .viewCount)) ?? 0
        poster = (try? c.decode(String.self, forKey: .poster)) ?? ""
        backdrop = (try? c.decode(String.self, forKey: .backdrop)) ?? ""
        mediaVersions = (try? c.decode([MediaVersionInfo].self, forKey: .mediaVersions)) ?? []
        altServers = (try? c.decode([AltServerSource].self, forKey: .altServers)) ?? []
        chapters = (try? c.decode([ChapterInfo].self, forKey: .chapters)) ?? []
        markers = (try? c.decode([MarkerInfo].self, forKey: .markers)) ?? []
        seasonEpisodes = (try? c.decode([EpisodeItem].self, forKey: .seasonEpisodes)) ?? []
        nextEpisode = try? c.decode(EpisodeItem.self, forKey: .nextEpisode)
        prevEpisode = try? c.decode(EpisodeItem.self, forKey: .prevEpisode)
        plexSync = try? c.decode(PlexSyncInfo.self, forKey: .plexSync)
        playerPrefs = try? c.decode(PlayerPrefsInfo.self, forKey: .playerPrefs)
        avSyncBaseMs = try? c.decode(Int.self, forKey: .avSyncBaseMs)
    }

    var displayTitle: String {
        if mediaType == "episode" && (seasonNum > 0 || episodeNum > 0) {
            return String(format: "%@ · S%02dE%02d", title, seasonNum, episodeNum)
        }
        return title
    }
}

struct ActivePlaybackLaunch: Identifiable, Hashable {
    let id = UUID()
    let info: PlaybackInfo
    let startFromZero: Bool
    var startAtSeconds: Double? = nil
}

// MARK: - Playlists

struct PlexPlaylist: Codable, Hashable, Identifiable {
    let id: String
    let serverId: String
    let serverName: String
    let owned: Bool?
    let ratingKey: String
    let title: String
    let summary: String?
    let leafCount: Int
    let durationMs: Int64?
    let smart: Bool
    let updatedAt: Int64?
    let thumb: String?

    enum CodingKeys: String, CodingKey {
        case id
        case serverId = "server_id"
        case serverName = "server_name"
        case owned
        case ratingKey = "rating_key"
        case title, summary
        case leafCount = "leaf_count"
        case durationMs = "duration_ms"
        case smart
        case updatedAt = "updated_at"
        case thumb
    }
}

struct PlexPlaylistItem: Codable, Hashable, Identifiable {
    let id: String
    let playlistItemId: String
    let mediaType: String
    let title: String
    let episodeTitle: String?
    let year: Int
    let summary: String
    let poster: String
    let backdrop: String
    let isEpisode: Bool?
    let serverId: String?
    let serverName: String?
    let ratingKey: String?
    let showRatingKey: String?
    let seasonNum: Int?
    let episodeNum: Int?
    let durationMs: Int64?
    let viewOffsetMs: Int64?
    let progressPct: Double?
    let watched: Bool?
    let availability: Availability

    enum CodingKeys: String, CodingKey {
        case id
        case playlistItemId = "playlist_item_id"
        case mediaType = "media_type"
        case title
        case episodeTitle = "episode_title"
        case year, summary, poster, backdrop
        case isEpisode = "is_episode"
        case serverId = "server_id"
        case serverName = "server_name"
        case ratingKey = "rating_key"
        case showRatingKey = "show_rating_key"
        case seasonNum = "season_num"
        case episodeNum = "episode_num"
        case durationMs = "duration_ms"
        case viewOffsetMs = "view_offset_ms"
        case progressPct = "progress_pct"
        case watched, availability
    }
}

struct PlaylistsResponse: Codable {
    let playlists: [PlexPlaylist]
}

struct PlexPlaylistDetail: Codable {
    let playlist: PlexPlaylist
    let items: [PlexPlaylistItem]
}

// MARK: - Status, Settings & Capabilities

struct SyncState: Codable, Hashable {
    let syncing: Bool
    let phase: String
    let serversTotal: Int
    let serversDone: Int
    let sectionsDone: Int
    let sectionsTotal: Int
    let itemsIndexed: Int
    let lastSyncAt: Double
    let lastError: String

    enum CodingKeys: String, CodingKey {
        case syncing, phase
        case serversTotal = "servers_total"
        case serversDone = "servers_done"
        case sectionsDone = "sections_done"
        case sectionsTotal = "sections_total"
        case itemsIndexed = "items_indexed"
        case lastSyncAt = "last_sync_at"
        case lastError = "last_error"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        syncing = (try? c.decode(FlexBool.self, forKey: .syncing))?.value ?? false
        phase = (try? c.decode(String.self, forKey: .phase)) ?? "idle"
        serversTotal = (try? c.decode(Int.self, forKey: .serversTotal)) ?? 0
        serversDone = (try? c.decode(Int.self, forKey: .serversDone)) ?? 0
        sectionsDone = (try? c.decode(Int.self, forKey: .sectionsDone)) ?? 0
        sectionsTotal = (try? c.decode(Int.self, forKey: .sectionsTotal)) ?? 0
        itemsIndexed = (try? c.decode(Int.self, forKey: .itemsIndexed)) ?? 0
        lastSyncAt = (try? c.decode(Double.self, forKey: .lastSyncAt)) ?? 0
        lastError = (try? c.decode(String.self, forKey: .lastError)) ?? ""
    }
}

struct ServerSectionStatus: Codable, Hashable, Identifiable {
    var id: String { sectionKey }
    let sectionKey: String
    let title: String
    let type: String
    let isAdult: Bool
    let itemCount: Int

    enum CodingKeys: String, CodingKey {
        case sectionKey = "section_key"
        case title, type
        case isAdult = "is_adult"
        case itemCount = "item_count"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sectionKey = (try? c.decode(String.self, forKey: .sectionKey)) ?? ""
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        type = (try? c.decode(String.self, forKey: .type)) ?? ""
        isAdult = (try? c.decode(FlexBool.self, forKey: .isAdult))?.value ?? false
        itemCount = (try? c.decode(Int.self, forKey: .itemCount)) ?? 0
    }
}

struct ServerStatus: Codable, Hashable, Identifiable {
    var id: String { machineId }
    let machineId: String
    let name: String
    let owned: Bool
    let online: Bool
    let lastSynced: Double
    let itemCount: Int
    let sections: [ServerSectionStatus]

    enum CodingKeys: String, CodingKey {
        case machineId = "machine_id"
        case name, owned, online
        case lastSynced = "last_synced"
        case itemCount = "item_count"
        case sections
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        machineId = (try? c.decode(String.self, forKey: .machineId)) ?? ""
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        owned = (try? c.decode(FlexBool.self, forKey: .owned))?.value ?? false
        online = (try? c.decode(FlexBool.self, forKey: .online))?.value ?? false
        lastSynced = (try? c.decode(Double.self, forKey: .lastSynced)) ?? 0
        itemCount = (try? c.decode(Int.self, forKey: .itemCount)) ?? 0
        sections = (try? c.decode([ServerSectionStatus].self, forKey: .sections)) ?? []
    }
}

struct AppStatus: Codable, Hashable {
    let connected: Bool
    let totalItems: Int
    let watchlistCount: Int
    let servers: [ServerStatus]
    let sync: SyncState

    enum CodingKeys: String, CodingKey {
        case connected
        case totalItems = "total_items"
        case watchlistCount = "watchlist_count"
        case servers, sync
    }
}

struct AppSettings: Codable, Hashable {
    var plexConnected: Bool
    var plexTokenMasked: String
    var tmdbConfigured: Bool
    var tmdbKeyMasked: String
    var includeAdult: Bool
    var preferredAudioLang: String
    var preferredSubLang: String
    var autoPlayNext: Bool
    var skipIntroAuto: Bool
    var directPlayOnly: Bool
    var seekBackwardSec: Int
    var seekForwardSec: Int
    var subPosPct: Double?
    var subScale: Double?
    var subColor: String?
    var subBgOpacity: Double?
    var subEdgeStyle: String?

    enum CodingKeys: String, CodingKey {
        case plexConnected = "plex_connected"
        case plexTokenMasked = "plex_token_masked"
        case tmdbConfigured = "tmdb_configured"
        case tmdbKeyMasked = "tmdb_key_masked"
        case includeAdult = "include_adult"
        case preferredAudioLang = "preferred_audio_lang"
        case preferredSubLang = "preferred_sub_lang"
        case autoPlayNext = "auto_play_next"
        case skipIntroAuto = "skip_intro_auto"
        case directPlayOnly = "direct_play_only"
        case seekBackwardSec = "seek_backward_sec"
        case seekForwardSec = "seek_forward_sec"
        case subPosPct = "sub_pos_pct"
        case subScale = "sub_scale"
        case subColor = "sub_color"
        case subBgOpacity = "sub_bg_opacity"
        case subEdgeStyle = "sub_edge_style"
    }
}

struct PlexPinResponse: Codable {
    let id: Int
    let code: String
    let authUrl: String

    enum CodingKeys: String, CodingKey {
        case id, code
        case authUrl = "auth_url"
    }
}

struct PlexPinCheckResponse: Codable {
    let authenticated: Bool
}

// MARK: - NAS & Ser7 GPU Capabilities + Media Jobs

struct NasCapability: Codable, Hashable {
    let available: Bool
    let path: String
    let freeGb: Double
    let totalGb: Double
    let usedPct: Double

    enum CodingKeys: String, CodingKey {
        case available, path
        case freeGb = "free_gb"
        case totalGb = "total_gb"
        case usedPct = "used_pct"
    }
}

struct Ser7GpuInfo: Codable, Hashable, Identifiable {
    var id: Int { index }
    let index: Int
    let name: String
    let freeMb: Double
    let totalMb: Double
    let utilPct: Double

    enum CodingKeys: String, CodingKey {
        case index, name
        case freeMb = "free_mb"
        case totalMb = "total_mb"
        case utilPct = "util_pct"
    }
}

struct Ser7Capability: Codable, Hashable {
    let reachable: Bool
    let ready: Bool
    let status: String // ready | busy | offline
    let reason: String
    let gpus: [Ser7GpuInfo]
    let engineVer: String

    enum CodingKeys: String, CodingKey {
        case reachable, ready, status, reason, gpus
        case engineVer = "engine_ver"
    }
}

struct SystemCapabilities: Codable, Hashable {
    let nas: NasCapability
    let ser7: Ser7Capability
}

struct JobPreflight: Codable, Hashable {
    let onNas: Bool
    let nasPath: String
    let hasDubbed: Bool
    let dubbedPath: String
    let hasViSub: Bool
    let viSubSource: String
    let viSubNote: String
    let destPreview: String
    let needsDownloadFirst: Bool
    let estimatedSizeBytes: Int64
    let episodesTotal: Int
    let episodesOnNas: Int
    let episodesDubbed: Int
    let nas: NasCapability
    let ser7: Ser7Capability

    enum CodingKeys: String, CodingKey {
        case onNas = "on_nas"
        case nasPath = "nas_path"
        case hasDubbed = "has_dubbed"
        case dubbedPath = "dubbed_path"
        case hasViSub = "has_vi_sub"
        case viSubSource = "vi_sub_source"
        case viSubNote = "vi_sub_note"
        case destPreview = "dest_preview"
        case needsDownloadFirst = "needs_download_first"
        case estimatedSizeBytes = "estimated_size_bytes"
        case episodesTotal = "episodes_total"
        case episodesOnNas = "episodes_on_nas"
        case episodesDubbed = "episodes_dubbed"
        case nas, ser7
    }
}

struct EpisodeJobStatus: Codable, Hashable, Identifiable {
    var id: String { "\(seasonNum ?? 0):\(episodeNum ?? 0):\(label ?? "")" }
    let label: String?
    let episodeNum: Int?
    let seasonNum: Int?
    let status: String
    let progressPct: Double?
    let detail: String?

    enum CodingKeys: String, CodingKey {
        case label, status, detail
        case episodeNum = "episode_num"
        case seasonNum = "season_num"
        case progressPct = "progress_pct"
    }
}

struct MediaJob: Codable, Hashable, Identifiable {
    let id: String
    let kind: String // download | voiceover | combo
    let status: String
    let phaseLabel: String
    let title: String
    let year: Int
    let mediaType: String
    let scopeLabel: String
    let poster: String
    let sourceServerId: String
    let sourceServerName: String
    let sourceRatingKey: String
    let destPath: String
    let progressPct: Double
    let speedMbps: Double
    let bytesDone: Int64
    let bytesTotal: Int64
    let episodesTotal: Int
    let episodesDone: Int
    let currentItemLabel: String
    let episodesStatus: [EpisodeJobStatus]?
    let error: String
    let resultServerId: String
    let resultRatingKey: String
    let createdAt: Double
    let updatedAt: Double

    enum CodingKeys: String, CodingKey {
        case id, kind, status, title, year, poster, error
        case phaseLabel = "phase_label"
        case mediaType = "media_type"
        case scopeLabel = "scope_label"
        case sourceServerId = "source_server_id"
        case sourceServerName = "source_server_name"
        case sourceRatingKey = "source_rating_key"
        case destPath = "dest_path"
        case progressPct = "progress_pct"
        case speedMbps = "speed_mbps"
        case bytesDone = "bytes_done"
        case bytesTotal = "bytes_total"
        case episodesTotal = "episodes_total"
        case episodesDone = "episodes_done"
        case currentItemLabel = "current_item_label"
        case episodesStatus = "episodes_status"
        case resultServerId = "result_server_id"
        case resultRatingKey = "result_rating_key"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? UUID().uuidString
        kind = (try? c.decode(String.self, forKey: .kind)) ?? "download"
        status = (try? c.decode(String.self, forKey: .status)) ?? "queued"
        phaseLabel = (try? c.decode(String.self, forKey: .phaseLabel)) ?? ""
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        year = (try? c.decode(Int.self, forKey: .year)) ?? 0
        mediaType = (try? c.decode(String.self, forKey: .mediaType)) ?? "movie"
        scopeLabel = (try? c.decode(String.self, forKey: .scopeLabel)) ?? ""
        poster = (try? c.decode(String.self, forKey: .poster)) ?? ""
        sourceServerId = (try? c.decode(String.self, forKey: .sourceServerId)) ?? ""
        sourceServerName = (try? c.decode(String.self, forKey: .sourceServerName)) ?? ""
        sourceRatingKey = (try? c.decode(String.self, forKey: .sourceRatingKey)) ?? ""
        destPath = (try? c.decode(String.self, forKey: .destPath)) ?? ""
        progressPct = (try? c.decode(Double.self, forKey: .progressPct)) ?? 0
        speedMbps = (try? c.decode(Double.self, forKey: .speedMbps)) ?? 0
        bytesDone = (try? c.decode(Int64.self, forKey: .bytesDone)) ?? 0
        bytesTotal = (try? c.decode(Int64.self, forKey: .bytesTotal)) ?? 0
        episodesTotal = (try? c.decode(Int.self, forKey: .episodesTotal)) ?? 1
        episodesDone = (try? c.decode(Int.self, forKey: .episodesDone)) ?? 0
        currentItemLabel = (try? c.decode(String.self, forKey: .currentItemLabel)) ?? ""
        episodesStatus = try? c.decode([EpisodeJobStatus].self, forKey: .episodesStatus)
        error = (try? c.decode(String.self, forKey: .error)) ?? ""
        resultServerId = (try? c.decode(String.self, forKey: .resultServerId)) ?? ""
        resultRatingKey = (try? c.decode(String.self, forKey: .resultRatingKey)) ?? ""
        createdAt = (try? c.decode(Double.self, forKey: .createdAt)) ?? 0
        updatedAt = (try? c.decode(Double.self, forKey: .updatedAt)) ?? 0
    }

    var isActive: Bool {
        let low = status.lowercased()
        return !["done", "completed", "failed", "error", "stopped", "cancelled"].contains(low)
    }

    var isDone: Bool {
        let low = status.lowercased()
        return low == "done" || low == "completed"
    }

    var isFailed: Bool {
        let low = status.lowercased()
        return low == "failed" || low == "error"
    }
}

struct JobsResponse: Codable {
    let jobs: [MediaJob]
    let nas: NasCapability?
    let ser7: Ser7Capability?
}

struct JobLogResponse: Codable {
    let log: String?
    let lines: [String]?
}

struct JobSheetRequest: Identifiable, Hashable {
    let id = UUID()
    let mode: String // "download" | "voiceover"
    let item: MediaCardItem
    let source: MediaSource
    let seasons: [SeasonItem]
    let initialSeasonNum: Int?
    let initialEpisode: EpisodeItem?
}

// MARK: - Dismissed Recommendations

struct DismissRecommendationResponse: Codable {
    let ok: Bool
    let dismissedKey: String?
    let feed: HomeFeedResponse?

    enum CodingKeys: String, CodingKey {
        case ok, feed
        case dismissedKey = "dismissed_key"
    }
}

struct DismissedRecommendationItem: Codable, Hashable, Identifiable {
    var id: String { itemKey }
    let itemKey: String
    let mediaType: String
    let title: String
    let imdbId: String?
    let tmdbId: String?
    let dismissedAt: Double?

    enum CodingKeys: String, CodingKey {
        case title
        case itemKey = "item_key"
        case mediaType = "media_type"
        case imdbId = "imdb_id"
        case tmdbId = "tmdb_id"
        case dismissedAt = "dismissed_at"
    }
}

struct DismissedRecommendationsResponse: Codable {
    let items: [DismissedRecommendationItem]
    let count: Int
}

struct ClearDismissedResponse: Codable {
    let ok: Bool
    let cleared: Int
}

struct RemoveContinueResponse: Codable {
    let ok: Bool
    let plexSynced: Bool?
    let feed: HomeFeedResponse?

    enum CodingKeys: String, CodingKey {
        case ok, feed
        case plexSynced = "plex_synced"
    }
}

// MARK: - Unified UserDefaults Keys (Shared across SettingsView & PlayerViewModel)

enum PFPrefsKey {
    static let displayMode = "plexflix_tvos_display_mode_v2"
    static let seekBackSec = "plexflix_tvos_seek_back_sec_v1"
    static let seekFwdSec = "plexflix_tvos_seek_fwd_sec_v1"
    static let subStyle = "plexflix_tvos_sub_style_v1"
    static let autoPlayNext = "plexflix_tvos_auto_play_next_v1"
    static let skipIntroAuto = "plexflix_tvos_skip_intro_auto_v1"
    static let preferredSubLang = "plexflix_tvos_preferred_sub_lang_v1"
    static let preferredAudioLang = "plexflix_tvos_preferred_audio_lang_v1"
    static let audioOffsetSec = "plexflix_tvos_audio_offset_sec_v2"
}

// MARK: - Player Preferences & Modes

struct AppleHLSSessionResponse: Decodable {
    let ok: Bool
    let reason: String?
    let sessionId: String?
    let playlistUrl: String?
    let startSec: Double?
    let subTimeBase: String?
    let videoCodec: String?
    let videoCopied: Bool?
    let dolbyVisionSignaled: Bool?
    let audioCodec: String?
    let audioCopied: Bool?
    let audioChannels: Int?
    let embeddedSubs: [String: String]?
    let embeddedBitmapSubs: [String: String]?

    enum CodingKeys: String, CodingKey {
        case ok, reason
        case sessionId = "session_id"
        case playlistUrl = "playlist_url"
        case startSec = "start_sec"
        case subTimeBase = "sub_time_base"
        case videoCodec = "video_codec"
        case videoCopied = "video_copied"
        case dolbyVisionSignaled = "dolby_vision_signaled"
        case audioCodec = "audio_codec"
        case audioCopied = "audio_copied"
        case audioChannels = "audio_channels"
        case embeddedSubs = "embedded_subs"
        case embeddedBitmapSubs = "embedded_bitmap_subs"
    }
}

struct BitmapSubtitleCueDTO: Decodable {
    let i: Int
    let s: Double
    let e: Double
    let x: Double
    let y: Double
    let w: Double
    let h: Double
    let b64: String
}

struct BitmapSubtitlePatchDTO: Decodable {
    let i: Int
    let e: Double
}

struct BitmapSubtitleResponse: Decodable {
    let ok: Bool
    let complete: Bool
    let nextIndex: Int
    let windowEnd: Double
    let cues: [BitmapSubtitleCueDTO]
    let patches: [BitmapSubtitlePatchDTO]

    enum CodingKeys: String, CodingKey {
        case ok, complete, cues, patches
        case nextIndex = "next_index"
        case windowEnd = "window_end"
    }
}

enum PlaybackDisplayMode: String, CaseIterable, Identifiable {
    case autoMatch = "auto_match"
    case lock60Hz = "lock_60hz"

    var id: String { rawValue }

    var shortLabel: String {
        switch self {
        case .autoMatch: return "Auto Hz"
        case .lock60Hz: return "Theo hệ thống"
        }
    }

    var title: String {
        switch self {
        case .autoMatch: return "Tự khớp tần số và dải động khi tvOS cho phép"
        case .lock60Hz: return "Giữ chế độ màn hình hiện tại của tvOS (ví dụ 60 Hz)"
        }
    }
}

enum VideoAspectMode: String, CaseIterable, Identifiable {
    case fit
    case zoom
    case stretch

    var id: String { rawValue }

    var label: String {
        switch self {
        case .fit: return "Fit (Gốc)"
        case .zoom: return "Zoom (Tràn viền)"
        case .stretch: return "Stretch (Kéo giãn)"
        }
    }
}

struct SubtitleStylePrefs: Codable, Hashable {
    var posPct: Double = 1.0          // 0..35 (% from bottom; 1% = letterbox bottom)
    var scale: Double = 1.0           // 0.6..2.0
    var colorHex: String = "#FFFFFF"
    var bgOpacity: Double = 0.0       // 0..0.85
    var edgeStyle: String = "outline" // outline | shadow | none

    static let `default` = SubtitleStylePrefs()
}

// MARK: - Formatting Helpers

enum PFFormat {
    static func duration(_ ms: Int64?) -> String {
        guard let ms, ms > 0 else { return "" }
        let totalMin = Int((Double(ms) / 60_000.0).rounded())
        let h = totalMin / 60
        let m = totalMin % 60
        return h > 0 ? "\(h)g \(m)p" : "\(m) phút"
    }

    static func clock(_ sec: Double) -> String {
        guard sec.isFinite && sec >= 0 else { return "0:00" }
        let s = Int(sec)
        let h = s / 3600
        let m = (s % 3600) / 60
        let r = s % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, r)
        }
        return String(format: "%d:%02d", m, r)
    }

    static func bytes(_ bytes: Int64) -> String {
        guard bytes > 0 else { return "0 B" }
        let units = ["B", "KB", "MB", "GB", "TB"]
        var val = Double(bytes)
        var i = 0
        while val >= 1024 && i < units.count - 1 {
            val /= 1024
            i += 1
        }
        if val >= 100 || i < 2 {
            return String(format: "%.0f %@", val, units[i])
        }
        return String(format: "%.1f %@", val, units[i])
    }
}
