import SwiftUI

struct MenuBarView: View {
    private enum PermissionRepairKind {
        case accessibility
        case screenRecording
    }

    @EnvironmentObject var appState: AppState
    @EnvironmentObject var delegate: AppDelegate
    @AppStorage("hasCompletedOnboarding") private var hasCompletedOnboarding = false
    @StateObject private var agentDetector = AgentDetector()
    @StateObject private var feed = ContextFeed()
    @Environment(\.openWindow) private var openWindow

    // Focus recording state
    @State private var isRecording = false
    @State private var focusSessionTitle: String = ""

    /// A recording is active if this view started one, or one is live in the
    /// shared session state (e.g. started from the chat).
    private var recordingActive: Bool { isRecording || appState.focusSessionActive }
    @State private var focusSessionId: UUID?
    @State private var recordingStartTime: Date?
    @State private var showTitlePrompt = false
    @State private var elapsedTimer: Timer?
    @State private var elapsedSeconds: Int = 0
    @State private var showMoreActions = false
    @State private var wasPausedBeforeFocus = false
    @State private var qaWindowShown = false
    @State private var openedPermissionSettings: PermissionRepairKind?
    @State private var screenRecordingNeedsManualSettings = false
    @State private var showAssistants = false

    // Record button idle pulse
    @State private var idlePulse = false

