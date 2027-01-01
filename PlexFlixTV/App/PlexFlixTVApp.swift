import SwiftUI

@main
struct PlexFlixTVApp: App {
    @StateObject private var appState = AppState()

    var body: some Scene {
        WindowGroup {
            RootContainerView()
                .environmentObject(appState)
                .preferredColorScheme(.dark)
        }
    }
}

private enum RootSheetItem: Identifiable {
    case serverSetup
    case mediaJob(JobSheetRequest)

    var id: String {
        switch self {
        case .serverSetup: return "serverSetup"
        case .mediaJob(let req): return "job:\(req.id.uuidString)"
        }
    }
}

struct RootContainerView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.scenePhase) private var scenePhase
    @Namespace private var rootFocusNamespace

    private var activeRootSheet: Binding<RootSheetItem?> {
        Binding(
            get: {
                if let job = appState.activeJobSheet {
                    return .mediaJob(job)
                }
                if appState.showServerSetup {
                    return .serverSetup
                }
                return nil
            },
            set: { newValue in
                if newValue == nil {
                    appState.activeJobSheet = nil
                    appState.showServerSetup = false
                }
            }
        )
    }

    var body: some View {
        ZStack(alignment: .leading) {
            PFTheme.bg.ignoresSafeArea()

            if appState.serverReady {
                // Non-overlapping HStack shell: SideRail strictly left, Main Content strictly right.
                // Default focus ALWAYS lands in Main Content (sidebar NEVER auto-opens on launch or back!).
                HStack(spacing: 0) {
                    SideRailView {
                        appState.requestContentFocus()
                    }
                    .zIndex(40)

                    ZStack(alignment: .topTrailing) {
                        activeContentView
                            .frame(maxWidth: .infinity, maxHeight: .infinity)

                        if showsFloatingAvailBar {
                            HStack(spacing: 0) {
                                Spacer(minLength: 0)
                                FloatingAvailBarView()
                            }
                            .padding(.top, 38)
                            .padding(.trailing, 52)
                            .focusSection()
                            .zIndex(20)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .focusSection()
                    .prefersDefaultFocus(true, in: rootFocusNamespace)
                }
                .ignoresSafeArea()
                .focusScope(rootFocusNamespace)
                .disabled(appState.selectedDetailItem != nil || appState.selectedPerson != nil || appState.loadingPlayback)
            } else if appState.discoveringServer {
                VStack(spacing: 28) {
                    brandLogoLarge
                    ProgressView()
                        .scaleEffect(1.6)
                        .tint(PFTheme.accent)
                    Text("Đang tìm máy chủ PlexFlix trong mạng LAN…")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundColor(PFTheme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            // Detail Overlay (Full-Screen Cinema Modal)
            if let detailItem = appState.selectedDetailItem {
                DetailView(initialItem: detailItem) {
                    appState.selectedDetailItem = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                        appState.requestContentFocus()
                    }
                }
                .ignoresSafeArea()
                .disabled(appState.selectedPerson != nil)
                .transition(.opacity)
                .zIndex(60)
            }

            // Actor / Director Profile & Filmography Overlay
            if let person = appState.selectedPerson {
                PersonModalView(
                    seedPerson: person,
                    onClose: {
                        appState.selectedPerson = nil
                    },
                    onSelectItem: { selected in
                        appState.selectedPerson = nil
                        appState.selectedDetailItem = selected
                    }
                )
                .ignoresSafeArea()
                .transition(.opacity)
                .zIndex(65)
            }

            // Loading Playback HUD
            if appState.loadingPlayback {
                ZStack {
                    Color.black.opacity(0.62).ignoresSafeArea()
                    VStack(spacing: 22) {
                        ProgressView()
                            .scaleEffect(1.6)
                            .tint(PFTheme.accent)
                        Text("Đang tải…")
                            .font(.system(size: 26, weight: .bold))
                            .foregroundColor(.white)
                    }
                    .padding(44)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                }
                .zIndex(75)
            }

            // Floating Toast Banner
            if let toast = appState.toast {
                VStack {
                    Spacer()
                    HStack(spacing: 20) {
                        Image(systemName: "sparkles")
                            .foregroundColor(PFTheme.gold)
                            .font(.system(size: 22, weight: .bold))
                        Text(toast.message)
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundColor(.white)
                            .lineLimit(2)
                        if let label = toast.actionLabel {
                            Button(label) {
                                appState.toast = nil
                                if let sid = toast.actionServerId, let rk = toast.actionRatingKey {
                                    Task { await appState.startPlayback(serverId: sid, ratingKey: rk) }
                                } else if toast.openTasks {
                                    appState.selectedDetailItem = nil
                                    appState.selectSection(.tasks)
                                }
                            }
                            .buttonStyle(CinemaPrimaryButtonStyle(cornerRadius: 10, horizontalPadding: 20, verticalPadding: 10))
                        }
                    }
                    .padding(.horizontal, 30)
                    .padding(.vertical, 18)
                    .background(.ultraThinMaterial, in: Capsule(style: .continuous))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 1.5))
                    .shadow(color: Color.black.opacity(0.65), radius: 24, y: 10)
                    .padding(.bottom, 42)
                }
                .frame(maxWidth: .infinity)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .zIndex(90)
            }
        }
        .task {
            await appState.bootstrap()
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .background {
                appState.notifyTopShelfContentChanged(force: false)
                DisplayModeCoordinator.shared.appDidEnterBackground(filmOpen: appState.activePlayback != nil)
            } else if newPhase == .active {
                appState.handleBecameActive()
            }
        }
        .onOpenURL { url in
            appState.handleDeepLink(url)
        }
        .sheet(item: activeRootSheet) { sheetItem in
            switch sheetItem {
            case .serverSetup:
                ServerSetupView()
                    .environmentObject(appState)
            case .mediaJob(let req):
                MediaJobSheetView(request: req) {
                    appState.activeJobSheet = nil
                }
                .environmentObject(appState)
            }
        }
        .fullScreenCover(item: $appState.activePlayback, onDismiss: {
            appState.handlePlaybackClosed()
        }) { launch in
            PlayerScreenView(launch: launch) {
                appState.activePlayback = nil
            }
            .environmentObject(appState)
        }
    }

    private var showsFloatingAvailBar: Bool {
        switch appState.activeSection {
        case .forYou, .cnPrestige, .movies, .series, .uhd, .explore:
            return true
        case .search, .watchlist, .tasks, .settings:
            return false
        }
    }

    @ViewBuilder
    private var activeContentView: some View {
        switch appState.activeSection {
        case .forYou, .cnPrestige, .movies, .series, .uhd:
            HomeFeedView()
        case .explore:
            ExploreView()
        case .search:
            SearchView()
        case .watchlist:
            PlaylistWatchlistView()
        case .tasks:
            TaskCenterView()
        case .settings:
            SettingsView()
        }
    }

    private var brandLogoLarge: some View {
        HStack(spacing: 20) {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(PFTheme.brandGradient)
                    .frame(width: 72, height: 72)
                    .shadow(color: Color.black.opacity(0.45), radius: 16, y: 6)
                Text("P")
                    .font(.system(size: 44, weight: .black))
                    .foregroundColor(.white)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("PlexFlix")
                    .font(.system(size: 44, weight: .black))
                    .foregroundColor(.white)
                Text("FOR YOU · APPLE TV")
                    .font(.system(size: 16, weight: .bold))
                    .tracking(2.0)
                    .foregroundColor(PFTheme.gold)
            }
        }
    }
}

