import SwiftUI

private struct LangPreset: Identifiable, Hashable {
    let id: String
    let label: String
}

struct SettingsView: View {
    @EnvironmentObject var appState: AppState

    private static let displayModeKey = PFPrefsKey.displayMode
    private static let seekBackwardOptions = [5, 10, 15, 30, 60]
    private static let seekForwardOptions = [5, 10, 15, 30, 60, 90]

    private static let subLangPresets: [LangPreset] = [
        LangPreset(id: "vi,en", label: "Việt → Anh"),
        LangPreset(id: "vi", label: "Chỉ Tiếng Việt"),
        LangPreset(id: "en,vi", label: "Anh → Việt")
    ]

    private static let audioLangPresets: [LangPreset] = [
        LangPreset(id: "vi,en,ko,zh,ja", label: "Việt → Gốc"),
        LangPreset(id: "ko,zh,ja,en,vi", label: "Tiếng gốc ưu tiên"),
        LangPreset(id: "en,vi", label: "Tiếng Anh")
    ]

    @State private var seekBackwardSec: Int = 10
    @State private var seekForwardSec: Int = 30
    @State private var playerEngine: PlaybackEngineChoice = .appleNative
    @State private var displayMode: PlaybackDisplayMode = .lock60Hz
    @State private var videoQuality: VideoQualityProfile = .infuseSmooth
    @State private var autoPlayNext: Bool = true
    @State private var includeAdult: Bool = false
    @State private var preferredSubLang: String = "vi,en"
    @State private var preferredAudioLang: String = "vi,en,ko,zh,ja"

    @State private var dismissedCount: Int = 0
    @State private var clearingDismissed: Bool = false

    @State private var loadingSettings: Bool = false
    @State private var savingSettings: Bool = false
    @State private var connectingCandidateURL: String? = nil

    @State private var pinInfo: PlexPinResponse? = nil
    @State private var creatingPin: Bool = false
    @FocusState private var syncHeaderFocused: Bool

