import SwiftUI

/// Card-based micro-review UX for quick procedure approval.
///
/// Each card shows a procedure summary with one-tap approve/reject/detail
/// actions - designed for 5-second reviews.
struct MicroReviewView: View {
    @StateObject private var viewModel = MicroReviewViewModel()
    @EnvironmentObject var appState: AppState

    private let roseGold = Color(red: 0.83, green: 0.60, blue: 0.43)
    private let cardFill = Color.white.opacity(0.05)
    private let cardStroke = Color.white.opacity(0.08)

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Drafts").font(BrandFont.text(22, .heavy)).foregroundColor(.primary)
                Text(viewModel.cards.isEmpty
                     ? "Routines and changes ClipIR drafts for you to check."
                     : "\(viewModel.cards.count) waiting for a quick yes or no.")
                    .font(BrandFont.text(13)).foregroundColor(.secondary)
            }
            if viewModel.isLoading {
                loadingState
            } else if viewModel.cards.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(viewModel.cards) { card in
                            ReviewCard(card: card, onAction: { viewModel.handleAction(card: card, action: $0) })
                        }
                    }
                }
            }
        }
        .padding(26)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            LinearGradient(colors: [
                Color(red: 0.17, green: 0.14, blue: 0.15),
                Color(red: 0.10, green: 0.09, blue: 0.09),
                Color(red: 0.06, green: 0.055, blue: 0.06)],
                startPoint: .topLeading, endPoint: .bottom).ignoresSafeArea()
        )
        .preferredColorScheme(.dark).environment(\.colorScheme, .dark)
        .onAppear { viewModel.load() }
        .onChange(of: viewModel.cards.count) { _ in
            // Keep the sidebar "Drafts" badge in sync as items are approved/rejected.
            appState.sopDraftCount = viewModel.cards.filter { $0.type == .draftProcedure }.count
        }
    }

    private var loadingState: some View {
        VStack(spacing: 12) {
            ProgressView().controlSize(.small)
            Text("Looking for things to review…").font(BrandFont.text(12)).foregroundColor(.secondary)
        }.frame(maxWidth: .infinity).padding(.top, 70)
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle().fill(Color.green.opacity(0.14)).frame(width: 72, height: 72)
                Image(systemName: "checkmark.seal.fill").font(.system(size: 30)).foregroundColor(.green)
            }
            Text("All caught up").font(BrandFont.text(17, .bold)).foregroundColor(.primary)
            Text("Nothing needs your review right now. As ClipIR drafts new routines, they show up here for a quick yes or no.")
                .font(BrandFont.text(13)).foregroundColor(.secondary)
                .multilineTextAlignment(.center).lineSpacing(3).frame(maxWidth: 380)
        }.frame(maxWidth: .infinity).padding(.top, 70)
    }
}

struct ReviewCard: View {
    let card: ReviewCardData
    let onAction: (ReviewAction) -> Void

