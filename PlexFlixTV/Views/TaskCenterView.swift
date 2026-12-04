import SwiftUI

struct TaskCenterView: View {
    @EnvironmentObject var appState: AppState

    private enum TaskFilterTab: String, CaseIterable, Identifiable {
        case active
        case done
        case all
        var id: String { rawValue }
    }

    @State private var filter: TaskFilterTab = .active
    @State private var refreshing: Bool = false
    @State private var busyJobId: String? = nil
    @State private var expandedEpisodesJobIds: Set<String> = []
    @State private var logSheetJob: MediaJob? = nil
    @FocusState private var refreshButtonFocused: Bool

    // MARK: - Filtered Collections

    private var activeJobs: [MediaJob] {
        appState.jobs.filter { $0.isActive }
    }

    private var doneJobs: [MediaJob] {
        appState.jobs.filter { !$0.isActive }
    }

    private var visibleJobs: [MediaJob] {
        switch filter {
        case .active: return activeJobs
        case .done: return doneJobs
        case .all: return appState.jobs
        }
    }

    // MARK: - Body

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 30) {
                headerSection
                hardwareStatusStrip
                filterTabsRow
                jobsListSection
            }
            .padding(.horizontal, 58)
            .padding(.top, 38)
            .padding(.bottom, 80)
        }
        .background(PFTheme.bg.ignoresSafeArea())
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                refreshButtonFocused = true
            }
        }
        .onChange(of: appState.contentFocusToken) { _, _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                refreshButtonFocused = true
            }
        }
        .task {
            await performRefresh()
        }
        .sheet(item: $logSheetJob) { job in
            TaskJobLogSheet(job: job) {
                logSheetJob = nil
            }
        }
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack(alignment: .center, spacing: 20) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(PFTheme.dub.opacity(0.18))
                    .frame(width: 66, height: 66)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(PFTheme.dub.opacity(0.45), lineWidth: 1.5)
                    )
                Image(systemName: "square.stack.3d.up.fill")
                    .font(.system(size: 30, weight: .bold))
                    .foregroundColor(PFTheme.dub)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Trung tâm Tác vụ")
                    .font(.system(size: 40, weight: .heavy))
                    .foregroundColor(PFTheme.textPrimary)
                Text("Tải phim về Funky_NAS & Thuyết minh Việt (Ser7 GPU)")
                    .font(.system(size: 21, weight: .medium))
                    .foregroundColor(PFTheme.textMuted)
            }

            Spacer()

            Button {
                Task { await performRefresh() }
            } label: {
                HStack(spacing: 10) {
                    if refreshing {
                        ProgressView()
                            .scaleEffect(0.8)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 21, weight: .bold))
                    }
                    Text("Làm mới")
                }
            }
            .buttonStyle(CinemaGlassButtonStyle(tint: PFTheme.textPrimary))
            .focused($refreshButtonFocused)
            .disabled(refreshing)
        }
        .focusSection()
    }

    // MARK: - 2-Card Hardware Status Strip

    private var hardwareStatusStrip: some View {
        HStack(alignment: .top, spacing: 24) {
            ser7HardwareCard
            nasHardwareCard
        }
    }

    private var ser7HardwareCard: some View {
        let ser7 = appState.capabilities?.ser7
        let status = ser7?.status ?? "offline"
        let statusLabel = status == "ready" ? "Sẵn sàng" : (status == "busy" ? "Đang bận" : "Đang tắt")
        let statusColor: Color = status == "ready" ? PFTheme.green : (status == "busy" ? PFTheme.amber : PFTheme.textDim)
        let engineVer = (ser7?.engineVer.isEmpty == false) ? ser7!.engineVer : "OmniVoice v7"

        return VStack(alignment: .leading, spacing: 16) {
            HStack {
                HStack(spacing: 10) {
                    Image(systemName: "cpu.fill")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundColor(PFTheme.dub)
                    Text("Ser7 GPU · \(engineVer)")
                        .font(.system(size: 23, weight: .bold))
                        .foregroundColor(PFTheme.textPrimary)
                }

                Spacer()

                HStack(spacing: 8) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 10, height: 10)
                    Text(statusLabel)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(statusColor)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(Capsule().fill(statusColor.opacity(0.16)))
                .overlay(Capsule().strokeBorder(statusColor.opacity(0.42), lineWidth: 1))
            }

            if let gpus = ser7?.gpus, !gpus.isEmpty {
                VStack(spacing: 12) {
                    ForEach(gpus) { gpu in
                        let usedMb = max(0, gpu.totalMb - gpu.freeMb)
                        let vramFrac = gpu.totalMb > 0 ? min(1.0, max(0.02, usedMb / gpu.totalMb)) : 0.0
                        let cleanName = gpu.name.replacingOccurrences(of: "NVIDIA GeForce ", with: "", options: .caseInsensitive)

                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("GPU\(gpu.index): \(cleanName)")
                                    .font(.system(size: 19, weight: .semibold))
                                    .foregroundColor(PFTheme.textSecondary)
                                    .lineLimit(1)
                                Spacer()
                                Text(String(format: "%.1f GB trống · %.0f%%", gpu.freeMb / 1024.0, gpu.utilPct))
                                    .font(.system(size: 18, weight: .bold))
                                    .foregroundColor(PFTheme.dub)
                            }

                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.white.opacity(0.10))
                                    Capsule()
                                        .fill(PFTheme.dub)
                                        .frame(width: max(8, geo.size.width * CGFloat(vramFrac)))
                                }
                            }
                            .frame(height: 8)
                        }
                    }
                }
            } else {
                Text((ser7?.reason.isEmpty == false) ? ser7!.reason : "2× RTX 5060 Ti · Tự động xếp hàng khi Ser7 bật")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundColor(PFTheme.textMuted)
                    .padding(.top, 4)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, minHeight: 158, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(PFTheme.bgElevated)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(PFTheme.border, lineWidth: 1.2)
        )
    }

    private var nasHardwareCard: some View {
        let nas = appState.capabilities?.nas
        let avail = nas?.available == true
        let freeLabel = avail ? "\(Int((nas?.freeGb ?? 0).rounded())) GB trống" : "Chưa mount"
        let pillColor: Color = avail ? PFTheme.green : PFTheme.danger
        let usedPct = nas?.usedPct ?? 0
        let barColor: Color = usedPct > 92 ? PFTheme.danger : (usedPct > 82 ? PFTheme.amber : PFTheme.nas)

        return VStack(alignment: .leading, spacing: 16) {
            HStack {
                HStack(spacing: 10) {
                    Image(systemName: "externaldrive.fill")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundColor(PFTheme.nas)
                    Text("Funky_NAS Film HDD")
                        .font(.system(size: 23, weight: .bold))
                        .foregroundColor(PFTheme.textPrimary)
                }

                Spacer()

                Text(freeLabel)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(pillColor)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(pillColor.opacity(0.16)))
                    .overlay(Capsule().strokeBorder(pillColor.opacity(0.42), lineWidth: 1))
            }

            if let nas, nas.available {
                VStack(alignment: .leading, spacing: 12) {
                    GeometryReader { geo in
                        let frac = min(1.0, max(0.02, nas.usedPct / 100.0))
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.10))
                            Capsule()
                                .fill(barColor)
                                .frame(width: max(12, geo.size.width * CGFloat(frac)))
                        }
                    }
                    .frame(height: 12)
                    .padding(.top, 8)

                    HStack {
                        Text("Đã dùng \(Int(nas.usedPct.rounded()))%")
                            .foregroundColor(PFTheme.textSecondary)
                        Spacer()
                        Text("Tổng \(Int(nas.totalGb.rounded())) GB")
                            .foregroundColor(PFTheme.textMuted)
                    }
                    .font(.system(size: 19, weight: .semibold))

                    if !nas.path.isEmpty {
                        Text(nas.path)
                            .font(.system(size: 16, weight: .regular, design: .monospaced))
                            .foregroundColor(PFTheme.textDim)
                            .lineLimit(1)
                    }
                }
            } else {
                Text("Kiểm tra kết nối ổ cứng NAS trên máy chủ PlexFlix.")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundColor(PFTheme.textMuted)
                    .padding(.top, 4)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, minHeight: 158, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(PFTheme.bgElevated)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(PFTheme.border, lineWidth: 1.2)
        )
    }

    // MARK: - Filter Tabs

    private var filterTabsRow: some View {
        HStack(spacing: 16) {
            Button {
                filter = .active
            } label: {
                Text("Đang chạy (\(activeJobs.count))")
            }
            .buttonStyle(
                CinemaChipButtonStyle(
                    isSelected: filter == .active,
                    activeColor: PFTheme.accent,
                    activeTextColor: .white
                )
            )

            Button {
                filter = .done
            } label: {
                Text("Hoàn tất (\(doneJobs.count))")
            }
            .buttonStyle(
                CinemaChipButtonStyle(
                    isSelected: filter == .done,
                    activeColor: PFTheme.greenSolid,
                    activeTextColor: .white
                )
            )

            Button {
                filter = .all
            } label: {
                Text("Tất cả (\(appState.jobs.count))")
            }
            .buttonStyle(
                CinemaChipButtonStyle(
                    isSelected: filter == .all,
                    activeColor: PFTheme.dub,
                    activeTextColor: .white
                )
            )
        }
        .focusSection()
    }

    // MARK: - Job Cards List

    @ViewBuilder
    private var jobsListSection: some View {
        if visibleJobs.isEmpty {
            VStack(spacing: 16) {
                Image(systemName: "square.stack.3d.up")
                    .font(.system(size: 52, weight: .light))
                    .foregroundColor(PFTheme.textDim)
                Text(filter == .active ? "Hiện không có tác vụ nào đang chạy" : "Chưa có tác vụ nào")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundColor(PFTheme.textSecondary)
                Text("Mở chi tiết bất kỳ phim nào và bấm Tải NAS hoặc Thuyết minh để bắt đầu.")
                    .font(.system(size: 21))
                    .foregroundColor(PFTheme.textMuted)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 80)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(PFTheme.bgElevated.opacity(0.65))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(PFTheme.border, lineWidth: 1)
            )
        } else {
            LazyVStack(spacing: 22) {
                ForEach(visibleJobs) { job in
                    jobCardView(job)
                }
            }
        }
    }

    // MARK: - Individual Job Card

    private func jobCardView(_ job: MediaJob) -> some View {
        let meta = TaskStatusMeta.resolve(job.status)
        let pct = max(0.0, min(100.0, job.progressPct.isFinite ? job.progressPct : 0.0))
        let displayPct = job.isActive ? max(3.0, pct) : pct
        let steps = job.kind == "download" ? [] : TaskPhaseStep.steps(for: job.kind)
        let activeStepIdx = steps.isEmpty ? 0 : TaskPhaseStep.resolveIndex(job: job, steps: steps)
        let isBusy = busyJobId == job.id
        let epsList = job.episodesStatus ?? []
        let showEps = expandedEpisodesJobIds.contains(job.id)

        return HStack(spacing: 0) {
            // Left colored accent bar
            Group {
                if job.kind == "combo" {
                    Rectangle().fill(PFTheme.comboGradient)
                } else if job.kind == "download" {
                    Rectangle().fill(PFTheme.nas)
                } else {
                    Rectangle().fill(PFTheme.dub)
                }
            }
            .frame(width: 8)

            VStack(alignment: .leading, spacing: 18) {
                // Card header: poster + badges + title + scope/server
                HStack(alignment: .top, spacing: 20) {
                    CachedAsyncImage(urlString: job.poster, maxPixelSize: 260, contentMode: .fill) {
                        ZStack {
                            PFTheme.posterFallback
                            Image(systemName: "film")
                                .font(.system(size: 26))
                                .foregroundColor(PFTheme.textDim)
                        }
                    }
                    .frame(width: 82, height: 122)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            kindPill(kind: job.kind)
                            statusPill(meta: meta)
                        }

                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(job.title)
                                .font(.system(size: 28, weight: .heavy))
                                .foregroundColor(PFTheme.textPrimary)
                                .lineLimit(1)
                            if job.year > 0 {
                                Text("(\(job.year))")
                                    .font(.system(size: 22, weight: .semibold))
                                    .foregroundColor(PFTheme.textMuted)
                            }
                        }

                        HStack(spacing: 10) {
                            if !job.scopeLabel.isEmpty {
                                Text(job.scopeLabel)
                            }
                            if !job.sourceServerName.isEmpty {
                                Text("· Nguồn: \(job.sourceServerName)")
                            }
                        }
                        .font(.system(size: 20, weight: .medium))
                        .foregroundColor(PFTheme.textMuted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                // Live progress bar & metrics
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        Text(job.phaseLabel.isEmpty ? meta.label : job.phaseLabel)
                            .font(.system(size: 21, weight: .bold))
                            .foregroundColor(PFTheme.textPrimary)

                        if !job.currentItemLabel.isEmpty {
                            Text("· \(job.currentItemLabel)")
                                .font(.system(size: 20, weight: .medium))
                                .foregroundColor(PFTheme.textSecondary)
                                .lineLimit(1)
                        }

                        Spacer()

                        Text("\(Int(pct.rounded()))%")
                            .font(.system(size: 22, weight: .heavy))
                            .foregroundColor(meta.color)
                    }

                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.10))
                            Capsule()
                                .fill(progressBarStyle(job: job, meta: meta))
                                .frame(width: max(8, geo.size.width * CGFloat(displayPct / 100.0)))
                        }
                    }
                    .frame(height: 11)

                    HStack(spacing: 22) {
                        if job.speedMbps > 0 && job.isActive {
                            Label(String(format: "%.1f MB/s", job.speedMbps), systemImage: "speedometer")
                                .foregroundColor(PFTheme.nas)
                        }
                        if job.bytesTotal > 0 {
                            Text("\(PFFormat.bytes(job.bytesDone)) / \(PFFormat.bytes(job.bytesTotal))")
                                .foregroundColor(PFTheme.textSecondary)
                        }
                        if job.episodesTotal > 1 {
                            Text("\(job.episodesDone)/\(job.episodesTotal) tập")
                                .foregroundColor(PFTheme.textSecondary)
                        }
                    }
                    .font(.system(size: 19, weight: .semibold))
                }

                // Phase Stepper (Voiceover / Combo)
                if !steps.isEmpty {
                    HStack(spacing: 10) {
                        ForEach(Array(steps.enumerated()), id: \.element.id) { idx, step in
                            let isStepDone = idx < activeStepIdx || job.isDone
                            let isStepCurrent = idx == activeStepIdx && job.isActive

                            HStack(spacing: 6) {
                                if isStepDone {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 15, weight: .bold))
                                        .foregroundColor(PFTheme.green)
                                } else {
                                    Circle()
                                        .fill(isStepCurrent ? PFTheme.dub : PFTheme.textDim.opacity(0.55))
                                        .frame(width: 9, height: 9)
                                }
                                Text(step.label)
                                    .font(.system(size: 17, weight: isStepCurrent || isStepDone ? .bold : .medium))
                                    .foregroundColor(
                                        isStepDone
                                            ? PFTheme.green
                                            : (isStepCurrent ? PFTheme.textPrimary : PFTheme.textDim)
                                    )
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(
                                Capsule().fill(
                                    isStepDone
                                        ? PFTheme.green.opacity(0.14)
                                        : (isStepCurrent ? PFTheme.dub.opacity(0.24) : Color.white.opacity(0.05))
                                )
                            )
                            .overlay(
                                Capsule().strokeBorder(
                                    isStepCurrent ? PFTheme.dub.opacity(0.65) : Color.clear,
                                    lineWidth: 1.2
                                )
                            )

                            if idx < steps.count - 1 {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundColor(PFTheme.textDim)
                            }
                        }
                    }
                }

                // Error box
                if !job.error.isEmpty {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 20))
                            .foregroundColor(PFTheme.danger)
                        Text(job.error)
                            .font(.system(size: 19, weight: .medium))
                            .foregroundColor(PFTheme.danger)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(PFTheme.danger.opacity(0.14)))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(PFTheme.danger.opacity(0.45), lineWidth: 1))
                }

                // Expandable per-episode status chips
                if !epsList.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Button {
                            if showEps {
                                expandedEpisodesJobIds.remove(job.id)
                            } else {
                                expandedEpisodesJobIds.insert(job.id)
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: showEps ? "chevron.up" : "chevron.down")
                                Text("Chi tiết \(epsList.count) tập")
                            }
                            .font(.system(size: 19, weight: .semibold))
                        }
                        .buttonStyle(CinemaGlassButtonStyle(tint: PFTheme.textSecondary, cornerRadius: 10, horizontalPadding: 16, verticalPadding: 10))

                        if showEps {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 10) {
                                    ForEach(Array(epsList.enumerated()), id: \.offset) { eIdx, ep in
                                        let epMeta = TaskStatusMeta.resolve(ep.status)
                                        let epName = ep.label ?? "Tập \(ep.episodeNum ?? (eIdx + 1))"
                                        HStack(spacing: 6) {
                                            Circle()
                                                .fill(epMeta.color)
                                                .frame(width: 8, height: 8)
                                            Text(epName)
                                                .font(.system(size: 17, weight: .semibold))
                                                .foregroundColor(PFTheme.textPrimary)
                                        }
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(Capsule().fill(epMeta.color.opacity(0.16)))
                                        .overlay(Capsule().strokeBorder(epMeta.color.opacity(0.40), lineWidth: 1))
                                    }
                                }
                            }
                        }
                    }
                }

                // Action Buttons Row
                HStack(spacing: 14) {
                    if job.isActive {
                        Button {
                            Task { await handleStopJob(job) }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "stop.fill")
                                Text("Dừng")
                            }
                            .font(.system(size: 20, weight: .bold))
                        }
                        .buttonStyle(CinemaGlassButtonStyle(tint: PFTheme.danger, cornerRadius: 12, horizontalPadding: 20, verticalPadding: 12))
                        .disabled(isBusy)
                    }

                    if meta.isRetryable {
                        Button {
                            Task { await handleRetryJob(job) }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "arrow.counterclockwise")
                                Text("Thử lại")
                            }
                            .font(.system(size: 20, weight: .bold))
                        }
                        .buttonStyle(CinemaGlassButtonStyle(tint: PFTheme.amber, cornerRadius: 12, horizontalPadding: 20, verticalPadding: 12))
                        .disabled(isBusy)
                    }

                    if job.isDone && !job.resultServerId.isEmpty && !job.resultRatingKey.isEmpty {
                        Button {
                            Task {
                                await appState.startPlayback(
                                    serverId: job.resultServerId,
                                    ratingKey: job.resultRatingKey,
                                    startFromZero: false
                                )
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "play.fill")
                                Text("Phát ngay")
                            }
                            .font(.system(size: 20, weight: .bold))
                        }
                        .buttonStyle(CinemaPrimaryButtonStyle(fill: PFTheme.greenSolid, cornerRadius: 12, horizontalPadding: 22, verticalPadding: 12))
                    }

                    if !job.isActive {
                        Button {
                            Task { await handleDeleteJob(job) }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "trash.fill")
                                Text("Xoá")
                            }
                            .font(.system(size: 20, weight: .semibold))
                        }
                        .buttonStyle(CinemaGlassButtonStyle(tint: PFTheme.textMuted, cornerRadius: 12, horizontalPadding: 20, verticalPadding: 12))
                        .disabled(isBusy)
                    }

                    Spacer()

                    Button {
                        logSheetJob = job
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "terminal.fill")
                            Text("Xem Log")
                        }
                        .font(.system(size: 20, weight: .semibold))
                    }
                    .buttonStyle(CinemaGlassButtonStyle(tint: PFTheme.textSecondary, cornerRadius: 12, horizontalPadding: 20, verticalPadding: 12))
                }
                .focusSection()
            }
            .padding(24)
        }
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(PFTheme.bgElevated)
        )
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(PFTheme.border, lineWidth: 1.2)
        )
    }

    // MARK: - Pill & Progress Helpers

    private func kindPill(kind: String) -> some View {
        let isDl = kind == "download"
        let isCombo = kind == "combo"
        let text = isDl ? "Tải NAS" : (isCombo ? "Combo" : "Thuyết minh Ser7")
        let icon = isDl ? "arrow.down.circle.fill" : (isCombo ? "sparkles" : "mic.fill")
        let fg: Color = isDl ? PFTheme.nas : PFTheme.dub

        return HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .bold))
            Text(text)
                .font(.system(size: 16, weight: .heavy))
        }
        .foregroundColor(isCombo ? .white : fg)
        .padding(.horizontal, 13)
        .padding(.vertical, 5)
        .background(
            Capsule().fill(
                isCombo
                    ? AnyShapeStyle(
                        LinearGradient(
                            colors: [PFTheme.nas.opacity(0.42), PFTheme.dub.opacity(0.42)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    : AnyShapeStyle(fg.opacity(0.16))
            )
        )
        .overlay(
            Capsule().strokeBorder(fg.opacity(0.45), lineWidth: 1)
        )
    }

    private func statusPill(meta: TaskStatusMeta) -> some View {
        Text(meta.label)
            .font(.system(size: 16, weight: .bold))
            .foregroundColor(meta.color)
            .padding(.horizontal, 13)
            .padding(.vertical, 5)
            .background(Capsule().fill(meta.color.opacity(0.16)))
            .overlay(Capsule().strokeBorder(meta.color.opacity(0.42), lineWidth: 1))
    }

    private func progressBarStyle(job: MediaJob, meta: TaskStatusMeta) -> AnyShapeStyle {
        if job.isFailed { return AnyShapeStyle(PFTheme.danger) }
        if job.isDone { return AnyShapeStyle(PFTheme.green) }
        if job.kind == "combo" { return AnyShapeStyle(PFTheme.comboGradient) }
        if job.kind == "download" { return AnyShapeStyle(PFTheme.nas) }
        return AnyShapeStyle(meta.color)
    }

    // MARK: - Actions

    private func performRefresh() async {
        refreshing = true
        await appState.refreshJobs(refreshCaps: true)
        refreshing = false
    }

    private func handleStopJob(_ job: MediaJob) async {
        busyJobId = job.id
        defer { busyJobId = nil }
        do {
            _ = try await APIClient.shared.stopJob(job.id)
            appState.showToast("Đã gửi lệnh dừng “\(job.title)”")
            await appState.refreshJobs(refreshCaps: false)
        } catch {
            appState.showToast("Không dừng được tác vụ: \(error.localizedDescription)")
        }
    }

    private func handleRetryJob(_ job: MediaJob) async {
        busyJobId = job.id
        defer { busyJobId = nil }
        do {
            _ = try await APIClient.shared.retryJob(job.id)
            appState.showToast("Đã xếp lại “\(job.title)” vào hàng đợi")
            await appState.refreshJobs(refreshCaps: false)
        } catch {
            appState.showToast("Không thử lại được: \(error.localizedDescription)")
        }
    }

    private func handleDeleteJob(_ job: MediaJob) async {
        busyJobId = job.id
        defer { busyJobId = nil }
        do {
            _ = try await APIClient.shared.deleteJob(job.id)
            appState.showToast("Đã xoá tác vụ “\(job.title)”")
            await appState.refreshJobs(refreshCaps: false)
        } catch {
            appState.showToast("Không xoá được tác vụ: \(error.localizedDescription)")
        }
    }
}

// MARK: - Status & Stepper Helpers

private struct TaskStatusMeta {
    let label: String
    let color: Color
    let isRetryable: Bool

    static func resolve(_ status: String) -> TaskStatusMeta {
        let low = status.lowercased()
        switch low {
        case "done", "completed":
            return TaskStatusMeta(label: "Hoàn tất", color: PFTheme.green, isRetryable: false)
        case "failed", "error":
            return TaskStatusMeta(label: "Lỗi", color: PFTheme.danger, isRetryable: true)
        case "stopped", "cancelled":
            return TaskStatusMeta(label: "Đã dừng", color: PFTheme.textMuted, isRetryable: true)
        case "waiting_ser7", "waiting_gpu":
            return TaskStatusMeta(label: "Chờ GPU Ser7", color: PFTheme.amber, isRetryable: false)
        case "queued":
            return TaskStatusMeta(label: "Hàng đợi", color: PFTheme.nas, isRetryable: false)
        default:
            return TaskStatusMeta(label: "Đang chạy", color: PFTheme.dub, isRetryable: false)
        }
    }
}

private struct TaskPhaseStep: Identifiable {
    let id: String
    let label: String

    static func steps(for kind: String) -> [TaskPhaseStep] {
        if kind == "combo" {
            return [
                TaskPhaseStep(id: "download", label: "Tải NAS"),
                TaskPhaseStep(id: "prepare", label: "Chuẩn bị"),
                TaskPhaseStep(id: "voice", label: "Sinh giọng Ser7"),
                TaskPhaseStep(id: "mux", label: "Trộn/Mux"),
                TaskPhaseStep(id: "scan", label: "Quét Plex")
            ]
        }
        return [
            TaskPhaseStep(id: "prepare", label: "Chuẩn bị"),
            TaskPhaseStep(id: "voice", label: "Sinh giọng Ser7"),
            TaskPhaseStep(id: "mux", label: "Trộn/Mux"),
            TaskPhaseStep(id: "scan", label: "Quét Plex")
        ]
    }

    static func resolveIndex(job: MediaJob, steps: [TaskPhaseStep]) -> Int {
        let st = job.status.lowercased()
        let phase = job.phaseLabel.lowercased()
        if st == "done" || st == "completed" { return steps.count }
        if st == "downloading" || phase.contains("tải") { return 0 }
        if st == "scanning" || phase.contains("quét") || phase.contains("plex") { return max(0, steps.count - 1) }
        if st == "muxing" || phase.contains("mux") || phase.contains("trộn") { return max(0, steps.count - 2) }
        if st == "synthesizing" || st == "voicing" || st == "waiting_ser7" || st == "waiting_gpu"
            || phase.contains("giọng") || phase.contains("ser7") || phase.contains("tts") {
            return max(0, steps.count - 3)
        }
        if st == "preparing" || phase.contains("chuẩn bị") || phase.contains("phụ đề") {
            return job.kind == "combo" ? 1 : 0
        }
        return 0
    }
}

// MARK: - Monospace Log Sheet

private struct TaskJobLogSheet: View {
    let job: MediaJob
    let onClose: () -> Void

    @State private var logLines: [String] = []
    @State private var loading: Bool = true
    @State private var errorMsg: String? = nil

    var body: some View {
        ZStack {
            PFTheme.bgTerminal.ignoresSafeArea()

            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 16) {
                    Image(systemName: "terminal.fill")
                        .font(.system(size: 28, weight: .bold))
                        .foregroundColor(PFTheme.dub)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Nhật ký tiến trình")
                            .font(.system(size: 34, weight: .heavy))
                            .foregroundColor(PFTheme.textPrimary)
                        Text("\(job.title)\(job.scopeLabel.isEmpty ? "" : " · \(job.scopeLabel)")")
                            .font(.system(size: 20, weight: .medium))
                            .foregroundColor(PFTheme.textMuted)
                            .lineLimit(1)
                    }

                    Spacer()

                    Button {
                        Task { await loadLog() }
                    } label: {
                        HStack(spacing: 8) {
                            if loading {
                                ProgressView().scaleEffect(0.75)
                            } else {
                                Image(systemName: "arrow.clockwise")
                            }
                            Text("Tải lại")
                        }
                    }
                    .buttonStyle(CinemaGlassButtonStyle(tint: PFTheme.nas))
                    .disabled(loading)

                    Button {
                        onClose()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "xmark")
                            Text("Đóng")
                        }
                    }
                    .buttonStyle(CinemaGlassButtonStyle(tint: PFTheme.textPrimary))
                }
                .focusSection()

                Divider().background(PFTheme.border)

                if loading && logLines.isEmpty {
                    HStack(spacing: 14) {
                        ProgressView()
                        Text("Đang tải nhật ký từ server...")
                            .font(.system(size: 21))
                            .foregroundColor(PFTheme.textMuted)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let errorMsg {
                    Text(errorMsg)
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundColor(PFTheme.danger)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView(.vertical, showsIndicators: true) {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            ForEach(Array(logChunks.enumerated()), id: \.offset) { _, chunk in
                                TaskLogChunkRow(lines: chunk, colorForLine: logLineColor)
                            }
                        }
                        .padding(20)
                    }
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Color.black.opacity(0.45))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(PFTheme.border, lineWidth: 1)
                    )
                }
            }
            .padding(48)
        }
        .onExitCommand {
            onClose()
        }
        .task(id: job.id) {
            await loadLog()
        }
    }

    private var logChunks: [[String]] {
        let size = 8
        var chunks: [[String]] = []
        var idx = 0
        while idx < logLines.count {
            let end = min(idx + size, logLines.count)
            chunks.append(Array(logLines[idx..<end]))
            idx = end
        }
        return chunks
    }

    private func logLineColor(_ line: String) -> Color {
        let low = line.lowercased()
        if low.contains("error") || low.contains("traceback") || low.contains("failed") || low.contains("lỗi") {
            return PFTheme.danger
        }
        if low.contains("warn") || low.contains("⚠") {
            return PFTheme.amber
        }
        if low.contains("done") || low.contains("hoàn tất") || low.contains("✓") || low.contains("success") {
            return PFTheme.green
        }
        return PFTheme.textSecondary
    }

    private func loadLog() async {
        loading = true
        errorMsg = nil
        do {
            let res = try await APIClient.shared.fetchJobLog(job.id, tail: 160)
            if let text = res.log, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                logLines = text.components(separatedBy: .newlines)
            } else if let lines = res.lines, !lines.isEmpty {
                logLines = lines
            } else {
                logLines = ["(Chưa có dòng log nào)"]
            }
        } catch {
            errorMsg = "(Không đọc được log từ server: \(error.localizedDescription))"
        }
        loading = false
    }
}

private struct TaskLogChunkRow: View {
    let lines: [String]
    let colorForLine: (String) -> Color

    var body: some View {
        Button {} label: {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    Text(line.isEmpty ? " " : line)
                        .font(.system(size: 18, weight: .regular, design: .monospaced))
                        .foregroundColor(colorForLine(line))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(TaskLogChunkButtonStyle())
    }
}

private struct TaskLogChunkButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        TaskLogChunkButtonBody(configuration: configuration)
    }
}

private struct TaskLogChunkButtonBody: View {
    @Environment(\.isFocused) private var isFocused
    let configuration: ButtonStyle.Configuration

    var body: some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isFocused ? Color.white.opacity(0.08) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(isFocused ? PFTheme.dub.opacity(0.60) : Color.clear, lineWidth: 1.5)
            )
            .animation(.easeOut(duration: 0.14), value: isFocused)
    }
}
