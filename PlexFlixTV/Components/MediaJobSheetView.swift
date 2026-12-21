import SwiftUI

struct MediaJobSheetView: View {
    let request: JobSheetRequest
    let onDismiss: () -> Void

    @EnvironmentObject var appState: AppState

    @State private var lockedEpisode: EpisodeItem?
    @State private var selectedSeasonNum: Int
    @State private var scopeMode: String // "range" | "season" | "series" | "unwatched"
    @State private var episodeRange: String

    // Options
    @State private var includeViSub: Bool = true
    @State private var autoVoiceover: Bool = false
    @State private var hideOriginal: Bool = true
    @State private var forceRedo: Bool = false

    // Preflight & submit state
    @State private var preflight: JobPreflight? = nil
    @State private var loadingPreflight: Bool = true
    @State private var submitting: Bool = false
    @State private var errorMessage: String? = nil

    private enum SheetFocus: Hashable {
        case enqueueButton
    }

    @FocusState private var focusedField: SheetFocus?

    init(request: JobSheetRequest, onDismiss: @escaping () -> Void) {
        self.request = request
        self.onDismiss = onDismiss

        let isShow = request.item.isShow
        let initialSeason = request.initialEpisode?.seasonNum
            ?? request.initialSeasonNum
            ?? request.seasons.first?.seasonNum
            ?? 1

        let initialScope: String
        if !isShow {
            initialScope = "season"
        } else if request.initialSeasonNum != nil {
            initialScope = "season"
        } else {
            initialScope = request.mode == "voiceover" ? "range" : "season"
        }

        _lockedEpisode = State(initialValue: request.initialEpisode)
        _selectedSeasonNum = State(initialValue: initialSeason)
        _scopeMode = State(initialValue: initialScope)
        _episodeRange = State(initialValue: request.mode == "voiceover" ? "1-1" : "1-5")
    }

    // MARK: - Computed Properties

    private var isShow: Bool { request.item.isShow }
    private var isDownloadMode: Bool { request.mode == "download" }
    private var isCombo: Bool { isDownloadMode && autoVoiceover }
    private var needsSer7: Bool { !isDownloadMode || autoVoiceover }

    private var targetRatingKey: String {
        if let ep = lockedEpisode { return ep.ratingKey }
        if isShow, let srk = request.source.showRatingKey, !srk.isEmpty { return srk }
        return request.source.ratingKey
    }

    private var targetMediaType: String {
        if lockedEpisode != nil { return "episode" }
        return isShow ? "show" : "movie"
    }

    private var activeSeasonObj: SeasonItem? {
        request.seasons.first(where: { $0.seasonNum == selectedSeasonNum }) ?? request.seasons.first
    }

    /// Episodes of the selected season not marked watched (in-progress ones count as not watched).
    private var unwatchedEpisodes: [EpisodeItem] {
        (activeSeasonObj?.episodes ?? []).filter { !$0.watched }
    }

    /// e.g. "28-36" or "3,5-6": sent as a normal season + episode_range, which the server already understands.
    private var unwatchedRange: String {
        Self.compactRange(unwatchedEpisodes.map { $0.episodeNum })
    }

    private static func compactRange(_ nums: [Int]) -> String {
        let sorted = Array(Set(nums.filter { $0 >= 0 })).sorted()
        var parts: [String] = []
        var i = 0
        while i < sorted.count {
            var j = i
            while j + 1 < sorted.count && sorted[j + 1] == sorted[j] + 1 {
                j += 1
            }
            parts.append(j > i ? "\(sorted[i])-\(sorted[j])" : "\(sorted[i])")
            i = j + 1
        }
        return parts.joined(separator: ",")
    }

    private var totalSeriesEpisodes: Int {
        request.seasons.reduce(0) { acc, s in
            acc + (s.episodeCount > 0 ? s.episodeCount : s.episodes.count)
        }
    }

    private var effectiveNas: NasCapability? {
        preflight?.nas ?? appState.capabilities?.nas
    }

    private var effectiveSer7: Ser7Capability? {
        preflight?.ser7 ?? appState.capabilities?.ser7
    }

    private var ser7Status: String {
        effectiveSer7?.status ?? "offline"
    }

    private var nasUnavailable: Bool {
        if let nas = effectiveNas { return !nas.available }
        return false
    }

