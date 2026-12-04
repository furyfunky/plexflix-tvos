import SwiftUI

// MARK: - Collapsible Left Glass Navigation Rail

struct SideRailView: View {
    @EnvironmentObject var appState: AppState
    var onExitToContent: () -> Void = {}
    @FocusState private var focusedSection: AppSection?

    private var isExpanded: Bool {
        focusedSection != nil && appState.selectedDetailItem == nil && appState.activePlayback == nil
    }

    private var railWidth: CGFloat {
        isExpanded ? 276 : 92
    }

    private func isSectionActive(_ section: AppSection) -> Bool {
        if appState.activeSection == .uhd && section == .forYou {
            return true
        }
        return appState.activeSection == section
    }

    private var ser7DotColor: Color {
        switch (appState.capabilities?.ser7.status ?? "").lowercased() {
        case "ready":
            return PFTheme.green
        case "busy":
            return PFTheme.amber
        default:
            return PFTheme.textDim
        }
    }

    private var isLibrarySyncing: Bool {
        appState.status?.sync.syncing == true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            brandHeader
                .padding(.top, 38)
                .padding(.bottom, 26)

            // Main navigation items
            VStack(alignment: .leading, spacing: 6) {
                ForEach(AppSection.mainRailItems) { section in
                    railNavButton(section: section)
                }
            }

            Spacer(minLength: 18)

            // Subtle divider separating main rail from footer utilities
            Rectangle()
                .fill(PFTheme.border)
                .frame(height: 1)
                .padding(.horizontal, 18)
                .padding(.vertical, 14)

            // Footer utility items: Tasks + Settings
            VStack(alignment: .leading, spacing: 6) {
                tasksFooterButton
                settingsFooterButton
            }
            .padding(.bottom, 34)
        }
        .frame(width: railWidth, alignment: .leading)
        .frame(maxHeight: .infinity, alignment: .top)
        .background {
            ZStack(alignment: .trailing) {
                Rectangle()
                    .fill(.ultraThinMaterial)
                Rectangle()
                    .fill(PFTheme.bgElevated.opacity(isExpanded ? 0.86 : 0.72))
                Rectangle()
                    .fill(PFTheme.border)
                    .frame(width: 1)
            }
            .ignoresSafeArea()
        }
        .shadow(
            color: Color.black.opacity(isExpanded ? 0.65 : 0.25),
            radius: isExpanded ? 36 : 12,
            x: isExpanded ? 14 : 4,
            y: 0
        )
        .animation(.easeOut(duration: 0.22), value: isExpanded)
        .onChange(of: focusedSection) { _, newValue in
            appState.sidebarExpanded = (newValue != nil)
        }
        .onChange(of: appState.contentFocusToken) { _, _ in
            if focusedSection != nil {
                focusedSection = nil
            }
            appState.sidebarExpanded = false
        }
        .onExitCommand {
            if focusedSection != nil {
                focusedSection = nil
                onExitToContent()
            }
        }
        .focusSection()
    }

    // MARK: - Brand Mark

    private var brandHeader: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(PFTheme.brandGradient)
                    .frame(width: 44, height: 44)
                    .shadow(color: PFTheme.accent.opacity(0.45), radius: 10, y: 4)

                Text("P")
                    .font(.system(size: 27, weight: .black))
                    .foregroundColor(.white)
            }

            if isExpanded {
                VStack(alignment: .leading, spacing: 1) {
                    Text("PlexFlix")
                        .font(.system(size: 26, weight: .black))
                        .foregroundColor(PFTheme.textPrimary)
                        .lineLimit(1)

                    if let count = appState.status?.totalItems, count > 0 {
                        Text("\(count) mục")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(PFTheme.textMuted)
                            .lineLimit(1)
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .leading)))
            }
        }
        .padding(.leading, 24)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Main Rail Item

    private func railNavButton(section: AppSection) -> some View {
        let active = isSectionActive(section)
        return ZStack(alignment: .leading) {
            activeIndicatorBar(active: active)

            Button {
                appState.selectSection(section)
            } label: {
                HStack(spacing: 14) {
                    Image(systemName: section.symbolName)
                        .font(.system(size: 22, weight: active ? .bold : .semibold))
                        .frame(width: 44, height: 44)

                    if isExpanded {
                        Text(section.label)
                            .font(.system(size: 22, weight: active ? .bold : .semibold))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(RailItemButtonStyle(isActive: active))
            .focused($focusedSection, equals: section)
            .padding(.horizontal, 12)
        }
    }

    // MARK: - Tasks Footer Item (Live Circular Progress + Ser7 Status Dot)

    private var tasksFooterButton: some View {
        let active = isSectionActive(.tasks)
        let ringColor = appState.activeJobIsVoiceoverOrCombo ? PFTheme.dub : PFTheme.nas
        let pct = appState.activeJobProgressPct
        let progress = max(0.04, min(1.0, CGFloat(pct) / 100.0))

        return ZStack(alignment: .leading) {
            activeIndicatorBar(active: active)

            Button {
                appState.selectSection(.tasks)
            } label: {
                HStack(spacing: 14) {
                    ZStack(alignment: .topTrailing) {
                        Group {
                            if appState.hasActiveJobs {
                                ZStack {
                                    Circle()
                                        .fill(PFTheme.bg.opacity(0.82))
                                        .frame(width: 34, height: 34)

                                    Circle()
                                        .stroke(ringColor.opacity(0.28), lineWidth: 3.5)
                                        .frame(width: 28, height: 28)

                                    Circle()
                                        .trim(from: 0, to: progress)
                                        .stroke(
                                            ringColor,
                                            style: StrokeStyle(lineWidth: 3.5, lineCap: .round)
                                        )
                                        .rotationEffect(.degrees(-90))
                                        .frame(width: 28, height: 28)

                                    Text("\(pct)")
                                        .font(.system(size: 10, weight: .black))
                                        .foregroundColor(.white)
                                }
                            } else {
                                Image(systemName: AppSection.tasks.symbolName)
                                    .font(.system(size: 22, weight: active ? .bold : .semibold))
                            }
                        }
                        .frame(width: 44, height: 44)

                        // Tiny 8pt Ser7 status dot on corner when collapsed
                        if !isExpanded {
                            Circle()
                                .fill(ser7DotColor)
                                .frame(width: 8, height: 8)
                                .overlay(
                                    Circle()
                                        .stroke(PFTheme.bgElevated, lineWidth: 1.5)
                                )
                                .offset(x: -4, y: 5)
                        }
                    }

                    if isExpanded {
                        Text(appState.hasActiveJobs ? "Tác vụ (\(pct)%)" : "Tác vụ")
                            .font(.system(size: 22, weight: active ? .bold : .semibold))
                            .lineLimit(1)

                        Spacer(minLength: 8)

                        Circle()
                            .fill(ser7DotColor)
                            .frame(width: 8, height: 8)
                            .shadow(color: ser7DotColor.opacity(0.7), radius: 4)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(RailItemButtonStyle(isActive: active))
            .focused($focusedSection, equals: .tasks)
            .padding(.horizontal, 12)
        }
    }

    // MARK: - Settings Footer Item (Pulsing Gold Sync Dot)

    private var settingsFooterButton: some View {
        let active = isSectionActive(.settings)

        return ZStack(alignment: .leading) {
            activeIndicatorBar(active: active)

            Button {
                appState.selectSection(.settings)
            } label: {
                HStack(spacing: 14) {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: AppSection.settings.symbolName)
                            .font(.system(size: 22, weight: active ? .bold : .semibold))
                            .frame(width: 44, height: 44)

                        if isLibrarySyncing && !isExpanded {
                            PulsingDotView(color: PFTheme.gold, size: 8)
                                .offset(x: -4, y: 5)
                        }
                    }

                    if isExpanded {
                        Text(AppSection.settings.label)
                            .font(.system(size: 22, weight: active ? .bold : .semibold))
                            .lineLimit(1)

                        Spacer(minLength: 8)

                        if isLibrarySyncing {
                            PulsingDotView(color: PFTheme.gold, size: 9)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(RailItemButtonStyle(isActive: active))
            .focused($focusedSection, equals: .settings)
            .padding(.horizontal, 12)
        }
    }

    private func activeIndicatorBar(active: Bool) -> some View {
        Capsule(style: .continuous)
            .fill(active ? PFTheme.accent : Color.clear)
            .frame(width: 4, height: 30)
            .padding(.leading, 3)
            .shadow(color: active ? PFTheme.accent.opacity(0.75) : .clear, radius: 6)
    }
}

// MARK: - Custom Focus-Aware Rail Item Button Style

private struct RailItemButtonStyle: ButtonStyle {
    let isActive: Bool

    func makeBody(configuration: Configuration) -> some View {
        RailItemButtonBody(configuration: configuration, isActive: isActive)
    }
}

private struct RailItemButtonBody: View {
    @Environment(\.isFocused) private var isFocused
    let configuration: ButtonStyle.Configuration
    let isActive: Bool

    var body: some View {
        configuration.label
            .foregroundColor(
                isFocused
                    ? Color(hex: 0x090B10)
                    : (isActive ? PFTheme.textPrimary : PFTheme.textMuted)
            )
            .background {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(
                        isFocused
                            ? Color.white
                            : (isActive ? Color.white.opacity(0.11) : Color.clear)
                    )
            }
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        isFocused
                            ? Color.white
                            : (isActive ? Color.white.opacity(0.16) : Color.clear),
                        lineWidth: isFocused ? 2.5 : 1
                    )
            )
            .scaleEffect(configuration.isPressed ? 0.97 : (isFocused ? 1.04 : 1.0))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .shadow(
                color: isFocused ? Color.white.opacity(0.26) : .clear,
                radius: 14,
                y: 4
            )
            .animation(.spring(response: 0.22, dampingFraction: 0.8), value: isFocused)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - Pulsing Sync Dot

private struct PulsingDotView: View {
    let color: Color
    var size: CGFloat = 8
    @State private var pulsing: Bool = false

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .scaleEffect(pulsing ? 1.25 : 0.78)
            .opacity(pulsing ? 1.0 : 0.45)
            .shadow(color: color.opacity(0.8), radius: 5)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.85).repeatForever(autoreverses: true)) {
                    pulsing = true
                }
            }
    }
}

// MARK: - Floating Availability & 4K Frosted Glass Bar

struct FloatingAvailBarView: View {
    @EnvironmentObject var appState: AppState

    private var isAllSelected: Bool {
        appState.availFilter == .all && appState.activeSection != .uhd
    }

    private var isAvailableSelected: Bool {
        appState.availFilter == .available && appState.activeSection != .uhd
    }

    private var isUnavailableSelected: Bool {
        appState.availFilter == .unavailable && appState.activeSection != .uhd
    }

    private var is4KSelected: Bool {
        appState.activeSection == .uhd
    }

    var body: some View {
        HStack(spacing: 10) {
            Button {
                appState.selectAvailFilter(.all)
            } label: {
                Text(AvailFilter.all.label)
            }
            .buttonStyle(
                CinemaChipButtonStyle(
                    isSelected: isAllSelected,
                    activeColor: .white,
                    activeTextColor: Color(hex: 0x090B10)
                )
            )

            Button {
                appState.selectAvailFilter(.available)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 16, weight: .bold))
                    Text(AvailFilter.available.label)
                }
            }
            .buttonStyle(
                CinemaChipButtonStyle(
                    isSelected: isAvailableSelected,
                    activeColor: PFTheme.greenSolid,
                    activeTextColor: .white
                )
            )

            Button {
                appState.selectAvailFilter(.unavailable)
            } label: {
                Text(AvailFilter.unavailable.label)
            }
            .buttonStyle(
                CinemaChipButtonStyle(
                    isSelected: isUnavailableSelected,
                    activeColor: PFTheme.amber,
                    activeTextColor: Color(hex: 0x090B10)
                )
            )

            Button {
                appState.toggle4KTab()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "4k.tv.fill")
                        .font(.system(size: 16, weight: .bold))
                    Text("4K")
                }
            }
            .buttonStyle(
                CinemaChipButtonStyle(
                    isSelected: is4KSelected,
                    activeColor: PFTheme.gold,
                    activeTextColor: Color(hex: 0x090B10)
                )
            )
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background {
            Capsule(style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    Capsule(style: .continuous)
                        .fill(PFTheme.bgElevated.opacity(0.62))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(PFTheme.borderStrong.opacity(0.65), lineWidth: 1.2)
                )
        }
        .shadow(color: Color.black.opacity(0.45), radius: 20, y: 8)
        .focusSection()
    }
}
