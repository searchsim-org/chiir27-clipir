import Foundation

/// Drives the Home chat and keeps a persisted history of conversations the user
/// can browse, continue, or delete. The local model (worker :9477 /chat) replies,
/// grounded in recent context.
@MainActor
final class ChatModel: ObservableObject {
    struct Message: Identifiable, Codable, Equatable {
        var id = UUID()
        let role: String   // "user" | "assistant"
        var text: String
    }

    struct Conversation: Identifiable, Codable, Equatable {
        var id = UUID()
        var title: String
        var messages: [Message]
        var updatedAt: Date
    }

    @Published var messages: [Message] = []
    @Published var sending = false
    @Published var conversations: [Conversation] = []   // history, most recent first
    /// Set when a chat command produced a calendar/email/reminder action that
    /// needs the review sheet. The view observes this and presents it.
    @Published var pendingAction: Proposal?

    private var currentId = UUID()
    private let host = "http://127.0.0.1:9477"

    private var storeURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/clipir/chats.json")
    }

    init() { loadFromDisk() }

    // MARK: Sending

    func send(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !sending else { return }
        messages.append(Message(role: "user", text: t))
        if messages.count > 60 { messages.removeFirst(messages.count - 60) }
        sending = true
        let history = messages.dropLast().suffix(6).map { ["role": $0.role, "text": $0.text] }
        Task { await post(message: t, history: history) }
    }

    private func post(message: String, history: [[String: String]]) async {
        defer { sending = false }
        guard let url = URL(string: "\(host)/chat") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 180
        req.httpBody = try? JSONSerialization.data(
            withJSONObject: ["message": message, "history": history])
        do {
            let (data, _) = try await URLSession.shared.data(for: req)
            let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            let reply = (obj?["reply"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let reply, !reply.isEmpty {
                messages.append(Message(role: "assistant", text: reply))
            }
            var didAction = false
            if let action = obj?["action"] as? [String: Any] {
                didAction = true
                await handle(action: action)
            }
            // Only fall back to a placeholder if there was neither a reply nor an action.
            if (reply == nil || reply!.isEmpty) && !didAction {
                messages.append(Message(role: "assistant",
                    text: "I couldn't put together a reply just now. Try again in a moment."))
            }
        } catch {
            messages.append(Message(role: "assistant",
                text: "I can't reach the local assistant. Make sure ClipIR is Watching so the worker is running."))
        }
        saveCurrent()
    }

    /// Carry out an action the chat command produced. "open" runs immediately
    /// (low-risk, the user typed it); calendar/email/reminder go through the
    /// review sheet so the user confirms before anything is created or sent.
    private func handle(action: [String: Any]) async {
        let kind = action["kind"] as? String ?? ""
        if kind == "open" {
            let target = action["target"] as? String ?? ""
            let outcome = ActionExecutor.openTarget(target)
            messages.append(Message(role: "assistant", text: outcome.message))
            return
        }
        if kind == "web_search" {
            let outcome = ActionExecutor.webSearch(action["query"] as? String ?? "")
            messages.append(Message(role: "assistant", text: outcome.message))
            return
        }
        if kind == "screenshot" {
            messages.append(Message(role: "assistant", text: ActionExecutor.takeScreenshot().message))
            return
        }
        if kind == "lock" {
            messages.append(Message(role: "assistant", text: ActionExecutor.sleepDisplay().message))
            return
        }
        if kind == "quit_app" {
            let outcome = ActionExecutor.quitApp(action["target"] as? String ?? "")
            messages.append(Message(role: "assistant", text: outcome.message))
            return
        }
        if kind == "volume" {
            let outcome = ActionExecutor.setVolume(op: action["op"] as? String ?? "set",
                                                   value: (action["value"] as? NSNumber)?.intValue)
            messages.append(Message(role: "assistant", text: outcome.message)); return
        }
        if kind == "media" {
            messages.append(Message(role: "assistant",
                text: ActionExecutor.mediaControl(action["op"] as? String ?? "playpause").message)); return
        }
        if kind == "appearance" {
            messages.append(Message(role: "assistant",
                text: ActionExecutor.setAppearance(action["mode"] as? String ?? "toggle").message)); return
        }
        if kind == "new_note" {
            messages.append(Message(role: "assistant",
                text: ActionExecutor.newNote(action["text"] as? String ?? "").message)); return
        }
        if kind == "new_folder" {
            let outcome = ActionExecutor.newFolder(name: action["name"] as? String ?? "New Folder",
                                                   scope: action["scope"] as? String)
            messages.append(Message(role: "assistant", text: outcome.message)); return
        }
        if kind == "reveal_named" {
            messages.append(Message(role: "assistant",
                text: ActionExecutor.revealNamed(action["target"] as? String ?? "").message)); return
        }
        if kind == "clipboard" {
            let op = action["op"] as? String ?? "read"
            let outcome = op == "copy"
                ? ActionExecutor.copyToClipboard(action["text"] as? String ?? "")
                : ActionExecutor.readClipboard()
            messages.append(Message(role: "assistant", text: outcome.message)); return
        }
        if kind == "empty_trash" {
            messages.append(Message(role: "assistant", text: ActionExecutor.emptyTrash().message)); return
        }
        if kind == "timer" {
            let outcome = ActionExecutor.setTimer(
                seconds: (action["seconds"] as? NSNumber)?.intValue ?? 0,
                label: action["label"] as? String ?? "")
            messages.append(Message(role: "assistant", text: outcome.message)); return
        }
        if kind == "recording" {
            let op = action["op"] as? String ?? "start"
            let outcome = op == "stop"
                ? ActionExecutor.stopRecording()
                : ActionExecutor.startRecording(title: action["title"] as? String ?? "")
            messages.append(Message(role: "assistant", text: outcome.message)); return
        }
        if kind == "search" {
            let desc = action["describe"] as? String ?? "files"
            let hits = ActionExecutor.searchFiles(
                ext: action["ext"] as? String,
                category: action["category"] as? String,
                minBytes: (action["min"] as? NSNumber)?.int64Value,
                maxBytes: (action["max"] as? NSNumber)?.int64Value,
                scope: action["scope"] as? String,
                name: action["name"] as? String,
                modifiedAfter: action["modified"] as? String)
            if hits.isEmpty {
                messages.append(Message(role: "assistant", text: "I didn't find any \(desc)."))
            } else {
                let list = hits.prefix(12)
                    .map { "• \($0.url.lastPathComponent)  (\(ActionExecutor.humanSize($0.size)))" }
                    .joined(separator: "\n")
                messages.append(Message(role: "assistant",
                    text: "Found \(hits.count) \(desc). Showing them in Finder:\n\(list)"))
                _ = ActionExecutor.reveal(hits.map { $0.url.path })
            }
            return
        }
        // calendar_invite / draft_email / reminder -> decode to a Proposal and review.
        if let data = try? JSONSerialization.data(withJSONObject: action),
           let proposal = try? JSONDecoder().decode(Proposal.self, from: data) {
            pendingAction = proposal
        } else {
            // An action we don't recognize — be honest instead of doing nothing.
            messages.append(Message(role: "assistant",
                text: "I picked up an action I don't know how to run yet."))
        }
    }

    /// Show an assistant message instantly with no model call (e.g. the recall
    /// recap, which the worker has already pre-baked).
    func showAssistant(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        messages.append(Message(role: "assistant", text: t))
        saveCurrent()
    }

    // MARK: History management

    func newConversation() {
        guard !sending else { return }
        saveCurrent()
        currentId = UUID()
        messages = []
    }

    func resume(_ conv: Conversation) {
        guard !sending else { return }
        saveCurrent()
        currentId = conv.id
        messages = conv.messages
    }

    func delete(_ conv: Conversation) {
        conversations.removeAll { $0.id == conv.id }
        if conv.id == currentId { currentId = UUID(); messages = [] }
        persist()
    }

    func clearHistory() {
        conversations.removeAll()
        currentId = UUID(); messages = []
        persist()
    }

    private var derivedTitle: String {
        if let first = messages.first(where: { $0.role == "user" }) {
            return String(first.text.prefix(48))
        }
        return "New chat"
    }

    /// Persist the active conversation into history (upsert by id).
    private func saveCurrent() {
        guard !messages.isEmpty else { return }
        let conv = Conversation(id: currentId, title: derivedTitle, messages: messages, updatedAt: Date())
        conversations.removeAll { $0.id == currentId }
        conversations.insert(conv, at: 0)
        if conversations.count > 50 { conversations = Array(conversations.prefix(50)) }
        persist()
    }

    // MARK: Disk

    private func persist() {
        guard let data = try? JSONEncoder().encode(conversations) else { return }
        try? data.write(to: storeURL, options: .atomic)
    }

    private func loadFromDisk() {
        guard let data = try? Data(contentsOf: storeURL),
              let convs = try? JSONDecoder().decode([Conversation].self, from: data) else { return }
        conversations = convs.sorted { $0.updatedAt > $1.updatedAt }
    }
}