    @State private var showingDetail = false
    private let roseGold = Color(red: 0.83, green: 0.60, blue: 0.43)
    private let green = Color(red: 0.18, green: 0.80, blue: 0.34)
    private let cardFill = Color.white.opacity(0.05)
    private let cardStroke = Color.white.opacity(0.08)

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 10) {
                ZStack {
                    Circle().fill(card.accentColor.opacity(0.16)).frame(width: 30, height: 30)
                    Image(systemName: card.iconName).font(.system(size: 13)).foregroundColor(card.accentColor)
                }
                Text(card.title).font(BrandFont.text(14, .bold)).foregroundColor(.primary).lineLimit(1)
                Spacer()
                Text(card.typeLabel).font(BrandFont.text(10, .bold)).foregroundColor(card.accentColor)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(card.accentColor.opacity(0.15)))
            }

            HStack(spacing: 14) {
                if card.observations > 0 { metaItem("eye", "\(card.observations) seen") }
                if card.confidence > 0 { metaItem("chart.bar", String(format: "%.0f%%", card.confidence * 100)) }
            }

            if !card.evidenceText.isEmpty {
                Text(card.evidenceText).font(BrandFont.text(12)).foregroundColor(.secondary)
                    .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            }

            if !card.stepsPreview.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(card.stepsPreview.prefix(showingDetail ? card.stepsPreview.count : 4).enumerated()), id: \.offset) { i, step in
                        HStack(alignment: .top, spacing: 8) {
                            Text("\(i + 1)").font(BrandFont.text(9, .bold)).foregroundColor(.white)
                                .frame(width: 16, height: 16).background(Circle().fill(roseGold))
                            Text(step).font(BrandFont.text(12)).foregroundColor(.primary.opacity(0.85))
                                .lineLimit(showingDetail ? 3 : 1)
                        }
                    }
                    if !showingDetail && card.stepsPreview.count > 4 {
                        Text("+\(card.stepsPreview.count - 4) more")
                            .font(BrandFont.text(10)).foregroundColor(.secondary).padding(.leading, 24)
                    }
                }
                .padding(11).frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.22)))
            }

            if !card.variables.isEmpty {
                Text("Variables: \(card.variables.joined(separator: ", "))")
                    .font(BrandFont.text(11)).foregroundColor(.secondary).lineLimit(1)
            }

            Divider().overlay(Color.white.opacity(0.06))

            HStack(spacing: 10) {
                actionButton("Approve", "checkmark", filled: true, tint: green) { onAction(.approve) }
                actionButton("Reject", "xmark", filled: false, tint: .red) { onAction(.reject) }
                Spacer()
                if card.type == .trustSuggestion || card.type == .lifecycleUpgrade
                    || card.type == .mergeCandidate || card.type == .driftAlert {
                    ghostButton("Later") { onAction(.dismiss) }
                }
                ghostButton(showingDetail ? "Less" : "Detail") { withAnimation { showingDetail.toggle() } }
            }
        }
        .padding(15)
        .background(RoundedRectangle(cornerRadius: 16).fill(cardFill))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(cardStroke, lineWidth: 1))
    }

    private func metaItem(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 10))
            Text(text).font(BrandFont.text(11))
        }.foregroundColor(.secondary)
    }

    private func actionButton(_ label: String, _ icon: String, filled: Bool, tint: Color, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 10, weight: .bold))
                Text(label).font(BrandFont.text(12, .bold))
            }
            .foregroundColor(filled ? .white : tint)
            .padding(.horizontal, 14).padding(.vertical, 7)
            .background(Capsule().fill(filled ? tint : Color.clear))
            .overlay(Capsule().stroke(filled ? Color.clear : tint.opacity(0.4), lineWidth: 1))
        }.buttonStyle(.plain)
    }

    private func ghostButton(_ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(BrandFont.text(12, .semibold)).foregroundColor(.secondary)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(Capsule().stroke(Color.white.opacity(0.15), lineWidth: 1))
        }.buttonStyle(.plain)
    }
}

// MARK: - Data Models

enum ReviewCardType: Sendable {
    case draftProcedure
    case trustSuggestion
    case staleAlert
    case lifecycleUpgrade  // "Ready to promote to next lifecycle stage"
    case mergeCandidate    // "These procedures may be duplicates"
    case driftAlert        // "Procedure behavior has changed"
}

enum ReviewAction: Sendable {
    case approve
    case reject
    case dismiss
}

struct ReviewCardData: Identifiable, Sendable {
    let id: String
    let type: ReviewCardType
    let title: String
    let recurrence: String
    let duration: String
    let observations: Int
    let confidence: Double
    let variables: [String]
    let outcome: String?
    let evidenceText: String
    let stepsPreview: [String]
    let slug: String
    let metadata: [String: String]

    /// Backward-compatible initializer without metadata.
    init(
        id: String, type: ReviewCardType, title: String,
        recurrence: String, duration: String, observations: Int,
        confidence: Double, variables: [String], outcome: String?,
        evidenceText: String, stepsPreview: [String], slug: String,
        metadata: [String: String] = [:]
    ) {
        self.id = id; self.type = type; self.title = title
        self.recurrence = recurrence; self.duration = duration
        self.observations = observations; self.confidence = confidence
        self.variables = variables; self.outcome = outcome
        self.evidenceText = evidenceText; self.stepsPreview = stepsPreview
        self.slug = slug; self.metadata = metadata
    }

    var typeLabel: String {
        switch type {
        case .draftProcedure: return "Draft"
        case .trustSuggestion: return "Promote"
        case .staleAlert: return "Stale"
        case .lifecycleUpgrade: return "Upgrade"
        case .mergeCandidate: return "Merge"
        case .driftAlert: return "Drift"
        }
    }

    var iconName: String {
        switch type {
        case .draftProcedure: return "doc.badge.gearshape"
        case .trustSuggestion: return "arrow.up.circle"
        case .staleAlert: return "exclamationmark.triangle"
        case .lifecycleUpgrade: return "arrow.up.square"
        case .mergeCandidate: return "arrow.triangle.merge"
        case .driftAlert: return "waveform.path.ecg"
        }
    }