    private var preflightQueryKey: String {
        let epKey = lockedEpisode?.ratingKey ?? ""
        let trimmedRange = episodeRange.trimmingCharacters(in: .whitespacesAndNewlines)
        let unwatchedKey = scopeMode == "unwatched" ? unwatchedRange : ""
        return "\(request.source.serverId)|\(targetRatingKey)|\(targetMediaType)|\(epKey)|\(scopeMode)|\(selectedSeasonNum)|\(trimmedRange)|\(unwatchedKey)"
    }

    private var accentColor: Color {
        if isCombo { return PFTheme.dub }
        return isDownloadMode ? PFTheme.nas : PFTheme.dub
    }

    // MARK: - Body

    var body: some View {
        ZStack {
            PFTheme.bgModal.ignoresSafeArea()

            VStack(spacing: 0) {
                topAccentStrip

                headerSection
                    .padding(.horizontal, 56)
                    .padding(.top, 28)
                    .padding(.bottom, 20)

                Divider().background(PFTheme.border)

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 26) {
                        if let ep = lockedEpisode {
                            lockedEpisodeBanner(ep)
                        }

                        preflightCard

                        if isShow && lockedEpisode == nil {
                            scopePickerCard
                        }

                        optionsCard

                        if let err = errorMessage, !err.isEmpty {
                            HStack(spacing: 12) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundColor(PFTheme.danger)
                                Text(err)
                                    .font(.system(size: 20, weight: .semibold))
                                    .foregroundColor(PFTheme.danger)
                            }
                            .padding(18)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(PFTheme.danger.opacity(0.14)))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(PFTheme.danger.opacity(0.45), lineWidth: 1.2))
                        }
                    }
                    .padding(.horizontal, 56)
                    .padding(.vertical, 28)
                }

                Divider().background(PFTheme.border)

                footerBar
                    .padding(.horizontal, 56)
                    .padding(.vertical, 24)
            }
        }
        .onExitCommand {
            onDismiss()
        }
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
                focusedField = .enqueueButton
            }
        }
        .task(id: preflightQueryKey) {
            await loadPreflight()
        }
    }

    // MARK: - Top Accent & Header

    private var topAccentStrip: some View {
        Group {
            if isCombo {
                Rectangle().fill(PFTheme.comboGradient)
            } else {
                Rectangle().fill(isDownloadMode ? PFTheme.nas : PFTheme.dub)
            }
        }
        .frame(height: 7)
    }

    private var headerSection: some View {
        HStack(spacing: 18) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(
                        isCombo
                            ? AnyShapeStyle(
                                LinearGradient(
                                    colors: [PFTheme.nas.opacity(0.28), PFTheme.dub.opacity(0.28)],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            : AnyShapeStyle(accentColor.opacity(0.20))
                    )
                    .frame(width: 64, height: 64)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(accentColor.opacity(0.50), lineWidth: 1.5)
                    )
                Image(systemName: isCombo ? "sparkles" : (isDownloadMode ? "arrow.down.circle.fill" : "mic.fill"))
                    .font(.system(size: 30, weight: .bold))
                    .foregroundColor(accentColor)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(
                    isCombo
                        ? "Tải Funky_NAS & Thuyết minh Việt (Ser7 GPU)"
                        : (isDownloadMode ? "Tải phim về Funky_NAS" : "Tạo Thuyết minh Việt · Ser7 GPU")
                )
                .font(.system(size: 34, weight: .heavy))
                .foregroundColor(PFTheme.textPrimary)

                Text(
                    "\(request.item.title)\(request.item.year > 0 ? " (\(request.item.year))" : "") · Nguồn: \(request.source.serverName)"
                )
                .font(.system(size: 21, weight: .medium))
                .foregroundColor(PFTheme.textMuted)
                .lineLimit(1)
            }

            Spacer()

            Button {
                onDismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 22, weight: .bold))
            }
            .buttonStyle(CinemaGlassButtonStyle(tint: PFTheme.textPrimary, cornerRadius: 24, horizontalPadding: 18, verticalPadding: 14))
        }
    }

    // MARK: - Locked Episode Banner

    private func lockedEpisodeBanner(_ ep: EpisodeItem) -> some View {
        HStack(spacing: 16) {
            Image(systemName: "film.fill")
                .font(.system(size: 24, weight: .semibold))
                .foregroundColor(accentColor)

            VStack(alignment: .leading, spacing: 4) {
                Text("Đang chọn tập lẻ")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(PFTheme.textDim)
                    .textCase(.uppercase)
                Text("\(String(format: "S%02dE%02d", ep.seasonNum, ep.episodeNum)) · \(ep.displayHeading)")
                    .font(.system(size: 23, weight: .bold))
                    .foregroundColor(PFTheme.textPrimary)
                    .lineLimit(1)
            }

            Spacer()

            if isShow && !request.seasons.isEmpty {
                Button {
                    selectedSeasonNum = ep.seasonNum
                    episodeRange = "\(ep.episodeNum)-\(ep.episodeNum)"
                    scopeMode = "range"
                    lockedEpisode = nil
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "slider.horizontal.3")
                        Text("Đổi phạm vi tập")
                    }
                    .font(.system(size: 20, weight: .semibold))
                }
                .buttonStyle(CinemaGlassButtonStyle(tint: accentColor, cornerRadius: 12, horizontalPadding: 20, verticalPadding: 12))
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 18)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(accentColor.opacity(0.11))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(accentColor.opacity(0.42), lineWidth: 1.5)
        )
    }

    // MARK: - Pre-Flight Readiness Card

    private var preflightCard: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("KIỂM TRA TRƯỚC KHI CHẠY (PRE-FLIGHT)")
                    .font(.system(size: 18, weight: .heavy))
                    .foregroundColor(PFTheme.textMuted)
                    .tracking(0.8)

                Spacer()

                if loadingPreflight {
                    HStack(spacing: 8) {
                        ProgressView()
                            .scaleEffect(0.75)
                        Text("Đang quét...")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundColor(PFTheme.textMuted)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 14) {
                // Row 1: Source file status
                preflightRow(icon: "externaldrive.fill", label: "File nguồn") {
                    if let pf = preflight, pf.onNas {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundColor(PFTheme.green)
                            Text(
                                pf.episodesTotal > 1
                                    ? "Đã có trên Funky_NAS (\(pf.episodesOnNas)/\(pf.episodesTotal) tập)"
                                    : "Đã có trên Funky_NAS"
                            )
                            .foregroundColor(PFTheme.green)
                        }
                    } else if needsSer7 {
                        Text("Tự động tải từ \(request.source.serverName) về NAS → rồi tạo thuyết minh")
                            .foregroundColor(PFTheme.nas)
                    } else {
                        Text("Tải trực tiếp từ \(request.source.serverName) về Funky_NAS")
                            .foregroundColor(PFTheme.nas)
                    }
                }

                // Row 2: Vietnamese subtitle readiness
                preflightRow(icon: "captions.bubble.fill", label: "Phụ đề Việt") {
                    if loadingPreflight && preflight == nil {
                        Text("Đang kiểm tra track phụ đề...")
                            .foregroundColor(PFTheme.textMuted)
                    } else if let pf = preflight, pf.hasViSub {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundColor(PFTheme.green)
                            Text("Có phụ đề Việt (\(pf.viSubSource.isEmpty ? "SRT / MKV" : pf.viSubSource))")
                                .foregroundColor(PFTheme.green)
                        }
                    } else {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundColor(PFTheme.amber)
                            let note = preflight?.viSubNote ?? ""
                            Text(
                                note.isEmpty
                                    ? "Chưa phát hiện phụ đề Việt dạng chữ"
                                    : "Chưa phát hiện phụ đề Việt dạng chữ · \(note)"
                            )
                            .foregroundColor(PFTheme.amber)
                        }
                    }
                }

                // Row 3: Ser7 GPU status (shown for voiceover or download+autoVoiceover)
                if needsSer7 {
                    preflightRow(icon: "cpu.fill", label: "Ser7 GPU") {
                        HStack(spacing: 10) {
                            Circle()
                                .fill(ser7StatusColor)
                                .frame(width: 12, height: 12)
                            Text(ser7StatusSummary)
                                .foregroundColor(ser7StatusColor)
                        }
                    }
                }

                // Row 4: Destination NAS preview + disk & size info
                preflightRow(icon: "folder.fill", label: "Đích NAS") {
                    VStack(alignment: .leading, spacing: 6) {
                        let fallbackPath = "Funky_NAS → /\(isShow ? "TV Shows" : "Movies")/\(request.item.title)\(request.item.year > 0 ? " (\(request.item.year))" : "")"
                        let destPath = (preflight?.destPreview.isEmpty == false) ? preflight!.destPreview : fallbackPath
                        Text(destPath)
                            .font(.system(size: 19, weight: .medium, design: .monospaced))
                            .foregroundColor(PFTheme.textPrimary)
                            .lineLimit(2)

                        HStack(spacing: 14) {
                            if let nas = effectiveNas {
                                if nas.available {
                                    Text("Còn trống \(Int(nas.freeGb.rounded())) GB")
                                        .foregroundColor(nas.freeGb < 20 ? PFTheme.amber : PFTheme.textMuted)
                                } else {
                                    Text("⚠ NAS chưa kết nối")
                                        .foregroundColor(PFTheme.danger)
                                }
                            }

                            if let pf = preflight, pf.estimatedSizeBytes > 0 {
                                Text("· Ước tính ~\(PFFormat.bytes(pf.estimatedSizeBytes))")
                                    .foregroundColor(PFTheme.textSecondary)
                            }

                            if preflight?.hasDubbed == true {
                                Text("· ✓ Đã có bản thuyết minh")
                                    .foregroundColor(PFTheme.dub)
                            }
                        }
                        .font(.system(size: 18, weight: .semibold))
                    }
                }
            }
        }
        .padding(24)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(PFTheme.bgElevated)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(PFTheme.border, lineWidth: 1.2)
        )
    }

    private func preflightRow<Content: View>(
        icon: String,
        label: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .semibold))
                .foregroundColor(PFTheme.textDim)
                .frame(width: 28, alignment: .center)
                .padding(.top, 2)

            Text(label)
                .font(.system(size: 20, weight: .bold))
                .foregroundColor(PFTheme.textMuted)
                .frame(width: 155, alignment: .leading)

            content()
                .font(.system(size: 20, weight: .semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var ser7StatusColor: Color {
        switch ser7Status {
        case "ready": return PFTheme.green
        case "busy": return PFTheme.amber
        default: return PFTheme.textMuted
        }
    }

    private var ser7StatusSummary: String {
        let gpuCount = effectiveSer7?.gpus.count ?? 0
        let prefix = gpuCount > 0 ? "\(gpuCount)× " : "2× "
        let ver = (effectiveSer7?.engineVer.isEmpty == false) ? effectiveSer7!.engineVer : "OmniVoice v7"
        let reason = effectiveSer7?.reason ?? ""

        switch ser7Status {
        case "ready":
            return "\(prefix)RTX 5060 Ti sẵn sàng (\(ver))"
        case "busy":
            return reason.isEmpty ? "Đang bận · Tự xếp hàng chờ" : "Đang bận · \(reason)"
        default:
            return reason.isEmpty ? "Ser7 đang tắt · Lưu vào hàng đợi" : "Ser7 đang tắt · \(reason)"
        }
    }

    // MARK: - TV Show Scope Picker

    private var scopePickerCard: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("PHẠM VI TẬP XỬ LÝ")
                .font(.system(size: 18, weight: .heavy))
                .foregroundColor(PFTheme.textMuted)
                .tracking(0.8)

            // Season chip selector when multiple seasons exist and not whole series
            if request.seasons.count > 1 && scopeMode != "series" {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(request.seasons) { season in
                            let isSel = season.seasonNum == selectedSeasonNum
                            let epCount = season.episodeCount > 0 ? season.episodeCount : season.episodes.count
                            let title = season.title.isEmpty ? "Season \(season.seasonNum)" : season.title
                            Button {
                                selectedSeasonNum = season.seasonNum
                            } label: {
                                Text("\(title) (\(epCount) tập)")
                            }
                            .buttonStyle(
                                CinemaChipButtonStyle(
                                    isSelected: isSel,
                                    activeColor: accentColor,
                                    activeTextColor: isDownloadMode && !isCombo ? .black : .white
                                )
                            )
                        }
                    }
                    .padding(.vertical, 8)
                    .padding(.horizontal, 4)
                }
                .focusSection()
            }

            // Scope chips
            HStack(spacing: 16) {
                scopeChipButton(
                    title: "Tập lẻ / Khoảng tập",
                    subtitle: "VD: 1-1, 1-5",
                    modeValue: "range"
                )

                let seasonEps = activeSeasonObj.map { $0.episodeCount > 0 ? $0.episodeCount : $0.episodes.count } ?? 0
                scopeChipButton(
                    title: "Cả Season \(selectedSeasonNum)",
                    subtitle: seasonEps > 0 ? "\(seasonEps) tập" : "Toàn mùa",
                    modeValue: "season"
                )

                if !(activeSeasonObj?.episodes.isEmpty ?? true) {
                    let unwatchedCount = unwatchedEpisodes.count
                    scopeChipButton(
                        title: "Tập chưa xem",
                        subtitle: unwatchedCount > 0
                            ? "\(unwatchedCount) tập · Season \(selectedSeasonNum)"
                            : "Đã xem hết Season \(selectedSeasonNum)",
                        modeValue: "unwatched"
                    )
                    .disabled(unwatchedCount == 0)
                }

                if request.seasons.count > 1 {
                    scopeChipButton(
                        title: "Toàn bộ Series",
                        subtitle: "\(request.seasons.count) mùa · \(totalSeriesEpisodes) tập",
                        modeValue: "series"
                    )
                }
            }
            .focusSection()

            if scopeMode == "unwatched" {
                Text(
                    unwatchedRange.isEmpty
                        ? "Season \(selectedSeasonNum) đã xem hết, hãy chọn mùa khác."
                        : "Season \(selectedSeasonNum) · Tập \(unwatchedRange) (\(unwatchedEpisodes.count) tập chưa xem hoặc đang xem dở)"
                )
                .font(.system(size: 19, weight: .medium))
                .foregroundColor(PFTheme.textMuted)
                .fixedSize(horizontal: false, vertical: true)
            }

            // Range input + quick presets
            if scopeMode == "range" {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 16) {
                        TextField("VD: 1-1, 1-5, 1,3,5", text: $episodeRange)
                            .font(.system(size: 23, weight: .semibold))
                            .foregroundColor(PFTheme.textPrimary)
                            .frame(maxWidth: 420)

                        HStack(spacing: 12) {
                            presetRangeChip(label: "⚡ Thử Tập 1", value: "1-1")
                            presetRangeChip(label: "Tập 1-5", value: "1-5")
                            presetRangeChip(label: "Tập 1-10", value: "1-10")
                        }
                    }
                    .focusSection()
                }
            }
        }
        .padding(24)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(PFTheme.bgElevated)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(PFTheme.border, lineWidth: 1.2)
        )
    }

    private func scopeChipButton(title: String, subtitle: String, modeValue: String) -> some View {
        let selected = scopeMode == modeValue
        return Button {
            scopeMode = modeValue
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 22, weight: .bold))
                Text(subtitle)
                    .font(.system(size: 17, weight: .medium))
                    .opacity(0.8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(
            CinemaGlassButtonStyle(
                tint: selected ? accentColor : PFTheme.textPrimary,
                isSelected: selected,
                activeFill: accentColor.opacity(0.30),
                cornerRadius: 14,
                horizontalPadding: 22,
                verticalPadding: 16
            )
        )
    }

    private func presetRangeChip(label: String, value: String) -> some View {
        let isMatch = episodeRange.trimmingCharacters(in: .whitespacesAndNewlines) == value
        return Button {
            scopeMode = "range"
            episodeRange = value
        } label: {
            Text(label)
        }
        .buttonStyle(
            CinemaChipButtonStyle(
                isSelected: isMatch,
                activeColor: PFTheme.gold,
                activeTextColor: .black
            )
        )
    }

    // MARK: - Options Toggles

    private var optionsCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("TUỲ CHỌN XỬ LÝ")
                .font(.system(size: 18, weight: .heavy))
                .foregroundColor(PFTheme.textMuted)
                .tracking(0.8)

            VStack(spacing: 12) {
                if isDownloadMode {
                    Toggle(isOn: $includeViSub) {
                        toggleLabel(
                            title: "Tải kèm phụ đề Việt (.vi.srt)",
                            subtitle: "Lưu file phụ đề bên cạnh video trên Funky_NAS"
                        )
                    }
                    .toggleStyle(JobCinemaToggleStyle(accent: PFTheme.nas))

                    Toggle(isOn: $autoVoiceover) {
                        toggleLabel(
                            title: "Tự động tạo Thuyết minh Việt (Ser7 GPU) sau khi tải",
                            subtitle: "Chạy chuỗi Tải NAS → OmniVoice v7 → Mux MKV → Quét Plex"
                        )
                    }
                    .toggleStyle(JobCinemaToggleStyle(accent: PFTheme.dub))
                }

                if needsSer7 {
                    Toggle(isOn: $hideOriginal) {
                        toggleLabel(
                            title: "Ẩn bản gốc trên Plex sau khi gộp",
                            subtitle: "Giữ nguyên 100% file gốc trên ổ cứng, chỉ ẩn bản trùng lặp trên Plex"
                        )
                    }
                    .toggleStyle(JobCinemaToggleStyle(accent: PFTheme.dub))

                    Toggle(isOn: $forceRedo) {
                        toggleLabel(
                            title: "Làm lại tập đã thuyết minh (--force)",
                            subtitle: "Ghi đè bản thuyết minh cũ nếu muốn tạo lại giọng mới"
                        )
                    }
                    .toggleStyle(JobCinemaToggleStyle(accent: PFTheme.dub))
                }
            }
            .focusSection()
        }
        .padding(24)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(PFTheme.bgElevated)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(PFTheme.border, lineWidth: 1.2)
        )
    }

    private func toggleLabel(title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 22, weight: .bold))
            Text(subtitle)
                .font(.system(size: 18, weight: .regular))
                .opacity(0.75)
        }
    }

    // MARK: - Footer Buttons

    private var footerBar: some View {
        HStack(spacing: 20) {
            Button {
                onDismiss()
            } label: {
                Text("Huỷ")
                    .frame(minWidth: 120)
            }
            .buttonStyle(CinemaGlassButtonStyle(tint: PFTheme.textPrimary))

            Spacer()

            Button {
                Task { await submitJob() }
            } label: {
                HStack(spacing: 12) {
                    if submitting {
                        ProgressView()
                            .scaleEffect(0.85)
                        Text("Đang gửi tác vụ...")
                    } else if isCombo {
                        Image(systemName: "sparkles")
                        Text("Bắt đầu Tải NAS & Thuyết minh")
                    } else if isDownloadMode {
                        Image(systemName: "arrow.down.circle.fill")
                        Text("Bắt đầu tải về NAS")
                    } else {
                        Image(systemName: "mic.fill")
                        Text("Bắt đầu Tạo Thuyết minh (Ser7)")
                    }
                }
            }
            .buttonStyle(CinemaPrimaryButtonStyle())
            .focused($focusedField, equals: .enqueueButton)
            .disabled(submitting || nasUnavailable)
            .opacity(submitting || nasUnavailable ? 0.45 : 1.0)
        }
        .focusSection()
    }

    // MARK: - Networking

    private func loadPreflight() async {
        loadingPreflight = true
        // Brief debounce when typing episode range
        if isShow && lockedEpisode == nil && scopeMode == "range" {
            try? await Task.sleep(nanoseconds: 220_000_000)
            if Task.isCancelled { return }
        }
        let sNum: Int? = (isShow && lockedEpisode == nil && scopeMode != "series") ? selectedSeasonNum : nil
        let trimmedRange = episodeRange.trimmingCharacters(in: .whitespacesAndNewlines)
        var eRange: String? = (isShow && lockedEpisode == nil && scopeMode == "range" && !trimmedRange.isEmpty) ? trimmedRange : nil
        if isShow && lockedEpisode == nil && scopeMode == "unwatched" && !unwatchedRange.isEmpty {
            eRange = unwatchedRange
        }

        do {
            let pf = try await APIClient.shared.fetchJobPreflight(
                serverId: request.source.serverId,
                ratingKey: targetRatingKey,
                mediaType: targetMediaType,
                seasonNum: sNum,
                episodeRange: eRange
            )
            if !Task.isCancelled {
                preflight = pf
            }
        } catch {
            if !Task.isCancelled {
                preflight = nil
            }
        }
        if !Task.isCancelled {
            loadingPreflight = false
        }
    }

    private func submitJob() async {
        guard !submitting, !nasUnavailable else { return }
        errorMessage = nil

        let trimmedRange = episodeRange.trimmingCharacters(in: .whitespacesAndNewlines)
        if isShow && lockedEpisode == nil && scopeMode == "range" && trimmedRange.isEmpty {
            errorMessage = "Vui lòng nhập số tập hoặc khoảng tập (ví dụ: 1-1 hoặc 1-5)"
            return
        }
        if isShow && lockedEpisode == nil && scopeMode == "unwatched" && unwatchedRange.isEmpty {
            errorMessage = "Season \(selectedSeasonNum) đã xem hết, không còn tập chưa xem"
            return
        }

        submitting = true
        defer { submitting = false }

        let resolvedScope: String = lockedEpisode != nil
            ? "episode"
            : (isShow ? (scopeMode == "unwatched" ? "range" : scopeMode) : "movie")

        var payload: [String: Any] = [
            "server_id": request.source.serverId,
            "rating_key": targetRatingKey,
            "media_type": targetMediaType,
            "scope": resolvedScope,
            "title": request.item.title,
            "year": request.item.year,
            "poster": !request.item.poster.isEmpty ? request.item.poster : request.item.backdrop
        ]

        if let ep = lockedEpisode {
            payload["season_num"] = ep.seasonNum
            payload["episode_range"] = "\(ep.episodeNum)-\(ep.episodeNum)"
            payload["episode_rating_key"] = ep.ratingKey
        } else if isShow {
            if scopeMode == "season" {
                payload["season_num"] = selectedSeasonNum
            } else if scopeMode == "range" {
                payload["season_num"] = selectedSeasonNum
                payload["episode_range"] = trimmedRange
            } else if scopeMode == "unwatched" {
                payload["season_num"] = selectedSeasonNum
                payload["episode_range"] = unwatchedRange
            }
        }

        do {
            let res: SimpleOKResponse
            if isDownloadMode {
                payload["include_vi_sub"] = includeViSub
                payload["include_subs"] = includeViSub
                payload["auto_voiceover"] = autoVoiceover
                payload["auto_dub_after"] = autoVoiceover
                payload["hide_original_on_plex"] = hideOriginal
                payload["force"] = forceRedo
                res = try await APIClient.shared.enqueueDownloadJob(payload)
            } else {
                payload["hide_original_on_plex"] = hideOriginal
                payload["force"] = forceRedo
                res = try await APIClient.shared.enqueueVoiceoverJob(payload)
            }

            if let err = res.error, !err.isEmpty {
                errorMessage = err
                return
            }

            await appState.refreshJobs(refreshCaps: false)
            let kindLabel = isCombo
                ? "Đã xếp lịch Tải NAS & Thuyết minh"
                : (isDownloadMode ? "Đã xếp lịch Tải về NAS" : "Đã xếp lịch Thuyết minh Ser7")
            appState.showToast(
                "\(kindLabel): “\(request.item.title)”",
                actionLabel: "Xem tiến độ",
                openTasks: true
            )
            onDismiss()
        } catch {
            errorMessage = "Không khởi chạy được tác vụ: \(error.localizedDescription)"
        }
    }
}