    // Contra design tokens
    private let darkNavy = Color.primary
    private let warmOrange = Color(red: 0.92, green: 0.57, blue: 0.20)
    private let goldenYellow = Color(red: 1.0, green: 0.74, blue: 0.07)
    private let roseGold = Color(red: 0.83, green: 0.60, blue: 0.43)   // ClipIR accent (#D3996E)
    private let cardRadius: CGFloat = 18
    private let contraBorder: CGFloat = 1.5

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            brandBar                                   // identity + live status pill
            if hasPermissionIssue { permissionStrip }
            recallCard                                 // HERO: pick up where you left off
            if !feed.proposals.isEmpty { suggestionsCard }
            recentCard                                 // recent activity (colored accents)
            if isRecording || showTitlePrompt { recordSection }  // only when a focus session is active
            if hasAttentionItems { attentionSection }
            Divider().overlay(Color.white.opacity(0.08)).padding(.top, 2)
            commandBar                                 // capture toggle + icon actions + overflow
        }
        .padding(14)
        .frame(width: 340)
        .background(
            LinearGradient(
                colors: [
                    Color(red: 0.17, green: 0.14, blue: 0.15),
                    Color(red: 0.11, green: 0.10, blue: 0.10),
                    Color(red: 0.06, green: 0.055, blue: 0.06)
                ],
                startPoint: .topLeading,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        )
        .preferredColorScheme(.dark)
        .environment(\.colorScheme, .dark)
        .onChange(of: delegate.pendingOnboarding) { pending in
            if pending {
                delegate.pendingOnboarding = false
                delegate.showOnboarding()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if let pendingPermission = openedPermissionSettings {
                openedPermissionSettings = nil
                Task {
                    switch pendingPermission {
                    case .accessibility:
                        appState.accessibilityGranted = PermissionChecker.isAccessibilityGranted()
                    case .screenRecording:
                        let granted = await refreshScreenRecordingGrant()
                        appState.screenRecordingGranted = granted
                        screenRecordingNeedsManualSettings = !granted
                    }
                }
            }
        }
        .onAppear {
            // Refresh immediately when user opens menu bar
            appState.refreshStatus()
            agentDetector.detect()
            feed.refresh()
            if !hasCompletedOnboarding && delegate.pendingOnboarding {
                delegate.pendingOnboarding = false
                delegate.showOnboarding()
            }
            syncFocusState()
        }
        .onDisappear {
            elapsedTimer?.invalidate()
            elapsedTimer = nil
        }
    }

    // MARK: - ClipIR Context (recall + suggestions)

    /// The headline: "Pick up where you left off" — your last context + how to resume.
    private var recallCard: some View {
        Button(action: { feed.refresh() }) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.uturn.backward.circle.fill")
                        .font(BrandFont.text(14)).foregroundColor(roseGold)
                    Text("Pick up where you left off")
                        .font(BrandFont.text(12, .bold))
                        .foregroundColor(darkNavy)
                    Spacer()
                    if feed.loading {
                        ProgressView().controlSize(.small)
                    }
                }
                if let r = feed.recall, r.grounded, !r.summary.isEmpty {
                    Text(r.summary)
                        .font(BrandFont.text(12)).foregroundColor(.secondary)
                        .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    if !r.resume_hint.isEmpty {
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "arrow.right")
                                .font(BrandFont.text(9, .bold)).foregroundColor(roseGold)
                                .padding(.top, 2)
                            Text(r.resume_hint)
                                .font(BrandFont.text(11, .medium))
                                .foregroundColor(darkNavy.opacity(0.85)).lineLimit(2)
                        }
                    }
                    if !r.who.isEmpty {
                        Text("With \(r.who.joined(separator: ", "))")
                            .font(BrandFont.text(10)).foregroundColor(.secondary)
                    }
                } else {
                    Text(feed.loading
                         ? "Catching up on your context…"
                         : "Nothing to pick up yet — ClipIR is still learning your day.")
                        .font(BrandFont.text(12)).foregroundColor(.secondary).lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(RoundedRectangle(cornerRadius: cardRadius).fill(Color.white.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: cardRadius).stroke(Color.white.opacity(0.08), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help("Refresh your context")
    }

    /// Proactive, approval-gated suggestions ("Schedule a follow-up?" → Approve).
    private var suggestionsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles").font(BrandFont.text(13)).foregroundColor(roseGold)
                Text("Suggestions")
                    .font(BrandFont.text(12, .bold)).foregroundColor(darkNavy)
                Spacer()
            }
            ForEach(feed.proposals.prefix(3)) { p in
                HStack(spacing: 10) {
                    Image(systemName: iconForKind(p.kind))
                        .font(BrandFont.text(13)).foregroundColor(roseGold).frame(width: 18)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(p.title).font(BrandFont.text(12, .semibold))
                            .foregroundColor(darkNavy).lineLimit(1)
                        Text(p.summary).font(BrandFont.text(10)).foregroundColor(.secondary).lineLimit(1)
                    }
                    Spacer()
                    Button(action: { feed.dismiss(p) }) {
                        Image(systemName: "xmark").font(BrandFont.text(10, .bold))
                            .foregroundColor(.secondary)
                    }.buttonStyle(.plain).help("Dismiss")
                    Button(action: { openMain("home") }) {
                        Text("Review").font(BrandFont.text(10, .bold)).foregroundColor(.white)
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(roseGold).cornerRadius(6)
                    }.buttonStyle(.plain).help("Review and run in the ClipIR window")
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: cardRadius).fill(roseGold.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: cardRadius).stroke(roseGold.opacity(0.25), lineWidth: 1))
    }

    private func iconForKind(_ kind: String) -> String {
        switch kind {
        case "calendar_invite": return "calendar.badge.plus"
        case "draft_email": return "envelope"
        case "reminder": return "bell"
        default: return "sparkles"
        }
    }

    private let accentColors: [Color] = [
        Color(red: 0.40, green: 0.80, blue: 0.45),   // green
        Color(red: 0.92, green: 0.55, blue: 0.30),   // orange
        Color(red: 0.40, green: 0.65, blue: 0.95),   // blue
        Color(red: 0.95, green: 0.78, blue: 0.30),   // yellow
    ]

    /// "Recent" — the screenshot's list: recent activity with colored left-accent bars.
    private var recentCard: some View {
        let items = Array((feed.recall?.recent ?? []).prefix(5))
        return Group {
            if !items.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text("Recent")
                            .font(BrandFont.text(11, .semibold))
                            .foregroundColor(.secondary)
                            .textCase(.uppercase).tracking(0.5)
                        Spacer()
                    }
                    .padding(.bottom, 8)
                    ForEach(Array(items.enumerated()), id: \.offset) { idx, item in
                        HStack(spacing: 10) {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(accentColors[idx % accentColors.count])
                                .frame(width: 3, height: 30)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.what.isEmpty ? item.app : item.what)
                                    .font(BrandFont.text(12, .semibold))
                                    .foregroundColor(darkNavy).lineLimit(1)
                                Text(item.app)
                                    .font(BrandFont.text(10)).foregroundColor(.secondary).lineLimit(1)
                            }
                            Spacer()
                            Text(item.time)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(.secondary)
                        }
                        .padding(.vertical, 6)
                        if idx < items.count - 1 {
                            Divider().overlay(Color.white.opacity(0.06))
                        }
                    }
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: cardRadius).fill(Color.white.opacity(0.05)))
                .overlay(RoundedRectangle(cornerRadius: cardRadius).stroke(Color.white.opacity(0.08), lineWidth: 1))
            }
        }
    }

    // MARK: - ClipIR brand bar + command bar (new, purified composition)

    private var brandBar: some View {
        HStack(spacing: 8) {
            Button(action: { openWindow(id: "clipir-main") }) {
                HStack(spacing: 8) {
                    Image(systemName: "paperclip")
                        .font(BrandFont.text(14, .semibold))
                        .foregroundColor(roseGold)
                    (Text("Clip").foregroundColor(darkNavy) + Text("IR").foregroundColor(roseGold))
                        .font(BrandFont.text(16, .heavy))
                    Image(systemName: "arrow.up.forward.app")
                        .font(BrandFont.text(9, .semibold))
                        .foregroundColor(.secondary.opacity(0.7))
                }
            }
            .buttonStyle(.plain)
            .help("Open the full ClipIR window")
            Spacer()
            Group {
                if isRecording {
                    HStack(spacing: 5) {
                        Circle().fill(roseGold).frame(width: 7, height: 7)
                        Text(formattedElapsed)
                            .font(BrandFont.text(11, .semibold)).foregroundColor(.secondary)
                    }
                } else {
                    ActivityIndicator(mode: activityMode)
                }
            }
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(Capsule().fill(Color.white.opacity(0.07)))
        }
    }

    private var hasPermissionIssue: Bool {
        hasCompletedOnboarding && (!appState.accessibilityGranted || !appState.screenRecordingGranted)
    }

    private var permissionStrip: some View {
        Button(action: { repairPermissions() }) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(BrandFont.text(11)).foregroundColor(warmOrange)
                Text(permissionBannerText)
                    .font(BrandFont.text(11)).foregroundColor(.secondary).lineLimit(1)
                Spacer()
                Text("Fix").font(BrandFont.text(11, .bold)).foregroundColor(warmOrange)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 12).fill(warmOrange.opacity(0.10)))
        }
        .buttonStyle(.plain)
    }

    private var unconnectedAgentCount: Int {
        agentDetector.agents.filter { !$0.isConnected }.count
    }

    private var assistantsStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Your assistants")
                .font(BrandFont.text(10, .bold)).foregroundColor(.secondary)
                .textCase(.uppercase).tracking(0.5)
            ForEach(agentDetector.agents) { agent in
                HStack(spacing: 8) {
                    Image(systemName: agent.icon)
                        .font(BrandFont.text(12))
                        .foregroundColor(agent.isConnected ? .green : .secondary).frame(width: 18)
                    Text(agent.name).font(BrandFont.text(12)).foregroundColor(darkNavy)
                    Spacer()
                    if agent.isConnected {
                        Text("Connected").font(BrandFont.text(10)).foregroundColor(.green)
                    } else {
                        Button("Connect") { agentDetector.connect(agent) }
                            .font(BrandFont.text(10, .bold)).buttonStyle(.plain).foregroundColor(roseGold)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: cardRadius).fill(Color.white.opacity(0.05)))
    }

    private var captureToggle: some View {
        let observing = !appState.userStopped
        return Button(action: { toggleCapture(stopping: observing) }) {
            HStack(spacing: 8) {
                ActivityIndicator(mode: activityMode, showsLabel: false)
                Text(observing ? "Watching" : "Paused")
                    .font(BrandFont.text(13, .bold)).foregroundColor(.primary)
                Rectangle().fill(Color.white.opacity(0.12)).frame(width: 1, height: 14)
                HStack(spacing: 4) {
                    Image(systemName: observing ? "pause.fill" : "play.fill")
                        .font(BrandFont.text(9, .bold))
                    Text(observing ? "Pause" : "Resume").font(BrandFont.text(12, .semibold))
                }
                .foregroundColor(.secondary)
            }
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(Capsule().fill(Color.white.opacity(0.07)))
            .overlay(Capsule().stroke(Color.white.opacity(0.16), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help(observing ? "Pause ClipIR" : "Resume ClipIR")
    }

    /// Flip capture state instantly on the main thread, then run the blocking
    /// launchctl start/stop off-thread so the popover never freezes behind a spinner.
    private func toggleCapture(stopping: Bool) {
        appState.userStopped = stopping
        UserDefaults.standard.set(stopping, forKey: "observingPaused")
        DispatchQueue.global(qos: .userInitiated).async {
            if stopping {
                ServiceController.stopAll()
            } else {
                ServiceController.startAll()
            }
        }
    }

    private func commandIcon(_ icon: String, _ help: String, badge: Int = 0,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack(alignment: .topTrailing) {
                Image(systemName: icon)
                    .font(BrandFont.text(13, .medium))
                    .foregroundColor(darkNavy.opacity(0.85))
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Color.white.opacity(0.06)))
                if badge > 0 {
                    Circle().fill(roseGold).frame(width: 8, height: 8).offset(x: 1, y: -1)
                }
            }
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private var commandBar: some View {
        HStack(spacing: 8) {
            captureToggle
            Spacer()
            commandIcon("macwindow", "Open ClipIR window") { openMain("home") }
            commandIcon("record.circle", "Record a session") { showTitlePrompt = true }
            Menu {
                Button { openMain("workflows") } label: { Label("Routines", systemImage: "rectangle.stack") }
                Button { delegate.updaterController.checkForUpdates(nil) } label: { Label("Check for updates", systemImage: "arrow.down.circle") }
                if hasPermissionIssue {
                    Button { repairPermissions() } label: { Label("Fix setup", systemImage: "exclamationmark.triangle") }
                }
                Divider()
                Button(role: .destructive) { NSApplication.shared.terminate(nil) } label: { Label("Quit ClipIR", systemImage: "power") }
            } label: {
                Image(systemName: "ellipsis")
                    .font(BrandFont.text(14, .bold))
                    .foregroundColor(.secondary)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Color.white.opacity(0.06)))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 32)
        }
    }

    // MARK: - Status Header (legacy — retained, no longer composed into the view)

    private var statusHeader: some View {
        VStack(spacing: 0) {
        HStack(spacing: 10) {
            // Status indicator with thick border
            ZStack {
                Circle()
                    .fill(appState.health.color)
                    .frame(width: 28, height: 28)
                    .overlay(
                        Circle()
                            .stroke(darkNavy, lineWidth: 2)
                    )
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(statusTitle)
                    .font(BrandFont.text(14, .bold))
                    .foregroundColor(darkNavy)
                Text(statusSubtitle)
                    .font(BrandFont.text(11))
                    .foregroundColor(.secondary)
            }

            Spacer()

            // Setup needed indicator
            if !hasCompletedOnboarding || !appState.accessibilityGranted || !appState.screenRecordingGranted {
                Button(action: { delegate.showOnboarding() }) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(BrandFont.text(16))
                        .foregroundColor(warmOrange)
                }
                .buttonStyle(.plain)
                .help("Setup needed")
            }

            // Focal primary action — circular play/stop (screenshot-inspired).
            // Reflects a recording started anywhere (menu bar or chat), read from
            // the shared focus-session state.
            Button(action: {
                if isRecording { stopFocusSession() }               // this view's session
                else if appState.focusSessionActive { _ = ActionExecutor.stopRecording() }  // chat-started
                else { showTitlePrompt = true }
            }) {
                ZStack {
                    Circle()
                        .fill(recordingActive ? Color.red : roseGold)
                        .frame(width: 38, height: 38)
                        .shadow(color: roseGold.opacity(recordingActive ? 0 : 0.55), radius: 8, y: 2)
                    Image(systemName: recordingActive ? "stop.fill" : "play.fill")
                        .font(BrandFont.text(14, .bold))
                        .foregroundColor(.white)
                        .offset(x: recordingActive ? 0 : 1)
                }
            }
            .buttonStyle(.plain)
            .help(recordingActive ? "Stop recording" : "Record a focus session")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 16)
        .background(
            RoundedRectangle(cornerRadius: cardRadius)
                .fill(Color.white.opacity(0.07))
        )
        .overlay(
            RoundedRectangle(cornerRadius: cardRadius)
                .stroke(Color.white.opacity(0.10), lineWidth: 1)
        )
        .padding(.horizontal, 14)
        .padding(.top, 12)

        // Permission missing banner
        if hasCompletedOnboarding && (!appState.accessibilityGranted || !appState.screenRecordingGranted) {
            Button(action: { repairPermissions() }) {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(BrandFont.text(12))
                        .foregroundColor(warmOrange)
                    Text(permissionBannerText)
                        .font(BrandFont.text(11, .medium))
                        .foregroundColor(darkNavy.opacity(0.7))
                    Spacer()
                    Text("Fix")
                        .font(BrandFont.text(11, .bold))
                        .foregroundColor(warmOrange)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(warmOrange.opacity(0.08))
            }
            .buttonStyle(.plain)
        }
        } // VStack
    }

    /// Maps the live service/permission state onto the calm ActivityIndicator.
    private var activityMode: ActivityIndicator.Mode {
        // "Needs setup" means a real missing permission — nothing else.
        if !appState.accessibilityGranted || !appState.screenRecordingGranted { return .attention }
        if appState.userStopped { return .paused }
        // Watching is the steady state. We deliberately don't flip to "Thinking"
        // for the VLM backlog — that drains continuously and would stick forever.
        return .watching
    }

    private var statusTitle: String {
        if isRecording { return "Recording..." }
        if appState.userStopped { return "Paused" }
        // Derive title from actual daemon state, not combined health
        if appState.daemonRunning {
            return "Remembering"
        }
        if appState.workerRunning {
            return "Processing"
        }
        return "Offline"
    }

    private var statusSubtitle: String {
        if isRecording {
            return "\(focusSessionTitle) \u{00B7} \(formattedElapsed)"
        }
        if appState.userStopped { return "Tap to pick back up" }
        if appState.daemonRunning && appState.workerRunning {
            if appState.eventsToday > 0 {
                return "Keeping your context"
            }
            return "Ready when you are"
        }
        if appState.workerRunning && !appState.daemonRunning {
            return "Processing captured data"
        }
        if appState.daemonRunning && !appState.workerRunning {
            return "Capturing - worker starting"
        }
        return "Services not running"
    }

    private var permissionBannerText: String {
        if !appState.accessibilityGranted && !appState.screenRecordingGranted {
            return "Accessibility and Screen Recording not granted"
        }
        if !appState.accessibilityGranted {
            return "Accessibility not granted - observation may fail"
        }
        return "Screen Recording not granted - recordings may fail"
    }

    // MARK: - Today Card

    private var todayCard: some View {
        VStack(spacing: 8) {
            HStack {
                Text("Today")
                    .font(BrandFont.text(11, .semibold))
                    .foregroundColor(.secondary)
                    .textCase(.uppercase)
                    .tracking(0.5)
                Spacer()
            }

            HStack(spacing: 16) {
                TodayStat(
                    icon: "camera.viewfinder",
                    value: "\(appState.eventsToday)",
                    label: "Captured",
                    color: .blue
                )
                TodayStat(
                    icon: "doc.text",
                    value: "\(appState.sopsGenerated)",
                    label: "Learned",
                    color: .purple
                )
                if appState.sopAgentReadyCount > 0 {
                    TodayStat(
                        icon: "checkmark.shield",
                        value: "\(appState.sopAgentReadyCount)",
                        label: "Ready",
                        color: .green
                    )
                } else {
                    TodayStat(
                        icon: "hourglass",
                        value: "\(appState.vlmQueuePending)",
                        label: "Processing",
                        color: .orange
                    )
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: cardRadius)
                .fill(Color.white.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: cardRadius)
                .stroke(darkNavy.opacity(0.12), lineWidth: contraBorder)
        )
    }

    // MARK: - Attention Section

    private var hasAttentionItems: Bool {
        appState.sopDraftCount > 0
    }

    private var attentionSection: some View {
        VStack(spacing: 6) {
            // Drafts to review — opens Workflows where user can see details + approve
            if appState.sopDraftCount > 0 {
                Button(action: { openMain("workflows") }) {
                    HStack(spacing: 10) {
                        ZStack {
                            Circle()
                                .fill(warmOrange)
                                .frame(width: 30, height: 30)
                                .overlay(Circle().stroke(darkNavy, lineWidth: 1.5))
                            Image(systemName: "checkmark.rectangle.stack.fill")
                                .font(BrandFont.text(13))
                                .foregroundColor(.white)
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(appState.sopDraftCount) workflow\(appState.sopDraftCount == 1 ? "" : "s") to review")
                                .font(BrandFont.text(12, .bold))
                                .foregroundColor(darkNavy)
                            Text("Approve so your agents can use it")
                                .font(BrandFont.text(10))
                                .foregroundColor(.secondary)
                        }

                        Spacer()

                        Image(systemName: "chevron.right")
                            .font(BrandFont.text(10, .bold))
                            .foregroundColor(darkNavy)
                    }
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: cardRadius)
                            .fill(warmOrange.opacity(0.08))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: cardRadius)
                            .stroke(darkNavy.opacity(0.15), lineWidth: contraBorder)
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Record Section

    private var recordSection: some View {
        Group {
            if isRecording {
                // Active recording
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(Color.red)
                            .frame(width: 8, height: 8)
                            .opacity(pulsingOpacity)
                            .animation(
                                .easeInOut(duration: 0.8).repeatForever(autoreverses: true),
                                value: pulsingOpacity
                            )
                        Text(focusSessionTitle)
                            .font(BrandFont.text(12, .medium))
                            .lineLimit(1)
                        Spacer()
                        Text(formattedElapsed)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(.secondary)
                    }

                    Button(action: stopFocusSession) {
                        HStack {
                            Image(systemName: "stop.fill")
                                .font(BrandFont.text(10))
                            Text("Stop Recording")
                                .font(BrandFont.text(12, .medium))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(Color.red.opacity(0.1))
                        .foregroundColor(.red)
                        .cornerRadius(8)
                    }
                    .buttonStyle(.plain)
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: cardRadius)
                        .fill(Color.white.opacity(0.06))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: cardRadius)
                        .stroke(Color.red.opacity(0.25), lineWidth: 1)
                )
                .shadow(color: Color.red.opacity(0.04), radius: 8, y: 2)
            } else if showTitlePrompt {
                // Title input + optional Screen Recording gate
                VStack(alignment: .leading, spacing: 8) {
                    Text("What are you about to do?")
                        .font(BrandFont.text(12, .medium))

                    TextField("e.g. File expense report", text: $focusSessionTitle)
                        .textFieldStyle(.roundedBorder)
                        .font(BrandFont.text(12))

                    // Permission gate
                    if !appState.accessibilityGranted || !appState.screenRecordingGranted {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(BrandFont.text(10))
                                .foregroundColor(warmOrange)
                            Text(recordPermissionMessage)
                                .font(BrandFont.text(10))
                                .foregroundColor(warmOrange)
                        }
                        .padding(.top, 2)
                    }

                    HStack {
                        Button("Cancel") {
                            showTitlePrompt = false
                            focusSessionTitle = ""
                        }
                        .font(BrandFont.text(11))
                        .foregroundColor(.secondary)

                        Spacer()

                        if !appState.accessibilityGranted || !appState.screenRecordingGranted {
                            Button(action: { repairPermissions() }) {
                                Text("Grant Permission")
                                    .font(BrandFont.text(12, .medium))
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 6)
                                    .background(warmOrange)
                                    .foregroundColor(.white)
                                    .cornerRadius(6)
                            }
                        } else {
                            Button(action: { startFocusSession(title: focusSessionTitle) }) {
                                HStack(spacing: 4) {
                                    Image(systemName: "record.circle")
                                        .font(BrandFont.text(10))
                                    Text("Start")
                                        .font(BrandFont.text(12, .medium))
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 6)
                                .background(Color.red)
                                .foregroundColor(.white)
                                .cornerRadius(6)
                            }
                            .disabled(focusSessionTitle.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    }
                }
                .buttonStyle(.plain)
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: cardRadius)
                        .fill(Color.white.opacity(0.06))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: cardRadius)
                        .stroke((appState.screenRecordingGranted && appState.accessibilityGranted) ? darkNavy.opacity(0.12) : warmOrange.opacity(0.3), lineWidth: contraBorder)
                    )
            } else if appState.focusSessionProcessing {
                // Focus session stopped, worker is processing
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Remembering \"\(appState.focusSessionTitle)\"")
                            .font(BrandFont.text(12, .medium))
                            .lineLimit(1)
                        Text("Making sense of what you did — 2-5 min")
                            .font(BrandFont.text(10))
                            .foregroundColor(.secondary)
                    }

                    Spacer()
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: cardRadius)
                        .fill(Color.purple.opacity(0.04))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: cardRadius)
                        .stroke(Color.purple.opacity(0.15), lineWidth: 1)
                )
            } else {
                // Record button with idle pulse
                Button(action: { showTitlePrompt = true }) {
                    HStack(spacing: 8) {
                        ZStack {
                            // Pulse ring
                            Circle()
                                .fill(Color.red.opacity(0.15))
                                .frame(width: 24, height: 24)
                                .scaleEffect(idlePulse ? 1.4 : 1.0)
                                .opacity(idlePulse ? 0.0 : 0.5)

                            Image(systemName: "record.circle")
                                .font(BrandFont.text(15))
                                .foregroundColor(.red)
                        }
                        Text("Record a Focus Session")
                            .font(BrandFont.text(13, .medium))
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(BrandFont.text(10, .semibold))
                            .foregroundColor(.secondary)
                    }
                    .padding(12)
                    .background(
                        RoundedRectangle(cornerRadius: cardRadius)
                            .fill(Color.white.opacity(0.06))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: cardRadius)
                            .stroke(darkNavy.opacity(0.12), lineWidth: contraBorder)
                    )
                }
                .buttonStyle(.plain)
                .onAppear {
                    withAnimation(.easeInOut(duration: 2.0).repeatForever(autoreverses: false)) {
                        idlePulse = true
                    }
                }
            }
        }
    }

    // MARK: - Quick Links

    private var quickLinksGrid: some View {
        HStack(spacing: 6) {
            compactLink("Workflows", badge: appState.sopTotalCount) {
                openMain("workflows")
            }
            compactLink("Digest") {
                openMain("digest")
            }
            compactLink("FAQ") {
                openMain("help")
            }
        }
    }

    private func compactLink(_ label: String, badge: Int = 0, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(label)
                    .font(BrandFont.text(12, .medium))
                if badge > 0 {
                    Text("\(badge)")
                        .font(BrandFont.text(9, .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.secondary))
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.primary.opacity(0.04))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.primary.opacity(0.1), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Connected Agents

    private var agentsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Agents")
                .font(BrandFont.text(10, .bold))
                .foregroundColor(.secondary)
                .padding(.leading, 2)

            ForEach(agentDetector.agents) { agent in
                HStack(spacing: 8) {
                    Image(systemName: agent.icon)
                        .font(BrandFont.text(11))
                        .foregroundColor(agent.isConnected ? .green : .secondary)
                        .frame(width: 16)
                    Text(agent.name)
                        .font(BrandFont.text(12))
                    Spacer()
                    if agent.isConnected {
                        Text("Connected")
                            .font(BrandFont.text(10))
                            .foregroundColor(.green)
                    } else {
                        Button("Connect") {
                            agentDetector.connect(agent)
                        }
                        .font(BrandFont.text(10, .medium))
                        .buttonStyle(.plain)
                        .foregroundColor(roseGold)
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .padding(.top, 4)
    }

    // MARK: - Footer

    private var footerSection: some View {
        HStack(spacing: 0) {
            // Service toggle — based on user intent, not process state.
            // Daemon may be running for focus processing even when paused.
            if !appState.userStopped {
                Button(action: {
                    appState.userStopped = true
                    UserDefaults.standard.set(true, forKey: "observingPaused")
                    ServiceController.stopAll()
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: "eye.slash.fill")
                            .font(BrandFont.text(8))
                        Text("Pause")
                            .font(BrandFont.text(11))
                    }
                    .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
            } else if !appState.accessibilityGranted || !appState.screenRecordingGranted {
                Button(action: { repairPermissions() }) {
                    HStack(spacing: 4) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(BrandFont.text(8))
                        Text("Fix Setup")
                            .font(BrandFont.text(11))
                    }
                    .foregroundColor(warmOrange)
                }
                .buttonStyle(.plain)
            } else {
                Button(action: {
                    appState.userStopped = false
                    UserDefaults.standard.set(false, forKey: "observingPaused")
                    DispatchQueue.global(qos: .userInitiated).async {
                        ServiceController.startAll()
                    }
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: "eye.fill")
                            .font(BrandFont.text(8))
                        Text("Remember Me")
                            .font(BrandFont.text(11))
                    }
                    .foregroundColor(roseGold)
                }
                .buttonStyle(.plain)
            }

            Spacer()

            // Service pills (compact)
            HStack(spacing: 5) {
                serviceDot(running: appState.daemonRunning, label: "Daemon")
                serviceDot(running: appState.workerRunning, label: "Worker")
                serviceDot(running: appState.extensionConnected, label: "Extension")
            }

            Spacer()

            Button("Update") {
                delegate.updaterController.checkForUpdates(nil)
            }
            .font(BrandFont.text(11))
            .foregroundColor(.secondary)
            .buttonStyle(.plain)
            .padding(.trailing, 8)

            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
            .font(BrandFont.text(11))
            .foregroundColor(.secondary)
            .buttonStyle(.plain)
            .keyboardShortcut("q")
        }
        .padding(.top, 6)
        .padding(.horizontal, 2)
    }

    private func serviceDot(running: Bool, label: String) -> some View {
        Circle()
            .fill(running ? Color.green : Color.red.opacity(0.4))
            .frame(width: 6, height: 6)
            .help(label)
    }

    // MARK: - Focus Recording Helpers

    private var pulsingOpacity: Double {
        isRecording ? 0.3 : 1.0
    }

    private var formattedElapsed: String {
        let minutes = elapsedSeconds / 60
        let seconds = elapsedSeconds % 60
        return String(format: "%d:%02d", minutes, seconds)
    }

    private func syncFocusState() {
        if appState.focusSessionActive {
            isRecording = true
            focusSessionTitle = appState.focusSessionTitle
            focusSessionId = UUID(uuidString: appState.focusSessionId ?? "")
            if let startedStr = appState.focusSessionStartedAt {
                let fmt = ISO8601DateFormatter()
                if let restored = fmt.date(from: startedStr) {
                    recordingStartTime = restored
                    elapsedSeconds = Int(Date().timeIntervalSince(restored))
                    elapsedTimer?.invalidate()
                    elapsedTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { _ in
                        elapsedSeconds += 1
                    }
                }
            }
        }
    }

    private var recordPermissionMessage: String {
        if !appState.accessibilityGranted && !appState.screenRecordingGranted {
            return "Accessibility and Screen Recording are required"
        }
        if !appState.accessibilityGranted {
            return "Accessibility required for context capture"
        }
        return "Screen Recording required for context capture"
    }

    private func repairPermissions() {
        if !appState.accessibilityGranted {
            requestAccessibilityIfNeeded()
        } else if !appState.screenRecordingGranted {
            requestScreenRecordingIfNeeded()
        } else if !hasCompletedOnboarding {
            delegate.showOnboarding()
        }
    }

    private func requestAccessibilityIfNeeded() {
        Task {
            let granted = await PermissionChecker.requestAccessibilityAndOpenSettingsIfNeeded()
            appState.accessibilityGranted = granted
            openedPermissionSettings = granted ? nil : .accessibility
        }
    }

    /// Request Screen Recording from the app principal, then open Settings if
    /// the user explicitly asks for a manual fallback.
    private func requestScreenRecordingIfNeeded() {
        Task {
            // Register ClipIR with TCC (so it appears in the list), then open the
            // Screen Recording pane directly. Detection uses a real capture, since
            // CGPreflightScreenCaptureAccess caches false until relaunch.
            await ServiceController.prepareForAppOwnedPermissionRequestAsync()
            _ = await ScreenCaptureService().captureMainDisplay()
            PermissionChecker.openScreenRecordingSettings()
            let status = await PermissionChecker.resolveScreenRecordingStatus(
                timeoutNanoseconds: 1_500_000_000
            )
            appState.screenRecordingGranted = status.granted
            screenRecordingNeedsManualSettings = !status.granted
            openedPermissionSettings = status.granted ? nil : .screenRecording
        }
    }

    private func refreshScreenRecordingGrant() async -> Bool {
        let status = await PermissionChecker.resolveScreenRecordingStatus(
            timeoutNanoseconds: 5_000_000_000
        )
        return status.granted
    }

    private func startFocusSession(title: String) {
        // Remember user's paused state so we restore it after recording
        wasPausedBeforeFocus = appState.userStopped

        let sessionId = UUID()

        // Write focus signal BEFORE starting daemon so it picks up the
        // session on its first event loop iteration — no missed events.
        let signal: [String: Any] = [
            "session_id": sessionId.uuidString,
            "title": title,
            "started_at": ISO8601DateFormatter().string(from: Date()),
            "status": "recording"
        ]
        writeFocusSignalFile(signal)

        // Always ensure daemon is running (startDaemon is a no-op if already alive)
        // Then resume capture in case daemon was paused.
        DispatchQueue.global(qos: .userInitiated).async {
            ServiceController.startDaemon()
            // Give the daemon a moment to bind its control socket
            Thread.sleep(forTimeInterval: 0.5)
            // Resume capture so the observer loop emits events during recording,
            // even if the user was previously paused.
            Task { @MainActor in
                let client = CaptureAgentClient()
                let _ = await client.resumeCapture()
            }
        }

        focusSessionId = sessionId
        focusSessionTitle = title
        recordingStartTime = Date()
        isRecording = true
        showTitlePrompt = false
        elapsedSeconds = 0

        elapsedTimer?.invalidate()
        elapsedTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { _ in
            elapsedSeconds += 1
        }
    }

    private func stopFocusSession() {
        guard let sessionId = focusSessionId else { return }

        var startedAt: String
        if let startTime = recordingStartTime {
            startedAt = ISO8601DateFormatter().string(from: startTime)
        } else if let existing = readExistingSignalStartedAt() {
            startedAt = existing
        } else {
            startedAt = ISO8601DateFormatter().string(from: Date())
        }

        let signal: [String: Any] = [
            "session_id": sessionId.uuidString,
            "title": focusSessionTitle,
            "started_at": startedAt,
            "status": "stopped"
        ]
        writeFocusSignalFile(signal)

        // Start worker to process the session.
        // If user was paused before recording, send pause_capture to the
        // daemon so it stays alive (future recordings need it) but stops
        // emitting passive events.  If user was observing, keep capturing.
        let restorePaused = wasPausedBeforeFocus
        DispatchQueue.global(qos: .userInitiated).async {
            ServiceController.startWorker()

            if restorePaused {
                // User was paused — tell daemon to pause capture instead
                // of killing it.  The daemon stays alive for future focus
                // recordings but emits zero passive events.
                Task { @MainActor in
                    let client = CaptureAgentClient()
                    let _ = await client.pauseCapture()
                }
                DispatchQueue.main.async {
                    self.appState.userStopped = true
                    UserDefaults.standard.set(true, forKey: "observingPaused")
                }
            }
        }

        elapsedTimer?.invalidate()
        elapsedTimer = nil
        isRecording = false

        // Show "Analyzing..." immediately so the user knows it's working
        appState.focusSessionProcessing = true
        appState.focusSessionTitle = focusSessionTitle

        focusSessionId = nil
        recordingStartTime = nil
        focusSessionTitle = ""
        elapsedSeconds = 0
    }

    private func writeFocusSignalFile(_ signal: [String: Any]) {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let dir = home.appendingPathComponent("Library/Application Support/clipir")
        let target = dir.appendingPathComponent("focus-session.json")
        let tmp = dir.appendingPathComponent(".focus-session.json.tmp")

        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let data = try JSONSerialization.data(withJSONObject: signal, options: .prettyPrinted)
            try data.write(to: tmp, options: .atomic)
            if FileManager.default.fileExists(atPath: target.path) {
                try FileManager.default.removeItem(at: target)
            }
            try FileManager.default.moveItem(at: tmp, to: target)
        } catch {
            print("Failed to write focus-session.json: \(error)")
        }
    }

    private func readExistingSignalStartedAt() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let path = home.appendingPathComponent(
            "Library/Application Support/clipir/focus-session.json"
        )
        guard let data = try? Data(contentsOf: path),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let startedAt = json["started_at"] as? String else {
            return nil
        }
        return startedAt
    }

    private static let windowIdToTitle: [String: String] = [
        "workflows": "Workflows",
        "daily-digest": "Daily Digest",
        "micro-review": "Review Queue",
        "faq": "FAQ",
    ]

    /// Open the single ClipIR hub window and navigate it to a sidebar section,
    /// so menu-bar items land in the main view instead of separate windows.
    private func openMain(_ section: String) {
        appState.requestedSection = section
        NSApp.setActivationPolicy(.regular)
        openWindow(id: "clipir-main")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            NSApp.activate(ignoringOtherApps: true)
            NSApp.windows.first { $0.identifier?.rawValue == "clipir-main" }?
                .makeKeyAndOrderFront(nil)
        }
    }

    private func openAndActivate(_ windowId: String) {
        NSApp.setActivationPolicy(.regular)
        openWindow(id: windowId)
        let targetTitle = Self.windowIdToTitle[windowId]
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            NSApp.activate(ignoringOtherApps: true)
            // Bring the specific requested window to front, not just any app window
            if let targetTitle {
                for window in NSApp.windows where window.title == targetTitle {
                    window.makeKeyAndOrderFront(nil)
                    window.orderFrontRegardless()
                    return
                }
            }
            // Fallback: bring any known window to front
            let knownTitles: Set<String> = Set(Self.windowIdToTitle.values)
            for window in NSApp.windows where knownTitles.contains(window.title) {
                window.makeKeyAndOrderFront(nil)
                window.orderFrontRegardless()
                break
            }
        }
    }

    private func openConfig() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let configPath = home
            .appendingPathComponent("Library/Application Support/clipir/config.toml")
        NSWorkspace.shared.open(configPath)
    }
}

// MARK: - Components

struct TodayStat: View {
    let icon: String
    let value: String
    let label: String
    var color: Color = .primary

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: icon)
                .font(BrandFont.text(14))
                .foregroundColor(color)
            Text(value)
                .font(BrandFont.text(16, .bold))
            Text(label)
                .font(BrandFont.text(9))
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

struct QuickLink: View {
    let icon: String
    let label: String
    var badge: Int = 0
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(BrandFont.text(11))
                    .foregroundColor(.secondary)
                Text(label)
                    .font(BrandFont.text(11))
                if badge > 0 {
                    Spacer()
                    Text("\(badge)")
                        .font(BrandFont.text(9, .semibold))
                        .foregroundColor(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(isHovered ? Color.primary.opacity(0.06) : Color.primary.opacity(0.03))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.primary.opacity(0.06), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