    var accentColor: Color {
        switch type {
        case .draftProcedure: return .blue
        case .trustSuggestion: return .green
        case .staleAlert: return .orange
        case .lifecycleUpgrade: return .cyan
        case .mergeCandidate: return .purple
        case .driftAlert: return .red
        }
    }
}

// MARK: - View Model

@MainActor
final class MicroReviewViewModel: ObservableObject {
    @Published var cards: [ReviewCardData] = []
    @Published var isLoading = false

    func load() {
        isLoading = true
        Task.detached(priority: .userInitiated) {
            let loaded = Self.loadReviewItems()
            await MainActor.run { [weak self] in
                self?.cards = loaded
                self?.isLoading = false
            }
        }
    }

    func handleAction(card: ReviewCardData, action: ReviewAction) {
        // Write trigger file for the worker to pick up
        let stateDir: URL = {
            let home = FileManager.default.homeDirectoryForCurrentUser
            return home.appendingPathComponent(
                "Library/Application Support/clipir"
            )
        }()

        let now = ISO8601DateFormatter().string(from: Date())
        var success = false

        switch (card.type, action) {
        // Draft SOP cards -> approve-trigger.json
        case (.draftProcedure, .approve):
            success = writeTrigger(
                dir: stateDir,
                filename: "approve-trigger.json",
                payload: [
                    "sop_id": card.slug,
                    "action": "approve",
                    "requested_at": now,
                ]
            )
        case (.draftProcedure, .reject):
            success = writeTrigger(
                dir: stateDir,
                filename: "approve-trigger.json",
                payload: [
                    "sop_id": card.slug,
                    "action": "reject",
                    "requested_at": now,
                ]
            )

        // Trust suggestion cards -> trust-accept / trust-dismiss triggers
        case (.trustSuggestion, .approve):
            success = writeTrigger(
                dir: stateDir,
                filename: "trust-accept-trigger.json",
                payload: [
                    "procedure_slug": card.slug,
                    "requested_at": now,
                ]
            )
        case (.trustSuggestion, .reject),
             (.trustSuggestion, .dismiss):
            success = writeTrigger(
                dir: stateDir,
                filename: "trust-dismiss-trigger.json",
                payload: [
                    "procedure_slug": card.slug,
                    "requested_at": now,
                ]
            )

        // Stale procedure cards -> staleness-reviewed-trigger.json
        case (.staleAlert, .approve):
            success = writeTrigger(
                dir: stateDir,
                filename: "staleness-reviewed-trigger.json",
                payload: [
                    "procedure_slug": card.slug,
                    "action": "reviewed",
                    "requested_at": now,
                ]
            )
        case (.staleAlert, .reject):
            success = writeTrigger(
                dir: stateDir,
                filename: "staleness-reviewed-trigger.json",
                payload: [
                    "procedure_slug": card.slug,
                    "action": "archive",
                    "requested_at": now,
                ]
            )

        // Lifecycle upgrade cards -> lifecycle-promote-trigger.json
        case (.lifecycleUpgrade, .approve):
            let nextState = card.metadata["nextState"] ?? "draft"
            success = writeTrigger(
                dir: stateDir,
                filename: "lifecycle-promote-trigger.json",
                payload: [
                    "procedure_slug": card.slug,
                    "to_state": nextState,
                    "actor": "human",
                    "reason": "Promoted via MicroReview",
                    "requested_at": now,
                ]
            )
        case (.lifecycleUpgrade, .reject),
             (.lifecycleUpgrade, .dismiss):
            // Dismiss: write trigger so worker records the decision durably
            success = writeTrigger(
                dir: stateDir,
                filename: "lifecycle-dismiss-trigger.json",
                payload: [
                    "procedure_slug": card.slug,
                    "action": "dismiss",
                    "requested_at": now,
                ]
            )

        // Merge candidate cards -> merge-trigger.json
        case (.mergeCandidate, .approve):
            success = writeTrigger(
                dir: stateDir,
                filename: "merge-trigger.json",
                payload: [
                    "procedure_slug": card.slug,
                    "action": "merge",
                    "merge_target": card.metadata["mergeTarget"] ?? "",
                    "requested_at": now,
                ]
            )
        case (.mergeCandidate, .reject),
             (.mergeCandidate, .dismiss):
            let mergeTarget = card.metadata["mergeTarget"] ?? ""
            success = writeTrigger(
                dir: stateDir,
                filename: "merge-trigger.json",
                payload: [
                    "procedure_slug": card.slug,
                    "merge_target": mergeTarget,
                    "action": "dismiss",
                    "requested_at": now,
                ]
            )

        // Drift alert cards -> drift-reviewed-trigger.json
        case (.driftAlert, .approve):
            success = writeTrigger(
                dir: stateDir,
                filename: "drift-reviewed-trigger.json",
                payload: [
                    "procedure_slug": card.slug,
                    "drift_type": card.metadata["driftType"] ?? "",
                    "action": "acknowledged",
                    "requested_at": now,
                ]
            )
        case (.driftAlert, .reject):
            success = writeTrigger(
                dir: stateDir,
                filename: "drift-reviewed-trigger.json",
                payload: [
                    "procedure_slug": card.slug,
                    "drift_type": card.metadata["driftType"] ?? "",
                    "action": "revert",
                    "requested_at": now,
                ]
            )
        case (.driftAlert, .dismiss):
            success = writeTrigger(
                dir: stateDir,
                filename: "drift-reviewed-trigger.json",
                payload: [
                    "procedure_slug": card.slug,
                    "drift_type": card.metadata["driftType"] ?? "",
                    "action": "dismiss",
                    "requested_at": now,
                ]
            )

        // Dismiss only applies to trust suggestions; ignore for other types
        default:
            return
        }

        // Only remove the card if the trigger was written successfully
        if success {
            cards.removeAll { $0.id == card.id }
        }
    }

