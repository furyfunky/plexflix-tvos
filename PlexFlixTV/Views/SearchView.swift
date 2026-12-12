import SwiftUI
import UIKit

// MARK: - Search state (shared by the tvOS search keyboard and the SwiftUI results)

@MainActor
final class SearchModel: ObservableObject {
    @Published var query: String = ""
    @Published var response: SearchResponse? = nil
    @Published var loading: Bool = false
    @Published var errorMessage: String? = nil
    @Published var recent: [String] = UserDefaults.standard.stringArray(forKey: SearchModel.recentKey) ?? []

    static let recentKey = "plexflix_tvos_recent_searches_v1"
    static let quickSuggestions: [String] = [
        "Hàn Quốc", "Cổ trang", "Kinh dị", "Trinh thám", "Christopher Nolan",
        "Châu Tinh Trì", "Trấn Thành", "Anime", "Spider-Man"
    ]

    weak var searchController: UISearchController?
    weak var containerController: UIViewController?
    var availFilter: String = "all"
    private var searchTask: Task<Void, Never>?

    var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Called on every keystroke / dictation update from the tvOS keyboard.
    func updateQuery(_ text: String) {
        guard text != query else { return }
        query = text
        schedule(immediate: false)
    }

    /// Tapping a suggestion or a recent search fills the keyboard field too.
    func setQuery(_ text: String) {
        searchController?.searchBar.text = text
        query = text
        schedule(immediate: true)
    }

    func schedule(immediate: Bool) {
        searchTask?.cancel()
        let q = trimmedQuery
        guard !q.isEmpty else {
            response = nil
            loading = false
            errorMessage = nil
            return
        }
        let avail = availFilter
        searchTask = Task { [weak self] in
            if !immediate {
                try? await Task.sleep(nanoseconds: 260_000_000)
            }
            guard !Task.isCancelled, let self else { return }
            self.loading = true
            do {
                let first = try await APIClient.shared.searchMedia(query: q, avail: avail)
                guard !Task.isCancelled else { return }
                self.response = first
                self.errorMessage = nil
                self.loading = false
                // Plex Discover (photos of people, titles not in the library) can arrive a bit later.
                if first.discoverPending == true {
                    try? await Task.sleep(nanoseconds: 1_100_000_000)
                    guard !Task.isCancelled else { return }
                    let full = try await APIClient.shared.searchMedia(query: q, avail: avail, discoverWait: 2.5)
                    guard !Task.isCancelled else { return }
                    self.response = full
                }
            } catch {
                guard !Task.isCancelled else { return }
                self.loading = false
                if self.response == nil {
                    self.errorMessage = "Không thể tìm kiếm: \(error.localizedDescription)"
                }
            }
        }
    }

    func rememberCurrentQuery() {
        let q = trimmedQuery
        guard q.count >= 2 else { return }
        var list = recent.filter { $0.caseInsensitiveCompare(q) != .orderedSame }
        list.insert(q, at: 0)
        recent = Array(list.prefix(10))
        UserDefaults.standard.set(recent, forKey: Self.recentKey)
    }

    /// Put the remote's focus on the search keyboard when Search opens (like the Plex / TV apps) instead of
    /// leaving it in the side rail. Skipped when focus is already inside search (keyboard or a result).
    func focusKeyboard() {
        Task { @MainActor [weak self] in
            // Twice: SwiftUI may still be settling its own default focus after the tab switch.
            for pause: UInt64 in [150_000_000, 350_000_000] {
                try? await Task.sleep(nanoseconds: pause)
                guard let container = self?.containerController, let window = container.view.window,
                      let system = UIFocusSystem.focusSystem(for: window) else { continue }
                if let item = system.focusedItem, Self.focus(item, isInside: container) {
                    return
                }
                system.requestFocusUpdate(to: container)
            }
        }
    }

    private static func focus(_ item: UIFocusEnvironment, isInside container: UIFocusEnvironment) -> Bool {
        var env: UIFocusEnvironment? = item
        while let current = env {
            if current === container {
                return true
            }
            env = current.parentFocusEnvironment
        }
        return false
    }

    func clearRecent() {
        recent = []
        UserDefaults.standard.removeObject(forKey: Self.recentKey)
    }

