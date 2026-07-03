import SwiftUI
import AppKit

/// The full ClipIR window — a sidebar shell (à la the Claude Code app) that
/// hosts every destination in one place: Home (recall + suggestions + recent),
/// Workflows, Daily Digest, Review Queue, and Help. The menu-bar popover is the
/// collapsed form of the Home pane; this window is where you actually navigate.
///
/// Each non-Home pane reuses the existing, working feature view verbatim, so the
/// navigation is new but the underlying screens are untouched.
struct MainWindowView: View {
    @EnvironmentObject var appState: AppState
    @StateObject private var feed = ContextFeed()
    @StateObject private var chat = ChatModel()
    @State private var chatInput = ""
    @State private var showChatHistory = false
    @State private var section: Section = .home
    @State private var reviewing: Proposal?

    // MARK: Brand tokens
    private let roseGold = Color(red: 0.83, green: 0.60, blue: 0.43)
    private let cardFill = Color.white.opacity(0.05)
    private let cardStroke = Color.white.opacity(0.08)
    private let accents: [Color] = [
        Color(red: 0.40, green: 0.80, blue: 0.45),
        Color(red: 0.92, green: 0.55, blue: 0.30),
        Color(red: 0.40, green: 0.65, blue: 0.95),
        Color(red: 0.95, green: 0.78, blue: 0.30),
    ]

    /// Sidebar destinations.
    enum Section: String, CaseIterable, Identifiable {
        case home, workflows, digest, review, data, settings, help
        var id: String { rawValue }
        var title: String {
            switch self {
            case .home: return "Home"
            case .workflows: return "Routines"
            case .digest: return "Recap"
            case .review: return "Drafts"
            case .data: return "Your Data"
            case .settings: return "Settings"
            case .help: return "Help"
            }
        }
        var icon: String {
            switch self {
            case .home: return "house"
            case .workflows: return "list.bullet.rectangle"
            case .digest: return "newspaper"
            case .review: return "tray.full"
            case .data: return "externaldrive"
            case .settings: return "gearshape"
            case .help: return "questionmark.circle"
            }
        }
    }