    @discardableResult
    private func writeTrigger(dir: URL, filename: String, payload: [String: String]) -> Bool {
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            return false
        }

        let target = dir.appendingPathComponent(filename)
        let tmp = dir.appendingPathComponent(".\(filename).tmp")

        guard let data = try? JSONSerialization.data(
            withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]
        ) else { return false }

        do {
            try data.write(to: tmp)
        } catch {
            return false
        }

        // Remove stale target if it exists so moveItem does not fail
        if FileManager.default.fileExists(atPath: target.path) {
            try? FileManager.default.removeItem(at: target)
        }

        do {
            try FileManager.default.moveItem(at: tmp, to: target)
            return true
        } catch {
            // Clean up the tmp file on failure
            try? FileManager.default.removeItem(at: tmp)
            return false
        }
    }

    private nonisolated static func loadReviewItems() -> [ReviewCardData] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let kbDir = home.appendingPathComponent(".clipir/knowledge")
        var cards: [ReviewCardData] = []

        // Load draft procedures from sops-index
        let indexPath = home.appendingPathComponent(
            "Library/Application Support/clipir/sops-index.json"
        )
        if let data = try? Data(contentsOf: indexPath),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let sops = json["sops"] as? [[String: Any]] {
            for sop in sops {
                let status = sop["status"] as? String ?? ""
                guard status == "draft" else { continue }

                let slug = sop["slug"] as? String ?? ""
                let title = sop["short_title"] as? String ?? sop["title"] as? String ?? slug

                // Load procedure JSON to get steps, strategy, description
                var steps: [String] = []
                var description = ""
                var strategy = ""
                var variables: [String] = []
                let procPath = kbDir.appendingPathComponent("procedures/\(slug).json")
                if let procData = try? Data(contentsOf: procPath),
                   let proc = try? JSONSerialization.jsonObject(with: procData) as? [String: Any] {
                    // Extract steps
                    if let procSteps = proc["steps"] as? [[String: Any]] {
                        steps = procSteps.map { s in
                            s["action"] as? String ?? s["step"] as? String ?? ""
                        }.filter { !$0.isEmpty }
                    }
                    // Extract strategy
                    strategy = proc["strategy"] as? String ?? ""
                    // Extract description
                    description = proc["description"] as? String ?? proc["task_description"] as? String ?? ""
                    // Extract variable names
                    if let inputs = proc["inputs"] as? [[String: Any]] {
                        variables = inputs.compactMap { $0["name"] as? String }
                    }
                }

                let evidenceText = !strategy.isEmpty ? strategy :
                    (!description.isEmpty ? description :
                    "Source: \(sop["source"] as? String ?? "unknown")")

                cards.append(ReviewCardData(
                    id: sop["sop_id"] as? String ?? UUID().uuidString,
                    type: .draftProcedure,
                    title: title,
                    recurrence: "-",
                    duration: "-",
                    observations: 1,
                    confidence: sop["confidence"] as? Double ?? 0,
                    variables: variables,
                    outcome: nil,
                    evidenceText: evidenceText,
                    stepsPreview: steps,
                    slug: slug
                ))
            }
        }

        // Load trust suggestions
        let suggestionsPath = kbDir.appendingPathComponent(
            "observations/trust_suggestions.json"
        )
        if let data = try? Data(contentsOf: suggestionsPath),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let suggestions = json["suggestions"] as? [[String: Any]] {
            for s in suggestions {
                let dismissed = s["dismissed"] as? Bool ?? false
                let accepted = s["accepted"] as? Bool ?? false
                guard !dismissed && !accepted else { continue }

                let slug = s["procedure_slug"] as? String ?? ""
                let evidence = s["evidence"] as? [String: Any] ?? [:]

                cards.append(ReviewCardData(
                    id: UUID().uuidString,
                    type: .trustSuggestion,
                    title: "Promote: \(slug)",
                    recurrence: "-",
                    duration: "-",
                    observations: evidence["observations"] as? Int ?? 0,
                    confidence: evidence["success_rate"] as? Double ?? 0,
                    variables: [],
                    outcome: nil,
                    evidenceText: s["reason"] as? String ?? "",
                    stepsPreview: [],
                    slug: slug
                ))
            }
        }

        // Load stale procedures, lifecycle upgrade candidates, merge candidates, drift alerts
        let proceduresDir = kbDir.appendingPathComponent("procedures")

        // Load dismissed upgrades from curation decisions (once, before the loop)
        let curationDecisionsPath = kbDir.appendingPathComponent(
            "observations/curation_decisions.json"
        )
        var dismissedUpgradeSlugs: Set<String> = []
        if let curationData = try? Data(contentsOf: curationDecisionsPath),
           let curationJSON = try? JSONSerialization.jsonObject(with: curationData)
               as? [String: Any] {
            if let dismissedDrift = curationJSON["dismissed_drift"] as? [[String: Any]] {
                for entry in dismissedDrift {
                    if entry["drift_type"] as? String
                        == "__lifecycle_upgrade_dismissed__",
                       let dSlug = entry["slug"] as? String {
                        dismissedUpgradeSlugs.insert(dSlug)
                    }
                }
            }
        }

        if let files = try? FileManager.default.contentsOfDirectory(
            at: proceduresDir, includingPropertiesForKeys: nil
        ) {
            for file in files where file.pathExtension == "json" {
                guard let data = try? Data(contentsOf: file),
                      let proc = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                else { continue }

                let slug = proc["id"] as? String ?? file.deletingPathExtension().lastPathComponent
                let procTitle = proc["title"] as? String ?? slug

                // Stale procedures
                if let staleness = proc["staleness"] as? [String: Any],
                   let stalenessStatus = staleness["status"] as? String,
                   stalenessStatus != "current" {
                    cards.append(ReviewCardData(
                        id: UUID().uuidString,
                        type: .staleAlert,
                        title: "Review: \(slug)",
                        recurrence: "-",
                        duration: "-",
                        observations: 0,
                        confidence: 0,
                        variables: [],
                        outcome: nil,
                        evidenceText: "Status: \(stalenessStatus)",
                        stepsPreview: [],
                        slug: slug
                    ))
                }

                // Lifecycle upgrade candidates
                // Rules must match worker's ProcedureCurator.detect_upgrade_candidates()
                let lifecycle = proc["lifecycle_state"] as? String ?? "observed"
                let confidenceAvg = proc["confidence_avg"] as? Double ?? proc["confidence"] as? Double ?? 0.0
                let episodes = proc["episode_count"] as? Int ?? 0
                let evidence = proc["evidence"] as? [String: Any] ?? [:]
                let contradictions = evidence["contradictions"] as? [Any] ?? []
                let stalenessForUpgrade = proc["staleness"] as? [String: Any] ?? [:]
                let lastObserved = stalenessForUpgrade["last_observed"] as? String ?? ""

                // Compute simple freshness: 1.0 if observed within 7 days, decays after
                var freshness: Double = 0.0
                if !lastObserved.isEmpty {
                    let formatter = ISO8601DateFormatter()
                    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                    if let observedDate = formatter.date(from: lastObserved) ?? ISO8601DateFormatter().date(from: lastObserved) {
                        let daysSince = -observedDate.timeIntervalSinceNow / 86400.0
                        freshness = max(0.0, 1.0 - (daysSince / 30.0))
                    }
                }

                var suggestUpgrade = false
                var nextState = ""
                if lifecycle == "observed" && episodes >= 3 && confidenceAvg >= 0.65 {
                    suggestUpgrade = true; nextState = "draft"
                } else if lifecycle == "draft" && episodes >= 5 && confidenceAvg >= 0.75
                            && freshness >= 0.7 && contradictions.isEmpty {
                    // Matches worker: freshness >= 0.7 AND no contradictions
                    suggestUpgrade = true; nextState = "reviewed"
                } else if lifecycle == "verified" {
                    // Worker also suggests verified -> agent_ready when confirmed recently
                    let lastConfirmed = stalenessForUpgrade["last_confirmed"] as? String ?? ""
                    if !lastConfirmed.isEmpty {
                        let formatter = ISO8601DateFormatter()
                        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                        if let confirmedDate = formatter.date(from: lastConfirmed) ?? ISO8601DateFormatter().date(from: lastConfirmed) {
                            let daysSinceConfirm = -confirmedDate.timeIntervalSinceNow / 86400.0
                            if daysSinceConfirm <= 7.0 {
                                suggestUpgrade = true; nextState = "agent_ready"
                            }
                        }
                    }
                }

                if suggestUpgrade && !dismissedUpgradeSlugs.contains(slug) {
                    cards.append(ReviewCardData(
                        id: "upgrade-\(slug)",
                        type: .lifecycleUpgrade,
                        title: "Upgrade: \(procTitle)",
                        recurrence: "-",
                        duration: "-",
                        observations: episodes,
                        confidence: confidenceAvg,
                        variables: [],
                        outcome: nil,
                        evidenceText: "Eligible for promotion to \(nextState): \(episodes) observations, \(Int(confidenceAvg * 100))% confidence",
                        stepsPreview: [],
                        slug: slug,
                        metadata: ["nextState": nextState]
                    ))
                }

                // Drift alerts - from staleness.drift_signals AND staleness.signals
                let staleness = proc["staleness"] as? [String: Any] ?? [:]
                var driftSignals = staleness["drift_signals"] as? [[String: Any]] ?? []
                // Also include staleness-generated signals (confidence_drift, etc.)
                let stalenessSignals = staleness["signals"] as? [[String: Any]] ?? []
                for sig in stalenessSignals {
                    // Avoid duplicates by checking type
                    let sigType = sig["type"] as? String ?? ""
                    if !sigType.isEmpty && !driftSignals.contains(where: { ($0["type"] as? String) == sigType }) {
                        driftSignals.append(sig)
                    }
                }
                for signal in driftSignals {
                    let driftType = signal["type"] as? String ?? "behavioral"
                    let detail = signal["detail"] as? String ?? "Procedure behavior has changed"
                    cards.append(ReviewCardData(
                        id: "drift-\(slug)-\(driftType)",
                        type: .driftAlert,
                        title: "Drift: \(procTitle)",
                        recurrence: "-",
                        duration: "-",
                        observations: episodes,
                        confidence: confidenceAvg,
                        variables: [],
                        outcome: nil,
                        evidenceText: "\(driftType.replacingOccurrences(of: "_", with: " ").capitalized): \(detail)",
                        stepsPreview: [],
                        slug: slug,
                        metadata: ["driftType": driftType]
                    ))
                }
            }
        }

        // Load merge candidates from curation-queue.json (written by worker)
        let curationQueuePath = home.appendingPathComponent(
            "Library/Application Support/clipir/curation-queue.json"
        )
        if let cqData = try? Data(contentsOf: curationQueuePath),
           let cqJSON = try? JSONSerialization.jsonObject(with: cqData) as? [String: Any],
           let mergeCandidates = cqJSON["merge_candidates"] as? [[String: Any]] {
            for candidate in mergeCandidates {
                let slugA = candidate["slug_a"] as? String ?? ""
                let slugB = candidate["slug_b"] as? String ?? ""
                let similarity = candidate["similarity"] as? Double ?? 0.0
                let explanation = candidate["explanation"] as? String ?? "These procedures may be duplicates"
                guard !slugA.isEmpty && !slugB.isEmpty else { continue }

                cards.append(ReviewCardData(
                    id: "merge-\(slugA)-\(slugB)",
                    type: .mergeCandidate,
                    title: "Merge: \(slugA)",
                    recurrence: "-",
                    duration: "-",
                    observations: 0,
                    confidence: similarity,
                    variables: [],
                    outcome: nil,
                    evidenceText: explanation,
                    stepsPreview: [],
                    slug: slugA,
                    metadata: ["slug_a": slugA, "slug_b": slugB, "mergeTarget": slugB]
                ))
            }
        }

        return cards
    }
}
