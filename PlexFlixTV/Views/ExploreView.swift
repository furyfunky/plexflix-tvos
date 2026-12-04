import SwiftUI

private struct ExploreOption: Identifiable, Hashable {
    let id: String
    let label: String
}

struct ExploreView: View {
    @EnvironmentObject var appState: AppState

    @State private var countries: [TaxonomyCountry] = []
    @State private var genres: [TaxonomyGenre] = []
    @State private var country: String = "all"
    @State private var genre: String = "all"
    @State private var mediaType: String = "all"
    @State private var sortBy: String = "quality"

    @State private var data: ExploreFeedResponse? = nil
    @State private var loadingTaxonomy: Bool = false
    @State private var loadingFeed: Bool = false
    @State private var errorMessage: String? = nil
    @State private var reloadNonce: Int = 0
    @FocusState private var focusedCountryId: String?

    private static let mediaTypeOptions: [ExploreOption] = [
        ExploreOption(id: "all", label: "Phim Lẻ & Bộ"),
        ExploreOption(id: "show", label: "Phim Bộ"),
        ExploreOption(id: "movie", label: "Phim Lẻ")
    ]

    private static let sortOptions: [ExploreOption] = [
        ExploreOption(id: "quality", label: "Hot & Hay nhất"),
        ExploreOption(id: "for_you", label: "Đúng gu của bạn"),
        ExploreOption(id: "rating", label: "Điểm cao"),
        ExploreOption(id: "year", label: "Mới phát hành"),
        ExploreOption(id: "added", label: "Mới thêm")
    ]

    private let gridColumns: [GridItem] = [
        GridItem(.adaptive(minimum: 224, maximum: 260), spacing: 30)
    ]

    private var visibleGenres: [TaxonomyGenre] {
        genres.filter { g in
            g.id != "cn_prestige" || country == "all" || country == "cn"
        }
    }