    var sections: [SearchSection] {
        guard let res = response else { return [] }
        if let grouped = res.sections, !grouped.isEmpty {
            return grouped
        }
        // Older servers only send a flat list.
        return res.items.isEmpty ? [] : [SearchSection(id: "all", kind: "media", title: "Kết quả", items: res.items, people: nil)]
    }
}

// MARK: - Screen

struct SearchView: View {
    @EnvironmentObject var appState: AppState
    @StateObject private var model = SearchModel()

    var body: some View {
        TVSearchContainer(model: model, appState: appState)
            .background(PFTheme.bg.ignoresSafeArea())
            .onAppear {
                // Search always covers everything: titles missing from the library have their own row,
                // and the Home filter bar is hidden here (it covered the keyboard's placeholder).
                model.availFilter = "all"
                consumePendingQuery()
                model.focusKeyboard()
            }
            .onChange(of: appState.searchFocusToken) { _, _ in
                model.focusKeyboard()
            }
            .onChange(of: appState.pendingSearchQuery) { _, _ in
                consumePendingQuery()
            }
    }

    private func consumePendingQuery() {
        guard let q = appState.pendingSearchQuery else { return }
        appState.pendingSearchQuery = nil
        // Let UIKit create the search controller first when the tab was just opened.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            model.setQuery(q)
        }
    }
}

/// The standard Apple TV search experience: inline keyboard (with Siri dictation) on top,
/// live results underneath, exactly like the Plex / TV apps.
struct TVSearchContainer: UIViewControllerRepresentable {
    @ObservedObject var model: SearchModel
    let appState: AppState

    func makeCoordinator() -> Coordinator {
        Coordinator(model: model)
    }

    func makeUIViewController(context: Context) -> UIViewController {
        let resultsHost = UIHostingController(
            rootView: AnyView(SearchResultsView(model: model).environmentObject(appState))
        )
        resultsHost.view.backgroundColor = .clear

        let search = UISearchController(searchResultsController: resultsHost)
        search.searchResultsUpdater = context.coordinator
        search.obscuresBackgroundDuringPresentation = false
        search.hidesNavigationBarDuringPresentation = false
        search.searchBar.placeholder = "Phim, phim bộ, diễn viên, đạo diễn, thể loại…"
        model.searchController = search

        let container = UISearchContainerViewController(searchController: search)
        container.view.backgroundColor = .clear
        model.containerController = container
        return container
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}

    final class Coordinator: NSObject, UISearchResultsUpdating {
        let model: SearchModel

        init(model: SearchModel) {
            self.model = model
        }

        func updateSearchResults(for searchController: UISearchController) {
            let text = searchController.searchBar.text ?? ""
            Task { @MainActor [model] in
                model.updateQuery(text)
            }
        }
    }
}

// MARK: - Results