// MARK: - tvOS-Native Cinema Toggle Style (Avoids Unavailable SwitchToggleStyle on tvOS)

private struct JobCinemaToggleStyle: ToggleStyle {
    var accent: Color = PFTheme.dub

    func makeBody(configuration: Configuration) -> some View {
        JobCinemaToggleBody(configuration: configuration, accent: accent)
    }
}

private struct JobCinemaToggleBody: View {
    @Environment(\.isFocused) private var isFocused
    let configuration: ToggleStyle.Configuration
    let accent: Color

    var body: some View {
        Button {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.8)) {
                configuration.isOn.toggle()
            }
        } label: {
            HStack(spacing: 20) {
                configuration.label
                    .foregroundColor(isFocused ? .black : PFTheme.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)

                // Custom capsule switch visual
                ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                    Capsule(style: .continuous)
                        .fill(
                            configuration.isOn
                                ? accent
                                : (isFocused ? Color.black.opacity(0.22) : Color.white.opacity(0.16))
                        )
                        .frame(width: 72, height: 40)

                    Circle()
                        .fill(Color.white)
                        .frame(width: 32, height: 32)
                        .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
                        .padding(4)
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 16)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(isFocused ? Color.white : PFTheme.bgControl)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        isFocused ? Color.white : (configuration.isOn ? accent.opacity(0.45) : PFTheme.border),
                        lineWidth: isFocused ? 3 : 1.2
                    )
            )
            .scaleEffect(isFocused ? 1.02 : 1.0)
            .shadow(color: isFocused ? accent.opacity(0.35) : .clear, radius: 14, y: 6)
            .animation(.spring(response: 0.22, dampingFraction: 0.8), value: isFocused)
        }
        .buttonStyle(.plain)
    }
}