    private var exploreQueryKey: String {
        "\(country)|\(genre)|\(mediaType)|\(sortBy)|\(appState.availFilter.rawValue)|\(appState.activeServerURL)|\(reloadNonce)|\(appState.exploreRefreshSeq)"
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 34) {
                filterControlPanel
                    .padding(.horizontal, 56)

                resultsSection
            }
            .padding(.top, 104)
            .padding(.bottom, 80)
        }
        .background(PFTheme.bg.ignoresSafeArea())
        .task(id: appState.activeServerURL) {
            await loadTaxonomy()
            if let first = countries.first?.id {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                    focusedCountryId = first
                }
            }
        }
        .onChange(of: appState.contentFocusToken) { _, _ in
            if let target = countries.first(where: { $0.id == country })?.id ?? countries.first?.id {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                    focusedCountryId = target
                }
            }
        }
        .task(id: exploreQueryKey) {
            await loadExplore()
        }
    }

    // MARK: - Filter Control Panel

    private var filterControlPanel: some View {
        VStack(alignment: .leading, spacing: 20) {
            // Header + Scope Summary
            HStack(alignment: .center, spacing: 18) {
                HStack(spacing: 12) {
                    Image(systemName: "safari.fill")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundColor(PFTheme.accent)
                    Text("Khám phá")
                        .font(.system(size: 36, weight: .heavy))
                        .foregroundColor(PFTheme.textPrimary)
                }

                Spacer()

                if let data {
                    HStack(spacing: 12) {
                        if loadingFeed {
                            ProgressView()
                                .tint(PFTheme.textSecondary)
                        }
                        Image(systemName: "scope")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundColor(PFTheme.gold)
                        Text("\(data.scopeLabel) · \(data.totalMatched) phim")
                            .font(.system(size: 21, weight: .bold))
                            .foregroundColor(PFTheme.textPrimary)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color.white.opacity(0.08))
                    )
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(PFTheme.borderStrong, lineWidth: 1)
                    )
                } else if loadingFeed {
                    HStack(spacing: 10) {
                        ProgressView()
                            .tint(PFTheme.textSecondary)
                        Text("Đang tải bộ lọc...")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundColor(PFTheme.textMuted)
                    }
                }
            }

            // Row 1 — Quốc gia
            VStack(alignment: .leading, spacing: 10) {
                filterRowHeading(icon: "globe", title: "Quốc gia", iconColor: PFTheme.nas)

                if countries.isEmpty && loadingTaxonomy {
                    Text("Đang tải danh sách quốc gia...")
                        .font(.system(size: 20))
                        .foregroundColor(PFTheme.textMuted)
                        .padding(.vertical, 8)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 14) {
                            ForEach(countries) { c in
                                Button {
                                    country = c.id
                                    if c.id != "all" && c.id != "cn" && genre == "cn_prestige" {
                                        genre = "all"
                                    }
                                } label: {
                                    Text("\(c.flag) \(c.label) (\(c.count))")
                                }
                                .buttonStyle(
                                    CinemaChipButtonStyle(
                                        isSelected: country == c.id,
                                        activeColor: PFTheme.accent,
                                        activeTextColor: .white
                                    )
                                )
                                .focused($focusedCountryId, equals: c.id)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 12)
                    }
                    .scrollClipDisabled()
                }
            }
            .focusSection()

            // Row 2 — Thể loại
            VStack(alignment: .leading, spacing: 10) {
                filterRowHeading(icon: "sparkles", title: "Thể loại", iconColor: PFTheme.gold)

                if visibleGenres.isEmpty && loadingTaxonomy {
                    Text("Đang tải danh sách thể loại...")
                        .font(.system(size: 20))
                        .foregroundColor(PFTheme.textMuted)
                        .padding(.vertical, 8)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 14) {
                            ForEach(visibleGenres) { g in
                                let isPrestige = g.id == "cn_prestige"
                                let isSelected = genre == g.id

                                Button {
                                    genre = g.id
                                    if isPrestige {
                                        country = "cn"
                                    }
                                } label: {
                                    Text("\(g.icon) \(g.label) (\(g.count))")
                                }
                                .buttonStyle(
                                    CinemaChipButtonStyle(
                                        isSelected: isPrestige ? true : isSelected,
                                        activeColor: isPrestige
                                            ? (isSelected ? PFTheme.gold : PFTheme.gold.opacity(0.22))
                                            : PFTheme.accent,
                                        activeTextColor: isPrestige
                                            ? (isSelected ? .black : PFTheme.gold)
                                            : .white
                                    )
                                )
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 12)
                    }
                    .scrollClipDisabled()
                }
            }
            .focusSection()

            // Row 3 — Lọc & Sắp xếp
            VStack(alignment: .leading, spacing: 10) {
                filterRowHeading(icon: "line.3.horizontal.decrease.circle.fill", title: "Lọc & Sắp xếp", iconColor: PFTheme.dub)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        ForEach(Self.mediaTypeOptions) { opt in
                            Button {
                                mediaType = opt.id
                            } label: {
                                Text(opt.label)
                            }
                            .buttonStyle(
                                CinemaChipButtonStyle(
                                    isSelected: mediaType == opt.id,
                                    activeColor: PFTheme.accent,
                                    activeTextColor: .white
                                )
                            )
                        }

                        Rectangle()
                            .fill(Color.white.opacity(0.18))
                            .frame(width: 1.5, height: 34)
                            .padding(.horizontal, 6)

                        ForEach(Self.sortOptions) { opt in
                            Button {
                                sortBy = opt.id
                            } label: {
                                Text(opt.label)
                            }
                            .buttonStyle(
                                CinemaChipButtonStyle(
                                    isSelected: sortBy == opt.id,
                                    activeColor: PFTheme.nas,
                                    activeTextColor: .black
                                )
                            )
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 12)
                }
                .scrollClipDisabled()
            }
            .focusSection()
        }
        .padding(.horizontal, 30)
        .padding(.vertical, 26)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(PFTheme.bgElevated.opacity(0.92))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(PFTheme.border, lineWidth: 1.2)
        )
    }

    private func filterRowHeading(icon: String, title: String, iconColor: Color) -> some View {
        HStack(spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 19, weight: .bold))
                .foregroundColor(iconColor)
            Text(title)
                .font(.system(size: 20, weight: .bold))
                .foregroundColor(PFTheme.textMuted)
                .textCase(.uppercase)
        }
    }

    // MARK: - Results Area

    @ViewBuilder
    private var resultsSection: some View {
        if let data {
            if !data.hero.isEmpty {
                HeroBannerView(
                    items: data.hero,
                    compact: true,
                    onPlay: { item in
                        appState.playPrimarySource(of: item)
                    },
                    onDetail: { item in
                        appState.openItem(item)
                    },
                    onToggleWatchlist: { item in
                        Task {
                            let saved = await appState.toggleWatchlist(for: item)
                            updateHeroWatchlistState(itemId: item.id, saved: saved)
                        }
                    }
                )
            }

            if !data.rows.isEmpty {
                LazyVStack(alignment: .leading, spacing: 30) {
                    ForEach(data.rows) { row in
                        MediaRowView(
                            row: row,
                            contextMode: .dismissible,
                            onDismiss: { item in
                                Task { await appState.dismissRecommendation(item) }
                            },
                            onPlayDirect: { item in
                                appState.playPrimarySource(of: item)
                            },
                            onToggleWatchlist: { item in
                                Task { _ = await appState.toggleWatchlist(for: item) }
                            },
                            onToggleWatched: { item in
                                Task { await appState.toggleItemWatched(item) }
                            }
                        ) { item in
                            appState.openItem(item)
                        }
                    }
                }
            }

            if !data.items.isEmpty {
                VStack(alignment: .leading, spacing: 22) {
                    HStack(alignment: .firstTextBaseline, spacing: 14) {
                        Text("Tất cả kết quả · \(data.scopeLabel)")
                            .font(.system(size: 30, weight: .heavy))
                            .foregroundColor(PFTheme.textPrimary)

                        Text("\(data.items.count) / \(data.totalMatched) phim")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundColor(PFTheme.textMuted)
                    }

                    LazyVGrid(columns: gridColumns, spacing: 38) {
                        ForEach(data.items) { item in
                            MediaCardView(
                                item: item,
                                contextMode: .dismissible,
                                onDismiss: { target in
                                    Task { await appState.dismissRecommendation(target) }
                                },
                                onPlayDirect: { target in
                                    appState.playPrimarySource(of: target)
                                },
                                onToggleWatchlist: { target in
                                    Task { _ = await appState.toggleWatchlist(for: target) }
                                },
                                onToggleWatched: { target in
                                    Task { await appState.toggleItemWatched(target) }
                                }
                            ) { selected in
                                appState.openItem(selected)
                            }
                        }
                    }
                    .padding(.vertical, 12)
                }
                .padding(.horizontal, 56)
                .focusSection()
            }

            if data.hero.isEmpty && data.rows.isEmpty && data.items.isEmpty && !loadingFeed {
                emptyResultsCard
                    .padding(.horizontal, 56)
            }
        } else if loadingFeed {
            HStack(spacing: 16) {
                ProgressView()
                    .tint(PFTheme.accent)
                Text("Đang khám phá kho phim...")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundColor(PFTheme.textSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 80)
        } else if let errorMessage {
            VStack(spacing: 20) {
                Image(systemName: "wifi.exclamationmark")
                    .font(.system(size: 46))
                    .foregroundColor(PFTheme.amber)
                Text(errorMessage)
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundColor(PFTheme.textSecondary)
                Button {
                    reloadNonce += 1
                } label: {
                    Label("Thử lại", systemImage: "arrow.clockwise")
                }
                .buttonStyle(CinemaPrimaryButtonStyle())
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 72)
        }
    }

    private var emptyResultsCard: some View {
        VStack(spacing: 18) {
            Image(systemName: "film.stack")
                .font(.system(size: 48))
                .foregroundColor(PFTheme.textDim)
            Text("Không có phim phù hợp với bộ lọc hiện tại.")
                .font(.system(size: 26, weight: .bold))
                .foregroundColor(PFTheme.textPrimary)
            Text("Thử chọn quốc gia, thể loại khác hoặc đổi chế độ lọc nguồn phát.")
                .font(.system(size: 21))
                .foregroundColor(PFTheme.textMuted)

            if country != "all" || genre != "all" || mediaType != "all" {
                Button {
                    country = "all"
                    genre = "all"
                    mediaType = "all"
                    sortBy = "quality"
                } label: {
                    Label("Đặt lại bộ lọc", systemImage: "arrow.counterclockwise")
                }
                .buttonStyle(CinemaGlassButtonStyle())
                .padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 56)
        .padding(.horizontal, 36)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(PFTheme.bgElevated.opacity(0.78))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(PFTheme.border, lineWidth: 1)
        )
    }

    // MARK: - Data Loading

    private func loadTaxonomy() async {
        guard appState.serverReady else { return }
        loadingTaxonomy = true
        defer { loadingTaxonomy = false }
        do {
            let res = try await APIClient.shared.fetchTaxonomy()
            guard !Task.isCancelled else { return }
            countries = res.countries
            genres = res.genres
        } catch {
            // Keep existing taxonomy if transient error occurs
        }
    }

    private func loadExplore() async {
        guard appState.serverReady else { return }
        loadingFeed = true
        errorMessage = nil
        defer { loadingFeed = false }
        do {
            let res = try await APIClient.shared.fetchExplore(
                country: country,
                genre: genre,
                mediaType: mediaType,
                avail: appState.availFilter.rawValue,
                sort: sortBy,
                limit: 24
            )
            guard !Task.isCancelled else { return }
            data = res
        } catch {
            guard !Task.isCancelled else { return }
            if data == nil {
                errorMessage = "Không tải được danh sách khám phá: \(error.localizedDescription)"
            }
        }
    }

    private func updateHeroWatchlistState(itemId: String, saved: Bool) {
        guard let current = data else { return }
        let updatedHero = current.hero.map { item -> MediaCardItem in
            guard item.id == itemId else { return item }
            var copy = item
            copy.inWatchlist = saved
            return copy
        }
        data = ExploreFeedResponse(
            country: current.country,
            genre: current.genre,
            mediaType: current.mediaType,
            availFilter: current.availFilter,
            sortBy: current.sortBy,
            scopeLabel: current.scopeLabel,
            totalMatched: current.totalMatched,
            hero: updatedHero,
            rows: current.rows,
            items: current.items
        )
    }
}