// MARK: - Server Discovery & Manual URL Setup Sheet

struct ServerSetupView: View {
    @EnvironmentObject var appState: AppState
    @State private var manualURL: String = ""
    @State private var probing: Bool = false
    @State private var localError: String? = nil

    var body: some View {
        ZStack {
            PFTheme.bgModal.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 30) {
                HStack(spacing: 16) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(PFTheme.brandGradient)
                            .frame(width: 52, height: 52)
                        Text("P")
                            .font(.system(size: 30, weight: .black))
                            .foregroundColor(.white)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Kết nối máy chủ PlexFlix")
                            .font(.system(size: 36, weight: .black))
                            .foregroundColor(.white)
                        Text("Chọn máy chủ trong mạng LAN hoặc nhập địa chỉ IP / Tailscale")
                            .font(.system(size: 22))
                            .foregroundColor(PFTheme.textMuted)
                    }
                    Spacer()
                    if appState.serverReady {
                        Button("Đóng") {
                            appState.showServerSetup = false
                        }
                        .buttonStyle(CinemaGlassButtonStyle())
                    }
                }

                // Quick Candidate Buttons
                VStack(alignment: .leading, spacing: 14) {
                    Text("MÁY CHỦ GỢI Ý")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(PFTheme.textMuted)
                    HStack(spacing: 18) {
                        ForEach(APIClient.shared.defaultCandidateURLs().prefix(4), id: \.self) { url in
                            Button {
                                connect(url)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: url == appState.activeServerURL && appState.serverReady ? "checkmark.circle.fill" : "server.rack")
                                        .foregroundColor(url == appState.activeServerURL && appState.serverReady ? PFTheme.green : PFTheme.nas)
                                    Text(url.replacingOccurrences(of: "http://", with: ""))
                                }
                            }
                            .buttonStyle(CinemaGlassButtonStyle(isSelected: url == appState.activeServerURL && appState.serverReady))
                        }
                    }
                }

                // Manual Entry
                VStack(alignment: .leading, spacing: 14) {
                    Text("NHẬP ĐỊA CHỈ THỦ CÔNG (LAN HOẶC TAILSCALE)")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(PFTheme.textMuted)

                    HStack(spacing: 18) {
                        TextField("http://192.168.1.24:8192", text: $manualURL)
                            .font(.system(size: 24))
                            .padding(.horizontal, 22)
                            .padding(.vertical, 16)
                            .background(PFTheme.bgInput, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(PFTheme.borderStrong, lineWidth: 1.5))

                        Button(probing ? "Đang kết nối…" : "Kết nối") {
                            connect(manualURL)
                        }
                        .buttonStyle(CinemaPrimaryButtonStyle())
                        .disabled(probing || manualURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }

                if let err = localError ?? appState.serverError {
                    HStack(spacing: 12) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(PFTheme.amber)
                        Text(err)
                            .font(.system(size: 22, weight: .medium))
                            .foregroundColor(PFTheme.amber)
                    }
                    .padding(18)
                    .background(PFTheme.amber.opacity(0.14), in: RoundedRectangle(cornerRadius: 14))
                }

                Spacer()
            }
            .padding(60)
        }
        .onAppear {
            manualURL = appState.activeServerURL
        }
    }

    private func connect(_ raw: String) {
        probing = true
        localError = nil
        Task {
            let ok = await appState.connectToServer(raw)
            probing = false
            if !ok {
                localError = "Không kết nối được tới \(raw). Kiểm tra PlexFlix đang chạy cổng 8192."
            }
        }
    }
}