struct SearchResultsView: View {
    @ObservedObject var model: SearchModel
    @EnvironmentObject var appState: AppState

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 30) {
                if model.trimmedQuery.isEmpty {
                    idleContent
                } else if !model.sections.isEmpty {
                    ForEach(model.sections) { section in
                        sectionView(section)
                    }
                } else if model.loading {
                    HStack(spacing: 16) {
                        ProgressView().tint(PFTheme.accent)
                        Text("Đang tìm “\(model.trimmedQuery)”…")
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundColor(PFTheme.textSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 48)
                } else if let err = model.errorMessage {
                    messageCard(icon: "exclamationmark.triangle.fill", title: err,
                                detail: "Kiểm tra kết nối tới máy chủ PlexFlix rồi thử lại.")
                } else if model.response != nil {
                    messageCard(icon: "film", title: "Không tìm thấy “\(model.trimmedQuery)”",
                                detail: "Thử tên gốc, tên tiếng Anh, tên diễn viên hoặc bớt vài chữ.")
                }
            }
            .padding(.horizontal, 48)
            .padding(.vertical, 20)
        }
    }

    @ViewBuilder
    private func sectionView(_ section: SearchSection) -> some View {
        if section.kind == "people" {
            SearchPeopleRow(title: section.title, people: section.people ?? []) { person in
                model.rememberCurrentQuery()
                appState.selectedPerson = person.castMember
            }
        } else if let items = section.items, !items.isEmpty {
            MediaRowView(
                row: FeedRow(id: "search_\(section.id)", title: section.title,
                             subtitle: nil, isContinue: nil, items: items),
                onPlayDirect: { appState.playPrimarySource(of: $0) },
                onToggleWatchlist: { target in
                    Task { _ = await appState.toggleWatchlist(for: target) }
                },
                onToggleWatched: { target in
                    Task { await appState.toggleItemWatched(target) }
                }
            ) { selected in
                model.rememberCurrentQuery()
                appState.openItem(selected)
            }
        }
    }

    private var idleContent: some View {
        VStack(alignment: .leading, spacing: 26) {
            if !model.recent.isEmpty {
                chipRow(title: "Tìm gần đây", icon: "clock.arrow.circlepath", chips: model.recent, trailing: true)
            }
            chipRow(title: "Gợi ý", icon: "sparkles", chips: SearchModel.quickSuggestions, trailing: false)
            Text("Gõ tên phim (có dấu hay không dấu đều được, tên tiếng Anh, tên gốc), tên diễn viên, đạo diễn, thể loại hoặc quốc gia. Giữ nút micro trên Siri Remote để nói.")
                .font(.system(size: 20))
                .foregroundColor(PFTheme.textMuted)
                .padding(.horizontal, 10)
        }
    }

    private func chipRow(title: String, icon: String, chips: [String], trailing: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .bold))
                    .foregroundColor(PFTheme.gold)
                Text(title)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundColor(PFTheme.textMuted)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 14) {
                    ForEach(chips, id: \.self) { chip in
                        Button(chip) {
                            model.setQuery(chip)
                        }
                        .buttonStyle(CinemaChipButtonStyle(isSelected: false))
                    }
                    if trailing {
                        Button {
                            model.clearRecent()
                        } label: {
                            Label("Xoá", systemImage: "xmark")
                        }
                        .buttonStyle(CinemaChipButtonStyle(isSelected: false))
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 12)
            }
            .scrollClipDisabled()
        }
        .focusSection()
    }

    private func messageCard(icon: String, title: String, detail: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 44))
                .foregroundColor(PFTheme.textDim)
            Text(title)
                .font(.system(size: 26, weight: .bold))
                .foregroundColor(PFTheme.textPrimary)
                .multilineTextAlignment(.center)
            Text(detail)
                .font(.system(size: 20))
                .foregroundColor(PFTheme.textMuted)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }
}

// MARK: - People row (actors & directors)

struct SearchPeopleRow: View {
    let title: String
    let people: [SearchPerson]
    let onSelect: (SearchPerson) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 30, weight: .bold))
                .foregroundColor(PFTheme.textPrimary)
                .padding(.horizontal, 10)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 26) {
                    ForEach(people) { person in
                        Button {
                            onSelect(person)
                        } label: {
                            personCard(person)
                        }
                        .buttonStyle(CinemaCardButtonStyle(cornerRadius: 18, focusScale: 1.07))
                    }
                }
                .padding(.vertical, 20)
                .padding(.horizontal, 10)
            }
            .scrollClipDisabled()
        }
        .focusSection()
    }

    private func personCard(_ person: SearchPerson) -> some View {
        VStack(spacing: 10) {
            ZStack {
                if let thumb = person.thumb, !thumb.isEmpty {
                    CachedAsyncImage(urlString: thumb, maxPixelSize: 320, contentMode: .fill) {
                        initials(person.name)
                    }
                } else {
                    initials(person.name)
                }
            }
            .frame(width: 150, height: 150)
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 2))

            VStack(spacing: 3) {
                Text(person.name)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(PFTheme.textPrimary)
                    .lineLimit(1)
                if let alias = person.alias, !alias.isEmpty {
                    Text(alias)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(PFTheme.textSecondary)
                        .lineLimit(1)
                }
                Text(subtitle(person))
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(PFTheme.textMuted)
                    .lineLimit(1)
            }
            .frame(width: 176)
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

    private func subtitle(_ person: SearchPerson) -> String {
        let role = person.role ?? "Diễn viên"
        if let n = person.libraryCount, n > 0 {
            return "\(role) · \(n) phim"
        }
        return role
    }

    private func initials(_ name: String) -> some View {
        let letters = name.split(separator: " ").prefix(2).compactMap { $0.first }.map(String.init).joined()
        return ZStack {
            Circle().fill(PFTheme.bgInput)
            Text(letters.uppercased())
                .font(.system(size: 44, weight: .heavy))
                .foregroundColor(PFTheme.textSecondary)
        }
    }
}