    private var candidateURLs: [String] {
        APIClient.shared.defaultCandidateURLs()
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 32) {
                headerBar

                HStack(alignment: .top, spacing: 36) {
                    // Left Column
                    VStack(spacing: 28) {
                        playerPreferencesCard
                        serverConnectionCard
                    }
                    .frame(maxWidth: .infinity, alignment: .top)

                    // Right Column
                    VStack(spacing: 28) {
                        nasAndGpuCard
                        plexServersCard
                        plexAccountCard
                    }
                    .frame(maxWidth: .infinity, alignment: .top)
                }
            }
            .padding(.horizontal, 56)
            .padding(.top, 48)
            .padding(.bottom, 80)
        }
        .background(PFTheme.bg.ignoresSafeArea())
        .onAppear {
            loadLocalDisplayMode()
            if let existing = appState.appSettings {
                applySettings(existing)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                syncHeaderFocused = true
            }
        }
        .onChange(of: appState.contentFocusToken) { _, _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                syncHeaderFocused = true
            }
        }
        .task(id: appState.activeServerURL) {
            await loadAllSettingsData()
        }
        .task(id: pinInfo?.id) {
            await pollPlexPinIfActive()
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(alignment: .center, spacing: 18) {
            HStack(spacing: 14) {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 32, weight: .bold))
                    .foregroundColor(PFTheme.accent)
                Text("Cài đặt")
                    .font(.system(size: 36, weight: .heavy))
                    .foregroundColor(PFTheme.textPrimary)
            }

            Spacer()

            let isSyncing = appState.status?.sync.syncing == true

            HStack(spacing: 16) {
                Button {
                    Task { await appState.triggerLibrarySync() }
                } label: {
                    HStack(spacing: 10) {
                        if isSyncing {
                            ProgressView()
                                .tint(PFTheme.primaryInk)
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath")
                        }
                        Text(isSyncing ? "Đang đồng bộ..." : "Đồng bộ thư viện")
                    }
                }
                .buttonStyle(CinemaPrimaryButtonStyle(cornerRadius: 14, horizontalPadding: 28, verticalPadding: 15))
                .focused($syncHeaderFocused)
                .disabled(isSyncing)

                Button {
                    appState.showServerSetup = true
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "appletv.fill")
                        Text("Đổi Server")
                    }
                }
                .buttonStyle(CinemaGlassButtonStyle(cornerRadius: 14, horizontalPadding: 24, verticalPadding: 15))
            }
        }
        .focusSection()
    }

    // MARK: - Left Column: Card 1 — Trình phát & Đề xuất

    private var playerPreferencesCard: some View {
        bentoCard(icon: "slider.horizontal.3", iconColor: PFTheme.nas, title: "Trình phát & Đề xuất") {
            if loadingSettings && appState.appSettings == nil {
                HStack(spacing: 12) {
                    ProgressView()
                        .tint(PFTheme.accent)
                    Text("Đang tải cài đặt...")
                        .font(.system(size: 22))
                        .foregroundColor(PFTheme.textMuted)
                }
                .padding(.vertical, 16)
            } else {
                VStack(alignment: .leading, spacing: 24) {
                    // Bước Tua Lùi
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Text("Bước Tua Lùi:")
                                .font(.system(size: 22, weight: .semibold))
                                .foregroundColor(PFTheme.textSecondary)
                            Text("-\(seekBackwardSec)s")
                                .font(.system(size: 22, weight: .heavy))
                                .foregroundColor(PFTheme.textPrimary)
                        }

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 12) {
                                ForEach(Self.seekBackwardOptions, id: \.self) { sec in
                                    Button {
                                        seekBackwardSec = sec
                                    } label: {
                                        Text("-\(sec)s")
                                    }
                                    .buttonStyle(
                                        CinemaChipButtonStyle(
                                            isSelected: seekBackwardSec == sec,
                                            activeColor: PFTheme.accent,
                                            activeTextColor: .white
                                        )
                                    )
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 10)
                        }
                        .scrollClipDisabled()
                    }
                    .focusSection()

                    // Bước Tua Tới
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Text("Bước Tua Tới:")
                                .font(.system(size: 22, weight: .semibold))
                                .foregroundColor(PFTheme.textSecondary)
                            Text("+\(seekForwardSec)s")
                                .font(.system(size: 22, weight: .heavy))
                                .foregroundColor(PFTheme.green)
                        }

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 12) {
                                ForEach(Self.seekForwardOptions, id: \.self) { sec in
                                    Button {
                                        seekForwardSec = sec
                                    } label: {
                                        Text("+\(sec)s")
                                    }
                                    .buttonStyle(
                                        CinemaChipButtonStyle(
                                            isSelected: seekForwardSec == sec,
                                            activeColor: PFTheme.greenSolid,
                                            activeTextColor: .white
                                        )
                                    )
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 10)
                        }
                        .scrollClipDisabled()
                    }
                    .focusSection()

                    // Động cơ phát mặc định (Tự động khớp tiếng chuẩn Infuse)
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Động cơ phát mặc định")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundColor(PFTheme.textSecondary)

                        HStack(spacing: 12) {
                            ForEach(PlaybackEngineChoice.allCases) { choice in
                                Button {
                                    playerEngine = choice
                                    UserDefaults.standard.set(choice.rawValue, forKey: PFPrefsKey.playerEngine)
                                } label: {
                                    Text(choice.shortLabel)
                                }
                                .buttonStyle(
                                    CinemaChipButtonStyle(
                                        isSelected: playerEngine == choice,
                                        activeColor: choice == .appleNative ? PFTheme.greenSolid : PFTheme.nas,
                                        activeTextColor: choice == .appleNative ? .white : .black
                                    )
                                )
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)

                        Text(playerEngine.title)
                            .font(.system(size: 18))
                            .foregroundColor(PFTheme.textMuted)
                    }
                    .focusSection()

                    // Chế độ màn hình Apple TV mặc định
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Chế độ màn hình Apple TV mặc định")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundColor(PFTheme.textSecondary)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 12) {
                                ForEach(PlaybackDisplayMode.allCases) { mode in
                                    Button {
                                        displayMode = mode
                                        UserDefaults.standard.set(mode.rawValue, forKey: Self.displayModeKey)
                                    } label: {
                                        Text(mode.shortLabel)
                                    }
                                    .buttonStyle(
                                        CinemaChipButtonStyle(
                                            isSelected: displayMode == mode,
                                            activeColor: mode == .smooth60fps ? PFTheme.dub : PFTheme.nas,
                                            activeTextColor: mode == .smooth60fps ? .white : .black
                                        )
                                    )
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 10)
                        }
                        .scrollClipDisabled()

                        Text(displayMode.title)
                            .font(.system(size: 18))
                            .foregroundColor(PFTheme.textMuted)
                    }
                    .focusSection()

                    // Chất lượng hình ảnh & Upscale 4K GPU
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Chất lượng hình ảnh & Upscale 4K GPU")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundColor(PFTheme.textSecondary)

                        HStack(spacing: 12) {
                            ForEach(VideoQualityProfile.allCases) { profile in
                                Button {
                                    videoQuality = profile
                                    UserDefaults.standard.set(profile.rawValue, forKey: PFPrefsKey.videoQuality)
                                } label: {
                                    Text(profile.shortLabel)
                                }
                                .buttonStyle(
                                    CinemaChipButtonStyle(
                                        isSelected: videoQuality == profile,
                                        activeColor: profile == .infuseSmooth ? PFTheme.gold : (profile == .cinema4K ? PFTheme.nas : PFTheme.accent),
                                        activeTextColor: profile == .standard ? .white : .black
                                    )
                                )
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)

                        Text(videoQuality.title)
                            .font(.system(size: 18))
                            .foregroundColor(PFTheme.textMuted)
                    }
                    .focusSection()

                    // Toggles
                    VStack(spacing: 14) {
                        Toggle(isOn: $autoPlayNext) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Tự phát tập tiếp theo")
                                    .font(.system(size: 22, weight: .bold))
                                Text("Đếm ngược 10 giây khi hết tập")
                                    .font(.system(size: 18))
                                    .opacity(0.75)
                            }
                        }
                        .toggleStyle(CinemaToggleStyle(accent: PFTheme.accent))

                        Toggle(isOn: $includeAdult) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Hiển thị mục Adult / Private")
                                    .font(.system(size: 22, weight: .bold))
                                Text("Mặc định ẩn khỏi màn hình chính")
                                    .font(.system(size: 18))
                                    .opacity(0.75)
                            }
                        }
                        .toggleStyle(CinemaToggleStyle(accent: PFTheme.accent))
                    }
                    .focusSection()

                    // Phụ đề ưu tiên
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Phụ đề ưu tiên")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundColor(PFTheme.textSecondary)

                        let activeSub = matchSubPreset(preferredSubLang)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 12) {
                                ForEach(Self.subLangPresets) { opt in
                                    Button {
                                        preferredSubLang = opt.id
                                    } label: {
                                        Text(opt.label)
                                    }
                                    .buttonStyle(
                                        CinemaChipButtonStyle(
                                            isSelected: activeSub == opt.id,
                                            activeColor: PFTheme.accent,
                                            activeTextColor: .white
                                        )
                                    )
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 10)
                        }
                        .scrollClipDisabled()
                    }
                    .focusSection()

                    // Âm thanh ưu tiên
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Âm thanh ưu tiên")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundColor(PFTheme.textSecondary)

                        let activeAudio = matchAudioPreset(preferredAudioLang)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 12) {
                                ForEach(Self.audioLangPresets) { opt in
                                    Button {
                                        preferredAudioLang = opt.id
                                    } label: {
                                        Text(opt.label)
                                    }
                                    .buttonStyle(
                                        CinemaChipButtonStyle(
                                            isSelected: activeAudio == opt.id,
                                            activeColor: PFTheme.accent,
                                            activeTextColor: .white
                                        )
                                    )
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 10)
                        }
                        .scrollClipDisabled()
                    }
                    .focusSection()

                    // Save Button + Restore Dismissed Recommendations
                    HStack(spacing: 16) {
                        Button {
                            Task { await saveSettings() }
                        } label: {
                            HStack(spacing: 10) {
                                if savingSettings {
                                    ProgressView()
                                        .tint(.white)
                                } else {
                                    Image(systemName: "checkmark.circle.fill")
                                }
                                Text(savingSettings ? "Đang lưu..." : "Lưu cài đặt")
                            }
                        }
                        .buttonStyle(CinemaPrimaryButtonStyle(cornerRadius: 14, horizontalPadding: 32, verticalPadding: 16))
                        .disabled(savingSettings)

                        if dismissedCount > 0 {
                            Button {
                                Task { await restoreDismissedRecommendations() }
                            } label: {
                                HStack(spacing: 9) {
                                    if clearingDismissed {
                                        ProgressView()
                                            .tint(PFTheme.textPrimary)
                                    } else {
                                        Image(systemName: "arrow.uturn.backward.circle.fill")
                                            .foregroundColor(PFTheme.amber)
                                    }
                                    Text("Khôi phục \(dismissedCount) phim đã ẩn")
                                }
                            }
                            .buttonStyle(CinemaGlassButtonStyle(cornerRadius: 14, horizontalPadding: 22, verticalPadding: 16))
                            .disabled(clearingDismissed)
                        }
                    }
                    .focusSection()
                }
            }
        }
    }

    // MARK: - Left Column: Card 2 — Kết nối Máy chủ PlexFlix

    private var serverConnectionCard: some View {
        bentoCard(icon: "network", iconColor: PFTheme.green, title: "Kết nối Máy chủ PlexFlix") {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 12) {
                    Circle()
                        .fill(appState.serverReady ? PFTheme.green : PFTheme.amber)
                        .frame(width: 12, height: 12)
                    Text("Đang kết nối:")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundColor(PFTheme.textMuted)
                    Text(appState.activeServerURL)
                        .font(.system(size: 21, weight: .bold, design: .monospaced))
                        .foregroundColor(PFTheme.textPrimary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(PFTheme.bgInput)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(PFTheme.border, lineWidth: 1)
                )

                if !candidateURLs.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Máy chủ nhanh")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundColor(PFTheme.textMuted)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 12) {
                                ForEach(candidateURLs, id: \.self) { url in
                                    let isCurrent = url == appState.activeServerURL
                                    let isConnecting = connectingCandidateURL == url
                                    Button {
                                        Task { await switchToServer(url) }
                                    } label: {
                                        HStack(spacing: 8) {
                                            if isConnecting {
                                                ProgressView()
                                                    .tint(.white)
                                            } else if isCurrent {
                                                Image(systemName: "checkmark.circle.fill")
                                            }
                                            Text(url.replacingOccurrences(of: "http://", with: "").replacingOccurrences(of: "https://", with: ""))
                                        }
                                    }
                                    .buttonStyle(
                                        CinemaChipButtonStyle(
                                            isSelected: isCurrent,
                                            activeColor: PFTheme.greenSolid,
                                            activeTextColor: .white
                                        )
                                    )
                                    .disabled(connectingCandidateURL != nil)
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 10)
                        }
                        .scrollClipDisabled()
                    }
                    .focusSection()
                }

                Button {
                    appState.showServerSetup = true
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "pencil.and.outline")
                        Text("Nhập / Đổi địa chỉ Server")
                    }
                }
                .buttonStyle(CinemaGlassButtonStyle(cornerRadius: 14, horizontalPadding: 24, verticalPadding: 14))
            }
        }
    }

    // MARK: - Right Column: Card 3 — NAS & Ser7 GPU

    private var nasAndGpuCard: some View {
        let nas = appState.capabilities?.nas
        let ser7 = appState.capabilities?.ser7
        let ser7Status = ser7?.status ?? "offline"

        return bentoCard(icon: "cpu.fill", iconColor: PFTheme.dub, title: "NAS & Ser7 GPU") {
            VStack(alignment: .leading, spacing: 20) {
                // Funky_NAS Capacity Block
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        HStack(spacing: 10) {
                            Image(systemName: "externaldrive.fill")
                                .font(.system(size: 21, weight: .bold))
                                .foregroundColor(PFTheme.nas)
                            Text("Funky_NAS")
                                .font(.system(size: 23, weight: .bold))
                                .foregroundColor(PFTheme.textPrimary)
                        }

                        Spacer()

                        statusPill(
                            text: nas?.available == true ? "\(Int((nas?.freeGb ?? 0).rounded()).formatted()) GB trống" : "Chưa kết nối",
                            color: nas?.available == true ? PFTheme.green : PFTheme.textMuted
                        )
                    }

                    if let nas, nas.available {
                        let barColor: Color = nas.usedPct > 92 ? PFTheme.danger : (nas.usedPct > 82 ? PFTheme.amber : PFTheme.nas)
                        SettingsCapacityBar(fraction: nas.usedPct / 100.0, tint: barColor)

                        HStack {
                            Text("Đã dùng \(Int(nas.usedPct.rounded()))%")
                            Spacer()
                            Text("Tổng \(Int(nas.totalGb.rounded()).formatted()) GB")
                        }
                        .font(.system(size: 18, weight: .medium))
                        .foregroundColor(PFTheme.textMuted)
                    } else {
                        Text("Ổ cứng lưu phim cục bộ chưa khả dụng.")
                            .font(.system(size: 19))
                            .foregroundColor(PFTheme.textMuted)
                    }
                }
                .padding(18)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color.white.opacity(0.04))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(PFTheme.border, lineWidth: 1)
                )

                // Ser7 2x RTX 5060 Ti Block
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        HStack(spacing: 10) {
                            Image(systemName: "memorychip.fill")
                                .font(.system(size: 21, weight: .bold))
                                .foregroundColor(PFTheme.dub)
                            Text("Ser7 2× RTX 5060 Ti")
                                .font(.system(size: 23, weight: .bold))
                                .foregroundColor(PFTheme.textPrimary)
                        }

                        Spacer()

                        let pillColor: Color = ser7Status == "ready"
                            ? PFTheme.green
                            : (ser7Status == "busy" ? PFTheme.amber : PFTheme.textMuted)
                        let pillText: String = ser7Status == "ready"
                            ? "Sẵn sàng"
                            : (ser7Status == "busy" ? "Đang bận" : "Đang tắt")
                        statusPill(text: pillText, color: pillColor)
                    }

                    if let gpus = ser7?.gpus, !gpus.isEmpty {
                        VStack(spacing: 12) {
                            ForEach(gpus) { gpu in
                                let usedMb = max(0, gpu.totalMb - gpu.freeMb)
                                let vramFrac = gpu.totalMb > 0 ? usedMb / gpu.totalMb : 0
                                let shortName = gpu.name.replacingOccurrences(of: "NVIDIA GeForce ", with: "")

                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Text("GPU \(gpu.index) · \(shortName)")
                                            .font(.system(size: 19, weight: .bold))
                                            .foregroundColor(PFTheme.textSecondary)
                                        Spacer()
                                        Text(String(format: "%.1f / %.0f GB trống · %.0f%%", gpu.freeMb / 1024.0, gpu.totalMb / 1024.0, gpu.utilPct))
                                            .font(.system(size: 18, weight: .medium, design: .monospaced))
                                            .foregroundColor(PFTheme.textMuted)
                                    }
                                    SettingsCapacityBar(fraction: vramFrac, tint: PFTheme.dub)
                                }
                            }
                        }
                    } else {
                        Text((ser7?.reason.isEmpty == false ? ser7?.reason : nil) ?? "Tự động chạy thuyết minh AI khi máy Ser7 bật.")
                            .font(.system(size: 19))
                            .foregroundColor(PFTheme.textMuted)
                    }
                }
                .padding(18)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color.white.opacity(0.04))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(PFTheme.border, lineWidth: 1)
                )

                Button {
                    appState.selectSection(.tasks)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "square.stack.3d.up.fill")
                            .foregroundColor(PFTheme.dub)
                        Text("Mở Trung tâm Tác vụ")
                    }
                }
                .buttonStyle(CinemaGlassButtonStyle(tint: PFTheme.textPrimary, cornerRadius: 14, horizontalPadding: 24, verticalPadding: 14))
            }
        }
    }

    // MARK: - Right Column: Card 4 — Server Plex

    private var plexServersCard: some View {
        let servers = appState.status?.servers ?? []

        return bentoCard(icon: "server.rack", iconColor: PFTheme.green, title: "Server Plex (\(servers.count))") {
            if servers.isEmpty {
                Text("Chưa có server Plex nào được đồng bộ.")
                    .font(.system(size: 20))
                    .foregroundColor(PFTheme.textMuted)
            } else {
                VStack(spacing: 12) {
                    ForEach(servers) { srv in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .center, spacing: 10) {
                                Text("\(srv.name) \(srv.owned ? "(Của bạn)" : "(Shared)")")
                                    .font(.system(size: 22, weight: .bold))
                                    .foregroundColor(PFTheme.textPrimary)
                                    .lineLimit(1)

                                Spacer()

                                statusPill(
                                    text: srv.online ? "Online" : "Offline",
                                    color: srv.online ? PFTheme.green : PFTheme.amber
                                )
                            }

                            Text("\(srv.itemCount.formatted()) phim · \(srv.sections.count) thư viện")
                                .font(.system(size: 19))
                                .foregroundColor(PFTheme.textMuted)
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 14)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(Color.white.opacity(0.04))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(PFTheme.border, lineWidth: 1)
                        )
                    }
                }
            }
        }
    }

    // MARK: - Right Column: Card 5 — Tài khoản Plex

    private var plexAccountCard: some View {
        let connected = appState.appSettings?.plexConnected ?? appState.status?.connected ?? false
        let masked = appState.appSettings?.plexTokenMasked ?? ""

        return bentoCard(icon: "key.fill", iconColor: PFTheme.plex, title: "Tài khoản Plex") {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 12) {
                    Image(systemName: connected ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundColor(connected ? PFTheme.green : PFTheme.amber)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(connected ? "Đã kết nối tài khoản Plex" : "Chưa kết nối tài khoản Plex")
                            .font(.system(size: 22, weight: .bold))
                            .foregroundColor(connected ? PFTheme.green : PFTheme.amber)

                        if connected && !masked.isEmpty {
                            Text("Token: \(masked)")
                                .font(.system(size: 18, design: .monospaced))
                                .foregroundColor(PFTheme.textMuted)
                        }
                    }
                }

                Button {
                    Task { await startPlexPinFlow() }
                } label: {
                    HStack(spacing: 10) {
                        if creatingPin {
                            ProgressView()
                                .tint(.white)
                        } else {
                            Image(systemName: "link")
                        }
                        Text("Liên kết tài khoản Plex qua plex.tv/link")
                    }
                }
                .buttonStyle(CinemaPrimaryButtonStyle(cornerRadius: 14, horizontalPadding: 26, verticalPadding: 15))
                .disabled(creatingPin)

                if let pin = pinInfo {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Trên điện thoại hoặc máy tính, truy cập plex.tv/link và nhập mã:")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundColor(PFTheme.textSecondary)

                        HStack(alignment: .center, spacing: 24) {
                            Text(pin.code.uppercased())
                                .font(.system(size: 62, weight: .black, design: .monospaced))
                                .tracking(12)
                                .foregroundColor(PFTheme.gold)
                                .padding(.horizontal, 26)
                                .padding(.vertical, 12)
                                .background(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .fill(Color.black.opacity(0.45))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .strokeBorder(PFTheme.plex.opacity(0.7), lineWidth: 2)
                                )

                            Spacer()

                            Button {
                                pinInfo = nil
                            } label: {
                                Text("Huỷ")
                            }
                            .buttonStyle(CinemaGlassButtonStyle(tint: PFTheme.textSecondary, cornerRadius: 12, horizontalPadding: 20, verticalPadding: 12))
                        }

                        HStack(spacing: 10) {
                            ProgressView()
                                .tint(PFTheme.plex)
                            Text("Đang tự động kiểm tra xác nhận từ Plex mỗi 3 giây...")
                                .font(.system(size: 18))
                                .foregroundColor(PFTheme.textMuted)
                        }
                    }
                    .padding(22)
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(PFTheme.plex.opacity(0.14))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(PFTheme.plex.opacity(0.45), lineWidth: 1.5)
                    )
                }
            }
        }
    }

    // MARK: - Reusable Bento Helpers

    private func bentoCard<Content: View>(
        icon: String,
        iconColor: Color,
        title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 24, weight: .bold))
                    .foregroundColor(iconColor)
                Text(title)
                    .font(.system(size: 28, weight: .heavy))
                    .foregroundColor(PFTheme.textPrimary)
            }

            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 28)
        .padding(.vertical, 26)
        .background {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(PFTheme.bgElevated.opacity(0.86))
                )
        }
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(PFTheme.border, lineWidth: 1.2)
        )
    }

    private func statusPill(text: String, color: Color) -> some View {
        HStack(spacing: 7) {
            Circle()
                .fill(color)
                .frame(width: 9, height: 9)
            Text(text)
                .font(.system(size: 18, weight: .bold))
                .foregroundColor(color)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(
            Capsule(style: .continuous)
                .fill(color.opacity(0.16))
        )
    }

    // MARK: - Settings Data & Actions

    private func loadLocalDisplayMode() {
        if let rawEngine = UserDefaults.standard.string(forKey: PFPrefsKey.playerEngine),
           let parsedEngine = PlaybackEngineChoice(rawValue: rawEngine) {
            playerEngine = parsedEngine
        }
        if let raw = UserDefaults.standard.string(forKey: Self.displayModeKey),
           let parsed = PlaybackDisplayMode(rawValue: raw) {
            displayMode = parsed
        }
        if let rawQ = UserDefaults.standard.string(forKey: PFPrefsKey.videoQuality),
           let parsedQ = VideoQualityProfile(rawValue: rawQ) {
            videoQuality = parsedQ
        }
    }

    private func applySettings(_ s: AppSettings) {
        seekBackwardSec = s.seekBackwardSec > 0 ? s.seekBackwardSec : 10
        seekForwardSec = s.seekForwardSec > 0 ? s.seekForwardSec : 30
        autoPlayNext = s.autoPlayNext
        includeAdult = s.includeAdult
        preferredSubLang = matchSubPreset(s.preferredSubLang)
        preferredAudioLang = matchAudioPreset(s.preferredAudioLang)
    }

    private func loadAllSettingsData() async {
        guard appState.serverReady else { return }
        loadingSettings = true
        async let s: Void = appState.refreshSettings()
        async let st: Void = appState.refreshStatus()
        async let cap: Void = appState.refreshCapabilities(force: true)
        async let disCount: Int = fetchDismissedCountSilently()
        let (_, _, _, count) = await (s, st, cap, disCount)
        if let loaded = appState.appSettings {
            applySettings(loaded)
        }
        dismissedCount = count
        loadingSettings = false
    }

    private func fetchDismissedCountSilently() async -> Int {
        (try? await APIClient.shared.fetchDismissedRecommendations().count) ?? dismissedCount
    }

    private func restoreDismissedRecommendations() async {
        clearingDismissed = true
        defer { clearingDismissed = false }
        do {
            let res = try await APIClient.shared.clearDismissedRecommendations()
            dismissedCount = 0
            appState.invalidateFeeds()
            appState.showToast("Đã khôi phục \(res.cleared) phim đã ẩn khỏi Dành cho bạn")
        } catch {
            appState.showToast("Không khôi phục được: \(error.localizedDescription)")
        }
    }

    private func saveSettings() async {
        savingSettings = true
        defer { savingSettings = false }

        // Persist local Apple TV preferences using shared PFPrefsKey constants
        UserDefaults.standard.set(playerEngine.rawValue, forKey: PFPrefsKey.playerEngine)
        UserDefaults.standard.set(displayMode.rawValue, forKey: PFPrefsKey.displayMode)
        UserDefaults.standard.set(videoQuality.rawValue, forKey: PFPrefsKey.videoQuality)
        UserDefaults.standard.set(seekBackwardSec, forKey: PFPrefsKey.seekBackSec)
        UserDefaults.standard.set(seekForwardSec, forKey: PFPrefsKey.seekFwdSec)
        UserDefaults.standard.set(preferredSubLang, forKey: PFPrefsKey.preferredSubLang)
        UserDefaults.standard.set(preferredAudioLang, forKey: PFPrefsKey.preferredAudioLang)
        UserDefaults.standard.set(autoPlayNext, forKey: PFPrefsKey.autoPlayNext)

        let payload: [String: Any] = [
            "include_adult": includeAdult,
            "preferred_audio_lang": preferredAudioLang,
            "preferred_sub_lang": preferredSubLang,
            "auto_play_next": autoPlayNext,
            "skip_intro_auto": appState.appSettings?.skipIntroAuto ?? false,
            "direct_play_only": appState.appSettings?.directPlayOnly ?? true,
            "seek_backward_sec": seekBackwardSec,
            "seek_forward_sec": seekForwardSec
        ]

        do {
            _ = try await APIClient.shared.updateSettings(payload)
            await appState.refreshSettings()
            if let fresh = appState.appSettings {
                applySettings(fresh)
            }
            appState.invalidateFeeds()
            appState.showToast("Đã lưu cài đặt!")
        } catch {
            appState.showToast("Không lưu được cài đặt: \(error.localizedDescription)")
        }
    }

    private func switchToServer(_ url: String) async {
        connectingCandidateURL = url
        defer { connectingCandidateURL = nil }
        let ok = await appState.connectToServer(url)
        if !ok {
            appState.showToast("Không thể kết nối tới \(url)")
        }
    }

    private func startPlexPinFlow() async {
        creatingPin = true
        defer { creatingPin = false }
        do {
            let pin = try await APIClient.shared.createPlexPin()
            pinInfo = pin
        } catch {
            appState.showToast("Không tạo được mã PIN Plex: \(error.localizedDescription)")
        }
    }

    private func pollPlexPinIfActive() async {
        guard let pin = pinInfo else { return }
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { break }
            do {
                let res = try await APIClient.shared.checkPlexPin(pinId: pin.id)
                if res.authenticated {
                    pinInfo = nil
                    appState.showToast("Đã liên kết tài khoản Plex! Đang đồng bộ thư viện...")
                    await appState.refreshSettings()
                    await appState.refreshStatus()
                    if let fresh = appState.appSettings {
                        applySettings(fresh)
                    }
                    break
                }
            } catch {
                // Keep polling silently on transient network glitches
            }
        }
    }

    private func matchSubPreset(_ raw: String) -> String {
        let norm = raw.lowercased().replacingOccurrences(of: " ", with: "")
        if norm == "vi" { return "vi" }
        if norm.hasPrefix("en") { return "en,vi" }
        return "vi,en"
    }

    private func matchAudioPreset(_ raw: String) -> String {
        let norm = raw.lowercased().replacingOccurrences(of: " ", with: "")
        if norm.hasPrefix("ko") || norm.hasPrefix("zh") || norm.hasPrefix("ja") {
            return "ko,zh,ja,en,vi"
        }
        if norm.hasPrefix("en") { return "en,vi" }
        return "vi,en,ko,zh,ja"
    }
}

private struct SettingsCapacityBar: View {
    let fraction: Double
    let tint: Color

    var body: some View {
        let clamped = min(1.0, max(0.02, fraction))
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(Color.white.opacity(0.10))
                Capsule(style: .continuous)
                    .fill(tint)
                    .frame(width: geo.size.width * clamped)
            }
        }
        .frame(height: 11)
    }
}
