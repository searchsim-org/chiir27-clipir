import Foundation
import SwiftUI

/// What ClipIR knows about your current context, read live from the worker's
/// local query API (127.0.0.1:9477). Drives the menu bar's headline cards:
/// "Pick up where you left off" (recall) and "Suggestions" (proactive actions).
struct RecentItem: Decodable {
    var time: String = ""
    var app: String = ""
    var what: String = ""
}

struct RecallSnapshot: Decodable {
    var summary: String = ""
    var last_activity: String = ""
    var resume_hint: String = ""
    var who: [String] = []
    var apps_used: [String] = []
    var entry_count: Int = 0
    var grounded: Bool = false
    var recent: [RecentItem]?
}

/// The structured fields the worker attaches to a proposal so the app can
/// actually execute it. All optional — different kinds fill different fields.
struct ProposalPayload: Decodable, Equatable {
    var type: String?
    var suggested_when: String?
    var when: String?
    var attendees: [String]?
    var to: [String]?
    var duration_min: Int?
    var title: String?
    var subject: String?
    var body_hint: String?
    var what: String?
}

struct Proposal: Decodable, Identifiable, Equatable {
    var id: String
    var kind: String
    var title: String
    var summary: String
    var payload: ProposalPayload?
}

struct FeedbackAck: Decodable { var recorded: Bool }

@MainActor
final class ContextFeed: ObservableObject {
    @Published var recall: RecallSnapshot?
    @Published var proposals: [Proposal] = []
    @Published var loading = false

    private let host = "http://127.0.0.1:9477"

    func refresh() {
        Task { await load() }
    }

    func load() async {
        loading = true
        defer { loading = false }

        // 0) Instant: show the worker's pre-baked recall cache right away.
        if self.recall == nil, let cached = Self.readCachedRecall() {
            self.recall = cached
        }

        // 1) What was I doing? (refresh from the worker)
        guard let r: RecallSnapshot = await getJSON("/recall") else {
            // Worker unreachable — keep the cached value rather than blanking.
            if self.recall == nil { self.proposals = [] }
            return
        }
        self.recall = r

        // 2) Proactive suggestions derived from that context.
        if r.grounded && !(r.summary.isEmpty && r.last_activity.isEmpty) {
            struct PropResponse: Decodable { var proposals: [Proposal] }
            let context = (r.summary + " " + r.last_activity).trimmingCharacters(in: .whitespaces)
            if let resp: PropResponse = await postJSON("/actions/propose", body: ["context": context]) {
                self.proposals = resp.proposals
            } else {
                self.proposals = []
            }
        } else {
            self.proposals = []
        }
    }

    /// Called once a proposal's action has actually run (from the review sheet).
    /// Clears it and tells the worker, so the skillbook learns this kind is wanted.
    func approve(_ p: Proposal) {
        proposals.removeAll { $0.id == p.id }
        sendFeedback(p, decision: "executed")
    }

    /// The user rejected the suggestion — clear it and record it so the skillbook
    /// learns to stop offering this kind if it keeps happening.
    func dismiss(_ p: Proposal) {
        proposals.removeAll { $0.id == p.id }
        sendFeedback(p, decision: "dismissed")
    }

    private func sendFeedback(_ p: Proposal, decision: String) {
        Task {
            let _: FeedbackAck? = await postJSON(
                "/actions/feedback",
                body: ["kind": p.kind, "title": p.title, "decision": decision])
        }
    }

    /// The worker pre-bakes recall to this file during quiet periods so the UI
    /// can show "Pick up where you left off" instantly, before the /recall call.
    private static func readCachedRecall() -> RecallSnapshot? {
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/clipir/recall-cache.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(RecallSnapshot.self, from: data)
    }

    // MARK: - tiny JSON client
    private func getJSON<T: Decodable>(_ path: String) async -> T? {
        guard let url = URL(string: host + path) else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 6
        guard let (data, _) = try? await URLSession.shared.data(for: req) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private func postJSON<T: Decodable>(_ path: String, body: [String: Any]) async -> T? {
        guard let url = URL(string: host + path) else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 8
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (data, _) = try? await URLSession.shared.data(for: req) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }
}
