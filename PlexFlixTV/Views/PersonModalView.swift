import SwiftUI

// MARK: - Apple TV Native Cast / Actor / Director Profile & Filmography Modal

struct PersonModalView: View {
    let seedPerson: CastMember
    let onClose: () -> Void
    let onSelectItem: (MediaCardItem) -> Void

    @EnvironmentObject var appState: AppState

    @State private var data: PersonDetailResponse? = nil
    @State private var loading: Bool = true
    @State private var bioExpanded: Bool = false

    private enum PersonFocusTarget: Hashable {
        case closeButton
        case bioToggle
        case firstCard
    }

    @FocusState private var focusedTarget: PersonFocusTarget?

    private var person: PersonInfo? { data?.person }
    private var displayName: String {
        let n = person?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return n.isEmpty ? seedPerson.name : n
    }

    private var photoURL: String {
        if let t = person?.thumb, !t.isEmpty { return t }
        return seedPerson.thumb ?? ""
    }

    private var roleLabel: String {
        let known = (person?.knownFor ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch known {
        case "acting": return "Diễn viên"
        case "directing": return "Đạo diễn"
        case "writing": return "Biên kịch"
        case "production": return "Nhà sản xuất"
        default:
            if !known.isEmpty { return person?.knownFor ?? "" }
            return seedPerson.kind == "director" ? "Đạo diễn" : "Diễn viên"
        }
    }

    private var birthText: String {
        Self.formatBirthInfo(birthday: person?.birthday, deathday: person?.deathday)
    }

    private var cleanSummary: String {
        (person?.summary ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isLongBio: Bool {
        cleanSummary.count > 340
    }

    private var libItems: [MediaCardItem] { data?.libraryItems ?? [] }
    private var discItems: [MediaCardItem] { data?.discoverItems ?? [] }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 36) {
                headerSection
                filmographySection
            }
            .padding(.horizontal, 68)
            .padding(.top, 46)
            .padding(.bottom, 86)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            ZStack {
                PFTheme.bg.ignoresSafeArea()
                LinearGradient(
                    colors: [PFTheme.bgElevated.opacity(0.85), PFTheme.bg, PFTheme.bg],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
            }
        )
        .onExitCommand {
            onClose()
        }
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                focusedTarget = .closeButton
            }
        }
        .task(id: seedPerson.id) {
            await loadPerson()
        }
    }

    // MARK: - Header (Portrait + Bio)

    private var headerSection: some View {
        HStack(alignment: .top, spacing: 44) {
            // Circular Portrait
            ZStack {
                if !photoURL.isEmpty {
                    CachedAsyncImage(urlString: photoURL, maxPixelSize: 520, contentMode: .fill) {
                        initialsPortrait
                    }
                } else {
                    initialsPortrait
                }
            }
            .frame(width: 240, height: 240)
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(Color.white.opacity(0.22), lineWidth: 2.5))
            .shadow(color: Color.black.opacity(0.65), radius: 26, y: 10)

            VStack(alignment: .leading, spacing: 14) {
                // Top row: badges + Close button
                HStack(alignment: .center, spacing: 12) {
                    if !roleLabel.isEmpty {
                        badgePill(text: roleLabel, icon: "person.fill", fg: PFTheme.textPrimary, bg: Color.white.opacity(0.11), border: Color.white.opacity(0.18))
                    }

                    if let role = seedPerson.role, !role.isEmpty, role != "Đạo diễn" {
                        badgePill(text: "Vai \(role)", icon: nil, fg: .black, bg: PFTheme.gold, border: PFTheme.gold)
                    }

                    if !loading && !libItems.isEmpty {
                        badgePill(text: "\(libItems.count) phim trong thư viện", icon: "film.fill", fg: PFTheme.green, bg: PFTheme.green.opacity(0.18), border: PFTheme.green.opacity(0.45))
                    }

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
                    .focused($focusedTarget, equals: .closeButton)
                }

                Text(displayName)
                    .font(.system(size: 50, weight: .black))
                    .foregroundColor(PFTheme.textPrimary)
                    .lineLimit(2)

                if !birthText.isEmpty || (person?.birthplace?.isEmpty == false) {
                    HStack(spacing: 22) {
                        if !birthText.isEmpty {
                            HStack(spacing: 8) {
                                Image(systemName: "calendar")
                                    .foregroundColor(PFTheme.gold)
                                Text(birthText)
                            }
                        }
                        if let place = person?.birthplace, !place.isEmpty {
                            HStack(spacing: 8) {
                                Image(systemName: "mappin.and.ellipse")
                                    .foregroundColor(PFTheme.nas)
                                Text(place)
                            }
                        }
                    }
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundColor(PFTheme.textSecondary)
                }

                if loading {
                    HStack(spacing: 12) {
                        ProgressView()
                            .tint(PFTheme.accent)
                        Text("Đang tải tiểu sử & danh sách phim từ Plex…")
                            .font(.system(size: 21, weight: .medium))
                            .foregroundColor(PFTheme.textMuted)
                    }
                    .padding(.top, 8)
                } else if !cleanSummary.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(cleanSummary)
                            .font(.system(size: 22, weight: .regular))
                            .foregroundColor(PFTheme.textSecondary)
                            .lineSpacing(7)
                            .lineLimit(isLongBio && !bioExpanded ? 4 : nil)
                            .fixedSize(horizontal: false, vertical: true)

                        if isLongBio {
                            Button {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    bioExpanded.toggle()
                                }
                            } label: {
                                HStack(spacing: 8) {
                                    Text(bioExpanded ? "Thu gọn tiểu sử" : "Xem thêm tiểu sử")
                                    Image(systemName: bioExpanded ? "chevron.up" : "chevron.down")
                                        .font(.system(size: 16, weight: .bold))
                                }
                            }
                            .buttonStyle(CinemaChipButtonStyle(isSelected: false))
                            .focused($focusedTarget, equals: .bioToggle)
                        }
                    }
                    .padding(.top, 4)
                } else {
                    Text("Chưa có tiểu sử chi tiết trên Plex Discover.")
                        .font(.system(size: 21))
                        .foregroundColor(PFTheme.textDim)
                        .padding(.top, 6)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .focusSection()
    }

    private var initialsPortrait: some View {
        ZStack {
            PFTheme.posterFallback
            Text(Self.initials(for: displayName))
                .font(.system(size: 74, weight: .black))
                .foregroundColor(PFTheme.textSecondary)
        }
    }

    // MARK: - Filmography Shelves

    @ViewBuilder
    private var filmographySection: some View {
        if !loading {
            if !libItems.isEmpty {
                shelfBlock(
                    title: "Có sẵn trong thư viện của bạn",
                    items: libItems,
                    focusFirst: true
                )
            }

            if !discItems.isEmpty {
                shelfBlock(
                    title: "Phim nổi bật khác",
                    items: discItems,
                    focusFirst: libItems.isEmpty
                )
            }

            if libItems.isEmpty && discItems.isEmpty {
                Text("Chưa tìm thấy phim nào của \(displayName) trong thư viện hiện tại.")
                    .font(.system(size: 24, weight: .medium))
                    .foregroundColor(PFTheme.textMuted)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 48)
            }
        }
    }

    private func shelfBlock(title: String, items: [MediaCardItem], focusFirst: Bool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(title)
                    .font(.system(size: 32, weight: .bold))
                    .foregroundColor(PFTheme.textPrimary)
                Text("(\(items.count))")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundColor(PFTheme.textMuted)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 28) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                        let card = MediaCardView(
                            item: item,
                            isWide: false,
                            contextMode: .plain,
                            onPlayDirect: { appState.playPrimarySource(of: $0) },
                            onToggleWatchlist: { target in
                                Task { _ = await appState.toggleWatchlist(for: target) }
                            },
                            onToggleWatched: { target in
                                Task { await appState.toggleItemWatched(target) }
                            },
                            onSelect: { selected in
                                onSelectItem(selected)
                            }
                        )
                        if focusFirst && idx == 0 {
                            card.focused($focusedTarget, equals: .firstCard)
                        } else {
                            card
                        }
                    }
                }
                .padding(.vertical, 24)
                .padding(.horizontal, 8)
            }
            .focusSection()
        }
    }

    private func badgePill(text: String, icon: String?, fg: Color, bg: Color, border: Color) -> some View {
        HStack(spacing: 6) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .bold))
            }
            Text(text)
                .font(.system(size: 16, weight: .heavy))
        }
        .foregroundColor(fg)
        .padding(.horizontal, 13)
        .padding(.vertical, 6)
        .background(Capsule().fill(bg))
        .overlay(Capsule().strokeBorder(border, lineWidth: 1.2))
    }

    // MARK: - Networking & Formatting

    private func loadPerson() async {
        loading = true
        bioExpanded = false
        do {
            let res = try await APIClient.shared.fetchPersonDetail(
                name: seedPerson.name,
                tagKey: seedPerson.tagKey ?? ""
            )
            if Task.isCancelled { return }
            data = res
            loading = false
            if !res.libraryItems.isEmpty || !res.discoverItems.isEmpty {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                    focusedTarget = .firstCard
                }
            }
        } catch {
            if Task.isCancelled { return }
            data = PersonDetailResponse(
                person: PersonInfo(name: seedPerson.name, tagKey: seedPerson.tagKey, thumb: seedPerson.thumb),
                libraryItems: [],
                discoverItems: []
            )
            loading = false
        }
    }

    private static func initials(for name: String) -> String {
        let parts = name.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0.isWhitespace })
        guard let first = parts.first else { return "?" }
        if parts.count == 1 {
            return String(first.prefix(2)).uppercased()
        }
        let last = parts.last ?? first
        return "\(first.prefix(1))\(last.prefix(1))".uppercased()
    }

    private static func formatBirthInfo(birthday: String?, deathday: String?) -> String {
        guard let b = birthday?.trimmingCharacters(in: .whitespacesAndNewlines), !b.isEmpty else { return "" }
        let parts = b.split(separator: "-")
        guard parts.count >= 3,
              let yr = Int(parts[0]),
              let mo = Int(parts[1]),
              let dy = Int(parts[2].prefix(2)) else {
            return b
        }
        let base = String(format: "%02d/%02d/%04d", dy, mo, yr)
        if let d = deathday?.trimmingCharacters(in: .whitespacesAndNewlines), !d.isEmpty {
            let dp = d.split(separator: "-")
            if dp.count >= 3, let dyr = Int(dp[0]), let dmo = Int(dp[1]), let ddy = Int(dp[2].prefix(2)) {
                return String(format: "%@ – %02d/%02d/%04d (%d tuổi)", base, ddy, dmo, dyr, max(0, dyr - yr))
            }
            return base
        }
        let now = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        let curYr = now.year ?? yr
        let curMo = now.month ?? mo
        let curDy = now.day ?? dy
        var age = curYr - yr
        if curMo < mo || (curMo == mo && curDy < dy) {
            age -= 1
        }
        return (age > 0 && age < 130) ? "\(base) (\(age) tuổi)" : base
    }
}