    /// Maps the live service/permission state onto the calm ActivityIndicator.
    private var activityMode: ActivityIndicator.Mode {
        if !appState.accessibilityGranted || !appState.screenRecordingGranted { return .attention }
        if appState.userStopped { return .paused }
        // Steady state is "Watching"; the VLM backlog drains continuously so we
        // don't stick on "Thinking".
        return .watching
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider().overlay(Color.white.opacity(0.07))
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 880, idealWidth: 1000, minHeight: 560, idealHeight: 700)
        .background(
            LinearGradient(
                colors: [
                    Color(red: 0.17, green: 0.14, blue: 0.15),
                    Color(red: 0.10, green: 0.09, blue: 0.09),
                    Color(red: 0.06, green: 0.055, blue: 0.06),
                ],
                startPoint: .topLeading, endPoint: .bottom
            ).ignoresSafeArea()
        )
        .preferredColorScheme(.dark)
        .environment(\.colorScheme, .dark)
        .onAppear {
            appState.refreshStatus(); feed.refresh()
            if let s = Section(rawValue: appState.requestedSection) { section = s }
            // Menu-bar apps are accessories; bring this window (and the app) to
            // the foreground so it doesn't open behind everything else.
            NSApp.activate(ignoringOtherApps: true)
            DispatchQueue.main.async {
                NSApp.windows.first { $0.identifier?.rawValue == "clipir-main" }?
                    .makeKeyAndOrderFront(nil)
            }
        }
        .onChange(of: appState.requestedSection) { newValue in
            if let s = Section(rawValue: newValue) { withAnimation { section = s } }
        }
    }

    // MARK: - Sidebar
    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Brand
            HStack(spacing: 9) {
                Image(systemName: "paperclip")
                    .font(BrandFont.text(18, .semibold)).foregroundColor(roseGold)
                (Text("Clip").foregroundColor(.primary) + Text("IR").foregroundColor(roseGold))
                    .font(BrandFont.text(20, .heavy))
            }
            .padding(.horizontal, 18).padding(.top, 20).padding(.bottom, 2)
            Text("Context, clipped.")
                .font(BrandFont.text(11)).foregroundColor(.secondary)
                .padding(.horizontal, 18).padding(.bottom, 18)

            // Nav
            VStack(spacing: 3) {
                ForEach(Section.allCases) { item in
                    navRow(item)
                }
            }
            .padding(.horizontal, 10)

            Spacer(minLength: 12)

            // Footer: live status
            Divider().overlay(Color.white.opacity(0.06)).padding(.horizontal, 12)
            HStack(spacing: 8) {
                ActivityIndicator(mode: activityMode)
                Spacer()
            }
            .padding(.horizontal, 18).padding(.vertical, 14)
        }
        .frame(width: 216)
        .background(Color.black.opacity(0.22).ignoresSafeArea())
    }

    private func navRow(_ item: Section) -> some View {
        let selected = section == item
        return Button(action: { section = item }) {
            HStack(spacing: 11) {
                Image(systemName: item.icon)
                    .font(BrandFont.text(14, .semibold))
                    .foregroundColor(selected ? roseGold : .secondary)
                    .frame(width: 20)
                Text(item.title)
                    .font(.system(size: 13.5, weight: selected ? .bold : .medium, design: .rounded))
                    .foregroundColor(selected ? .primary : .secondary)
                Spacer()
                if item == .review && appState.sopDraftCount > 0 {
                    Text("\(appState.sopDraftCount)")
                        .font(BrandFont.text(11, .bold)).foregroundColor(.white)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Capsule().fill(roseGold))
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(selected ? roseGold.opacity(0.14) : Color.clear)
            )
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    // MARK: - Content
    @ViewBuilder
    private var content: some View {
        switch section {
        case .home: homePane
        case .workflows: WorkflowInboxView()
        case .digest: DailyDigestView()
        case .review: MicroReviewView()
        case .data: YourDataView()
        case .settings: SettingsView()
        case .help: FAQView()
        }
    }

    // MARK: - Home pane (recall + suggestions + recent)
    // MARK: - Home = chat with the watching assistant

    private var homePane: some View {
        VStack(spacing: 0) {
            recallBanner
            if !feed.proposals.isEmpty {
                suggestions
                    .padding(.horizontal, 16).padding(.top, 10)
            }
            HStack(spacing: 14) {
                Button(action: { showChatHistory = true }) {
                    Label("History", systemImage: "clock.arrow.circlepath")
                        .font(BrandFont.text(11, .semibold)).foregroundColor(.secondary)
                }.buttonStyle(.plain)
                Spacer()
                Button(action: { chat.newConversation() }) {
                    Label("New chat", systemImage: "square.and.pencil")
                        .font(BrandFont.text(11, .semibold)).foregroundColor(.secondary)
                }.buttonStyle(.plain).disabled(chat.messages.isEmpty)
            }
            .padding(.horizontal, 18).padding(.top, 8)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if chat.messages.isEmpty { chatGreeting }
                        ForEach(chat.messages) { chatBubble($0) }
                        if chat.sending { typingBubble }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .padding(.horizontal, 20).padding(.vertical, 18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: chat.messages.count) { _ in
                    withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
                }
            }
            chatInputBar
        }
        .sheet(isPresented: $showChatHistory) { chatHistorySheet }
        .sheet(item: $chat.pendingAction) { p in
            ActionReviewSheet(proposal: p) { _ in }
        }
    }

    private var chatHistorySheet: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Chat history").font(BrandFont.text(16, .heavy)).foregroundColor(.primary)
                Spacer()
                if !chat.conversations.isEmpty {
                    Button("Clear all") { chat.clearHistory() }
                        .buttonStyle(.plain).font(BrandFont.text(12, .semibold)).foregroundColor(.red)
                }
                Button("Done") { showChatHistory = false }
                    .buttonStyle(.plain).font(BrandFont.text(12, .bold)).foregroundColor(roseGold)
                    .padding(.leading, 12)
            }
            .padding(16)
            Divider().overlay(Color.white.opacity(0.08))
            if chat.conversations.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "clock.arrow.circlepath").font(.system(size: 28)).foregroundColor(.secondary)
                    Text("No past conversations yet.").font(BrandFont.text(13)).foregroundColor(.secondary)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(chat.conversations) { conv in
                            HStack(spacing: 10) {
                                Button(action: { chat.resume(conv); showChatHistory = false }) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(conv.title).font(BrandFont.text(13, .semibold))
                                            .foregroundColor(.primary).lineLimit(1)
                                        Text("\(conv.messages.count) messages · \(conv.updatedAt.formatted(date: .abbreviated, time: .shortened))")
                                            .font(BrandFont.text(11)).foregroundColor(.secondary)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                Button(action: { chat.delete(conv) }) {
                                    Image(systemName: "trash").font(.system(size: 12)).foregroundColor(.secondary)
                                }.buttonStyle(.plain)
                            }
                            .padding(12)
                            .background(RoundedRectangle(cornerRadius: 12).fill(cardFill))
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(cardStroke, lineWidth: 1))
                        }
                    }
                    .padding(16)
                }
            }
        }
        .frame(width: 420, height: 480)
        .background(
            LinearGradient(colors: [
                Color(red: 0.13, green: 0.11, blue: 0.12),
                Color(red: 0.08, green: 0.075, blue: 0.08)],
                startPoint: .top, endPoint: .bottom).ignoresSafeArea()
        )
        .preferredColorScheme(.dark).environment(\.colorScheme, .dark)
    }

    private var recallSummaryShort: String {
        if let r = feed.recall {
            if r.grounded, !r.summary.isEmpty { return r.summary }
            if let first = r.recent?.first {
                let what = first.what.isEmpty ? first.app : first.what
                if !what.isEmpty { return what }
            }
        }
        return "Tap to recap what you were doing and what's next."
    }

    private var recallBanner: some View {
        Button(action: askRecall) {
            HStack(spacing: 11) {
                Image(systemName: "arrow.uturn.backward.circle.fill")
                    .font(.system(size: 18)).foregroundColor(roseGold)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Pick up where you left off")
                        .font(BrandFont.text(13, .bold)).foregroundColor(.primary)
                    Text(recallSummaryShort)
                        .font(BrandFont.text(12)).foregroundColor(.secondary).lineLimit(1)
                }
                Spacer()
                HStack(spacing: 5) {
                    Text("Recap")
                        .font(BrandFont.text(12, .bold)).foregroundColor(roseGold)
                    Image(systemName: "arrow.right")
                        .font(.system(size: 11, weight: .bold)).foregroundColor(roseGold)
                }
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(Capsule().fill(roseGold.opacity(0.16)))
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 14).fill(roseGold.opacity(0.10)))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(roseGold.opacity(0.25), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .padding([.horizontal, .top], 16)
    }

    private var chatGreeting: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                assistantAvatar
                Text("I've been watching your work. Ask where you left off, or tell me to do something: open apps and files, search your files, draft an email or calendar invite, take a screenshot, set a timer, control music, and more.")
                    .font(BrandFont.text(14)).foregroundColor(.primary.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(13)
                    .background(RoundedRectangle(cornerRadius: 16).fill(cardFill))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(cardStroke, lineWidth: 1))
                Spacer(minLength: 40)
            }
            exampleChips
        }
    }

    private let exampleCommands = [
        "Where did I leave off?",
        "Find PDF files over 10 MB",
        "Take a screenshot",
        "Set a timer for 10 minutes",
        "Open Safari",
        "What's on my clipboard?",
    ]

    private var exampleChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(exampleCommands, id: \.self) { ex in
                    Button(action: { if !chat.sending { chat.send(ex) } }) {
                        Text(ex).font(BrandFont.text(12, .medium)).foregroundColor(roseGold)
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(Capsule().fill(roseGold.opacity(0.12)))
                            .overlay(Capsule().stroke(roseGold.opacity(0.25), lineWidth: 1))
                    }.buttonStyle(.plain)
                }
            }
            .padding(.leading, 38)
        }
    }

    private var assistantAvatar: some View {
        ZStack {
            Circle().fill(roseGold.opacity(0.16)).frame(width: 28, height: 28)
            Image(systemName: "paperclip").font(.system(size: 13, weight: .semibold)).foregroundColor(roseGold)
        }
    }

    private func chatBubble(_ msg: ChatModel.Message) -> some View {
        let isUser = msg.role == "user"
        return HStack(alignment: .top, spacing: 10) {
            if isUser { Spacer(minLength: 40) } else { assistantAvatar }
            Text(msg.text)
                .font(BrandFont.text(14))
                .foregroundColor(isUser ? .white : .primary.opacity(0.92))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .padding(13)
                .background(RoundedRectangle(cornerRadius: 16)
                    .fill(isUser ? roseGold : cardFill))
                .overlay(RoundedRectangle(cornerRadius: 16)
                    .stroke(isUser ? Color.clear : cardStroke, lineWidth: 1))
            if !isUser { Spacer(minLength: 40) }
        }
    }

    private var typingBubble: some View {
        HStack(spacing: 10) {
            assistantAvatar
            ActivityIndicator(mode: .thinking, showsLabel: false)
                .padding(.horizontal, 14).padding(.vertical, 12)
                .background(RoundedRectangle(cornerRadius: 16).fill(cardFill))
            Spacer(minLength: 40)
        }
    }

    private var chatInputBar: some View {
        HStack(alignment: .bottom, spacing: 10) {
            TextField("Tell ClipIR what to do…", text: $chatInput, axis: .vertical)
                .textFieldStyle(.plain).font(BrandFont.text(14)).foregroundColor(.primary)
                .lineLimit(1...5)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 18).fill(cardFill))
                .overlay(RoundedRectangle(cornerRadius: 18).stroke(cardStroke, lineWidth: 1))
                .onSubmit(sendChat)
            Button(action: sendChat) {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 30))
                    .foregroundColor(canSend ? roseGold : Color.white.opacity(0.2))
            }
            .buttonStyle(.plain).disabled(!canSend)
        }
        .padding(16)
        .background(Color.black.opacity(0.18))
    }

    private var canSend: Bool {
        !chatInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !chat.sending
    }

    private func sendChat() {
        guard canSend else { return }
        chat.send(chatInput)
        chatInput = ""
    }

    /// The recall recap, already pre-baked by the worker, formatted as a chat
    /// message. Empty when there's nothing grounded to show.
    private func recallRecapText() -> String {
        guard let r = feed.recall else { return "" }
        var parts: [String] = []
        if r.grounded, !r.summary.isEmpty {
            parts.append(r.summary)
        } else if let first = r.recent?.first {
            let what = first.what.isEmpty ? first.app : first.what
            if !what.isEmpty { parts.append("Last I saw, you were on \(what).") }
        }
        if !r.resume_hint.isEmpty { parts.append("A good next step: \(r.resume_hint)") }
        if !r.who.isEmpty { parts.append("People involved: \(r.who.prefix(4).joined(separator: ", ")).") }
        return parts.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Tapping "Pick up where you left off" should feel instant: the worker has
    /// already pre-baked the recap, so drop it straight into the chat instead of
    /// waiting on a fresh model round-trip. Fall back to asking the model live
    /// only when nothing has been baked yet.
    private func askRecall() {
        guard !chat.sending else { return }
        let recap = recallRecapText()
        if recap.isEmpty {
            chat.send("Where did I leave off, and what should I do next?")
        } else {
            chat.showAssistant(recap + "\n\nWant me to act on any of this?")
        }
    }

    // MARK: - Hero recall
    private var heroRecall: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.uturn.backward.circle.fill")
                    .font(BrandFont.text(18)).foregroundColor(roseGold)
                Text("Pick up where you left off")
                    .font(BrandFont.text(17, .bold)).foregroundColor(.primary)
                Spacer()
                if feed.loading { ProgressView().controlSize(.small) }
            }
            if let r = feed.recall, r.grounded, !r.summary.isEmpty {
                Text(r.summary)
                    .font(BrandFont.text(15)).foregroundColor(.primary.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
                if !r.resume_hint.isEmpty {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "arrow.right.circle.fill")
                            .font(BrandFont.text(14)).foregroundColor(roseGold)
                        Text(r.resume_hint)
                            .font(BrandFont.text(14, .medium)).foregroundColor(.primary)
                    }
                    .padding(.top, 2)
                }
                if !r.who.isEmpty {
                    Label("With \(r.who.joined(separator: ", "))", systemImage: "person.2")
                        .font(BrandFont.text(12)).foregroundColor(.secondary)
                }
            } else {
                Text(feed.loading
                     ? "Catching up on your context…"
                     : "Nothing to pick up yet — ClipIR is still learning your day.")
                    .font(BrandFont.text(14)).foregroundColor(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .background(RoundedRectangle(cornerRadius: 20).fill(cardFill))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(cardStroke, lineWidth: 1))
    }

    // MARK: - Suggestions
    private var suggestions: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Suggestions", systemImage: "sparkles")
                .font(BrandFont.text(14, .bold)).foregroundColor(.primary)
            ForEach(feed.proposals) { p in
                HStack(spacing: 12) {
                    Image(systemName: icon(p.kind)).font(BrandFont.text(15)).foregroundColor(roseGold).frame(width: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(p.title).font(BrandFont.text(14, .semibold)).foregroundColor(.primary)
                        Text(p.summary).font(BrandFont.text(12)).foregroundColor(.secondary)
                    }
                    Spacer()
                    Button("Dismiss") { feed.dismiss(p) }
                        .font(BrandFont.text(12)).buttonStyle(.plain).foregroundColor(.secondary)
                    Button("Review") { reviewing = p }
                        .font(BrandFont.text(12, .bold)).buttonStyle(.plain).foregroundColor(.white)
                        .padding(.horizontal, 12).padding(.vertical, 6).background(Capsule().fill(roseGold))
                }
                .padding(.vertical, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 18).fill(roseGold.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(roseGold.opacity(0.25), lineWidth: 1))
        .sheet(item: $reviewing) { p in
            ActionReviewSheet(proposal: p) { feed.approve($0) }
        }
    }

    // MARK: - Recent timeline
    private var recentTimeline: some View {
        let items = feed.recall?.recent ?? []
        return VStack(alignment: .leading, spacing: 10) {
            Text("RECENT")
                .font(BrandFont.text(11, .bold)).foregroundColor(.secondary).tracking(1)
            if items.isEmpty {
                Text("Your timeline fills in as ClipIR remembers your work.")
                    .font(BrandFont.text(13)).foregroundColor(.secondary).padding(.vertical, 8)
            } else {
                ForEach(Array(items.enumerated()), id: \.offset) { idx, item in
                    HStack(spacing: 12) {
                        RoundedRectangle(cornerRadius: 2).fill(accents[idx % accents.count]).frame(width: 3, height: 34)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.what.isEmpty ? item.app : item.what)
                                .font(BrandFont.text(14, .semibold)).foregroundColor(.primary).lineLimit(1)
                            Text(item.app).font(BrandFont.text(12)).foregroundColor(.secondary)
                        }
                        Spacer()
                        Text(item.time).font(.system(size: 13, design: .monospaced)).foregroundColor(.secondary)
                    }
                    .padding(.vertical, 6)
                    if idx < items.count - 1 { Divider().overlay(Color.white.opacity(0.06)) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 18).fill(cardFill))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(cardStroke, lineWidth: 1))
    }

    private func icon(_ kind: String) -> String {
        switch kind {
        case "calendar_invite": return "calendar.badge.plus"
        case "draft_email": return "envelope"
        case "reminder": return "bell"
        default: return "sparkles"
        }
    }
}
