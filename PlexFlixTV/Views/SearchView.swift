import SwiftUI

struct SearchView: View {
    @EnvironmentObject var appState: AppState

    @State private var query: String = ""
    @State private var results: [MediaCardItem] = []
    @State private var loading: Bool = false
    @State private var hasSearched: Bool = false
    @State private var errorMessage: String? = nil
    @State private var immediateTrigger: Int = 0
    @State private var skipNextDebounce: Bool = false

    @FocusState private var searchFieldFocused: Bool

    private static let quickSuggestions: [String] = [
        "Hàn Quốc",
        "Cổ trang",
        "Sci-Fi",
        "Trinh thám",
        "Dune",
        "Spider-Man",
        "Christopher Nolan",
        "Châu Tinh Trì",
        "Anime"
    ]

    private let gridColumns: [GridItem] = [
        GridItem(.adaptive(minimum: 224, maximum: 260), spacing: 30)
    ]

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var searchTaskId: String {
        "\(query)|\(appState.availFilter.rawValue)|\(immediateTrigger)"
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 30) {
                headerBar
                searchInputBar
                suggestionChipsRow
                resultsArea
            }
            .padding(.horizontal, 56)
            .padding(.top, 104)
            .padding(.bottom, 80)
        }
        .background(PFTheme.bg.ignoresSafeArea())
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                searchFieldFocused = true
            }
        }
        .onChange(of: appState.contentFocusToken) { _, _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                searchFieldFocused = true
            }
        }
        .task(id: searchTaskId) {
            await performDebouncedSearch()
        }
    }

    // MARK: - Header & Input

    private var headerBar: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 32, weight: .bold))
                .foregroundColor(PFTheme.accent)
            Text("Tìm kiếm")
                .font(.system(size: 36, weight: .heavy))
                .foregroundColor(PFTheme.textPrimary)

            Spacer()

            if appState.availFilter != .all {
                HStack(spacing: 8) {
                    Image(systemName: "line.3.horizontal.decrease.circle.fill")
                        .font(.system(size: 18))
                        .foregroundColor(PFTheme.nas)
                    Text("Bộ lọc: \(appState.availFilter.label)")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundColor(PFTheme.textSecondary)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 9)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(0.08))
                )
            }
        }
    }

    private var searchInputBar: some View {
        HStack(spacing: 18) {
            HStack(spacing: 16) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundColor(searchFieldFocused ? PFTheme.accent : PFTheme.textMuted)

                TextField("Tên phim, diễn viên, đạo diễn, thể loại...", text: $query)
                    .font(.system(size: 26, weight: .medium))
                    .foregroundColor(PFTheme.textPrimary)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                    .submitLabel(.search)
                    .focused($searchFieldFocused)
                    .onSubmit {
                        triggerImmediateSearch()
                    }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
            .background {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(PFTheme.bgInput.opacity(0.72))
                    )
            }
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(
                        searchFieldFocused ? Color.white : PFTheme.borderStrong,
                        lineWidth: searchFieldFocused ? 3 : 1.2
                    )
            )
            .animation(.easeOut(duration: 0.18), value: searchFieldFocused)

            Button {
                triggerImmediateSearch()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                    Text("Tìm")
                }
            }
            .buttonStyle(CinemaPrimaryButtonStyle(fill: PFTheme.accent, cornerRadius: 16, horizontalPadding: 32, verticalPadding: 18))

            if !trimmedQuery.isEmpty {
                Button {
                    query = ""
                    results = []
                    hasSearched = false
                    errorMessage = nil
                    loading = false
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "xmark.circle.fill")
                        Text("Xoá")
                    }
                }
                .buttonStyle(CinemaGlassButtonStyle(tint: PFTheme.textSecondary, cornerRadius: 16, horizontalPadding: 26, verticalPadding: 18))
            }
        }
        .focusSection()
    }

    // MARK: - Quick Suggestion Chips

    private var suggestionChipsRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundColor(PFTheme.gold)
                Text("Gợi ý tìm nhanh")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(PFTheme.textMuted)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 14) {
                    ForEach(Self.quickSuggestions, id: \.self) { chip in
                        let isSelected = trimmedQuery.caseInsensitiveCompare(chip) == .orderedSame
                        Button {
                            skipNextDebounce = true
                            query = chip
                            immediateTrigger += 1
                        } label: {
                            Text(chip)
                        }
                        .buttonStyle(
                            CinemaChipButtonStyle(
                                isSelected: isSelected,
                                activeColor: PFTheme.accent,
                                activeTextColor: .white
                            )
                        )
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 12)
            }
            .scrollClipDisabled()
        }
        .focusSection()
    }

    // MARK: - Results Area

    @ViewBuilder
    private var resultsArea: some View {
        if trimmedQuery.isEmpty {
            idlePromptCard
        } else if loading && results.isEmpty {
            HStack(spacing: 16) {
                ProgressView()
                    .tint(PFTheme.accent)
                Text("Đang tìm kiếm “\(trimmedQuery)”...")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundColor(PFTheme.textSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 72)
        } else if !results.isEmpty {
            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 14) {
                    Text("\(results.count) kết quả")
                        .font(.system(size: 26, weight: .bold))
                        .foregroundColor(PFTheme.textPrimary)

                    if loading {
                        ProgressView()
                            .tint(PFTheme.textMuted)
                    }
                }

                LazyVGrid(columns: gridColumns, spacing: 38) {
                    ForEach(results) { item in
                        MediaCardView(
                            item: item,
                            contextMode: .plain,
                            onPlayDirect: { appState.playPrimarySource(of: $0) },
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
            .focusSection()
        } else if let errorMessage {
            VStack(spacing: 18) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 44))
                    .foregroundColor(PFTheme.amber)
                Text(errorMessage)
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundColor(PFTheme.textSecondary)
                Button {
                    triggerImmediateSearch()
                } label: {
                    Label("Thử tìm lại", systemImage: "arrow.clockwise")
                }
                .buttonStyle(CinemaGlassButtonStyle())
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 64)
        } else if hasSearched {
            VStack(spacing: 16) {
                Image(systemName: "film")
                    .font(.system(size: 48))
                    .foregroundColor(PFTheme.textDim)
                Text("Không tìm thấy kết quả cho “\(trimmedQuery)”")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundColor(PFTheme.textPrimary)
                Text("Thử từ khoá khác, tên gốc tiếng Anh hoặc chọn một gợi ý phía trên.")
                    .font(.system(size: 21))
                    .foregroundColor(PFTheme.textMuted)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 64)
            .padding(.horizontal, 36)
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(PFTheme.bgElevated.opacity(0.75))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(PFTheme.border, lineWidth: 1)
            )
        }
    }

    private var idlePromptCard: some View {
        VStack(spacing: 18) {
            Image(systemName: "waveform.and.magnifyingglass")
                .font(.system(size: 52))
                .foregroundColor(PFTheme.nas)

            Text("Tìm phim trong toàn bộ thư viện Plex & Discover")
                .font(.system(size: 28, weight: .bold))
                .foregroundColor(PFTheme.textPrimary)

            Text("Nhập tên phim, diễn viên, đạo diễn hoặc nhấn giữ nút Micro trên Siri Remote để đọc trực tiếp.")
                .font(.system(size: 21))
                .foregroundColor(PFTheme.textMuted)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 68)
        .padding(.horizontal, 40)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(PFTheme.bgElevated.opacity(0.72))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(PFTheme.border, lineWidth: 1)
        )
    }

    // MARK: - Search Execution

    private func triggerImmediateSearch() {
        let cleaned = trimmedQuery
        if cleaned != query {
            query = cleaned
        }
        skipNextDebounce = true
        immediateTrigger += 1
    }

    private func performDebouncedSearch() async {
        let q = trimmedQuery
        guard !q.isEmpty else {
            results = []
            loading = false
            hasSearched = false
            errorMessage = nil
            skipNextDebounce = false
            return
        }

        let immediate = skipNextDebounce
        skipNextDebounce = false

        if !immediate {
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
        }

        guard appState.serverReady else { return }

        loading = true
        errorMessage = nil
        do {
            let res = try await APIClient.shared.searchMedia(
                query: q,
                avail: appState.availFilter.rawValue
            )
            guard !Task.isCancelled else { return }
            results = res.items
            hasSearched = true
        } catch {
            guard !Task.isCancelled else { return }
            results = []
            hasSearched = true
            errorMessage = "Không thể tìm kiếm: \(error.localizedDescription)"
        }
        loading = false
    }
}
