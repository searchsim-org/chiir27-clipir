import SwiftUI

/// Displays the daily digest - a summary of today's activity, highlights,
/// and actionable suggestions from the knowledge base.
struct DailyDigestView: View {
    @StateObject private var viewModel = DigestViewModel()

    private let roseGold = Color(red: 0.83, green: 0.60, blue: 0.43)
    private let cardFill = Color.white.opacity(0.05)
    private let cardStroke = Color.white.opacity(0.08)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                if viewModel.isLoading {
                    loadingState
                } else if let digest = viewModel.digest {
                    statsRow(digest)
                    if !digest.highlights.isEmpty { highlightsSection(digest) }
                    sectionsView(digest)
                } else {
                    emptyState
                }
            }
            .padding(26)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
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
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("Recap").font(BrandFont.text(22, .heavy)).foregroundColor(.primary)
                Spacer()
                Text(viewModel.dateDisplay).font(BrandFont.text(12)).foregroundColor(.secondary)
            }
            Text((viewModel.digest?.summary).flatMap { $0.isEmpty ? nil : $0 } ?? "A look back at what you worked on.")
                .font(BrandFont.text(13)).foregroundColor(.secondary).lineSpacing(2)
        }
    }

    private func statsRow(_ digest: DigestData) -> some View {
        HStack(spacing: 12) {
            statCard("clock", String(format: "%.1fh", digest.activeHours), "Active")
            statCard("checkmark.circle", "\(digest.tasksCompleted)", "Tasks")
            statCard("rectangle.stack", "\(digest.proceduresObserved)", "Routines")
        }
    }

    private func statCard(_ icon: String, _ value: String, _ label: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 16)).foregroundColor(roseGold)
            VStack(alignment: .leading, spacing: 1) {
                Text(value).font(BrandFont.text(17, .bold)).foregroundColor(.primary)
                Text(label).font(BrandFont.text(11)).foregroundColor(.secondary)
            }
            Spacer()
        }
        .padding(14)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 14).fill(cardFill))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(cardStroke, lineWidth: 1))
    }

    private func highlightsSection(_ digest: DigestData) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("HIGHLIGHTS").font(BrandFont.text(11, .bold)).foregroundColor(.secondary).tracking(1)
            ForEach(digest.highlights, id: \.title) { h in
                HStack(spacing: 12) {
                    ZStack {
                        Circle().fill(h.color.opacity(0.16)).frame(width: 34, height: 34)
                        Image(systemName: h.iconName).font(.system(size: 14)).foregroundColor(h.color)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(h.title).font(BrandFont.text(13, .semibold)).foregroundColor(.primary)
                        if !h.detail.isEmpty {
                            Text(h.detail).font(BrandFont.text(12)).foregroundColor(.secondary).lineLimit(2)
                        }
                    }
                    Spacer()
                }
                .padding(13)
                .background(RoundedRectangle(cornerRadius: 14).fill(cardFill))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(cardStroke, lineWidth: 1))
            }
        }
    }

    private func sectionsView(_ digest: DigestData) -> some View {
        ForEach(digest.sections) { section in
            VStack(alignment: .leading, spacing: 8) {
                Text(section.title.uppercased()).font(BrandFont.text(11, .bold))
                    .foregroundColor(.secondary).tracking(1)
                if section.items.isEmpty {
                    Text("Nothing here yet.").font(BrandFont.text(12)).foregroundColor(.secondary)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(section.items.enumerated()), id: \.offset) { idx, item in
                            sectionItemRow(item)
                            if idx < section.items.count - 1 { Divider().overlay(Color.white.opacity(0.06)) }
                        }
                    }
                    .padding(.horizontal, 14)
                    .background(RoundedRectangle(cornerRadius: 14).fill(cardFill))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(cardStroke, lineWidth: 1))
                }
            }
        }
    }

    private func sectionItemRow(_ item: [String: String]) -> some View {
        let title = item["title"] ?? item["intent"] ?? item["app"] ?? item["name"]
        let detail = item["detail"] ?? item["apps"]
            ?? item["task_count"].map { "\($0) tasks" }
            ?? item["duration_minutes"].map { "\($0) min" }
        return HStack(spacing: 10) {
            Circle().fill(roseGold).frame(width: 6, height: 6)
            VStack(alignment: .leading, spacing: 1) {
                if let title, !title.isEmpty {
                    Text(title).font(BrandFont.text(13, .semibold)).foregroundColor(.primary)
                }
                if let detail, !detail.isEmpty {
                    Text(detail).font(BrandFont.text(11)).foregroundColor(.secondary)
                }
            }
            Spacer()
        }
        .padding(.vertical, 9)
    }

    private var loadingState: some View {
        VStack(spacing: 12) {
            ProgressView().controlSize(.small)
            Text("Putting together your recap…").font(BrandFont.text(12)).foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity).padding(.top, 70)
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle().fill(roseGold.opacity(0.14)).frame(width: 72, height: 72)
                Image(systemName: "sun.max").font(.system(size: 30)).foregroundColor(roseGold)
            }
            Text("No recap yet").font(BrandFont.text(17, .bold)).foregroundColor(.primary)
            Text("ClipIR builds a recap of your day once it has watched and made sense of enough activity. Keep it watching and check back later.")
                .font(BrandFont.text(13)).foregroundColor(.secondary)
                .multilineTextAlignment(.center).lineSpacing(3).frame(maxWidth: 380)
        }
        .frame(maxWidth: .infinity).padding(.top, 70)
    }
}

// MARK: - Data Models

struct DigestData: Sendable {
    let date: String
    let summary: String
    let activeHours: Double
    let tasksCompleted: Int
    let proceduresObserved: Int
    let highlights: [DigestHighlightData]
    let sections: [DigestSectionData]
}

struct DigestHighlightData: Sendable {
    let type: String
    let title: String
    let detail: String
    let priority: Int

    var iconName: String {
        switch type {
        case "new_procedure": return "doc.badge.plus"
        case "trust_suggestion": return "arrow.up.circle"
        case "stale_alert": return "exclamationmark.triangle"
        case "pattern_detected": return "chart.line.uptrend.xyaxis"
        case "milestone": return "star"
        case "lifecycle_upgrade": return "arrow.up.square"
        case "merge_candidate": return "arrow.triangle.merge"
        case "drift_alert": return "waveform.path.ecg"
        default: return "info.circle"
        }
    }

    var color: Color {
        switch type {
        case "new_procedure": return .green
        case "trust_suggestion": return .blue
        case "stale_alert": return .orange
        case "pattern_detected": return .purple
        case "milestone": return .yellow
        case "lifecycle_upgrade": return .cyan
        case "merge_candidate": return .purple
        case "drift_alert": return .red
        default: return .secondary
        }
    }
}

struct DigestSectionData: Identifiable, Sendable {
    let title: String
    let items: [[String: String]]
    var id: String { title }
}

// MARK: - View Model

@MainActor
final class DigestViewModel: ObservableObject {
    @Published var digest: DigestData?
    @Published var isLoading = false

    var dateDisplay: String {
        // Use the loaded digest's date if available, fall back to today.
        if let dateStr = digest?.date, !dateStr.isEmpty {
            let parser = DateFormatter()
            parser.dateFormat = "yyyy-MM-dd"
            if let parsed = parser.date(from: dateStr) {
                let display = DateFormatter()
                display.dateStyle = .medium
                return display.string(from: parsed)
            }
            // Date string present but unparseable - show it as-is.
            return dateStr
        }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        return formatter.string(from: Date())
    }

    func load() {
        isLoading = true
        Task.detached(priority: .userInitiated) {
            let data = Self.loadDigestFromDisk()
            await MainActor.run { [weak self] in
                self?.digest = data
                self?.isLoading = false
            }
        }
    }

    private nonisolated static func loadDigestFromDisk() -> DigestData? {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd"
        let today = fmt.string(from: Date())
        let yesterday = fmt.string(from: Calendar.current.date(byAdding: .day, value: -1, to: Date()) ?? Date())

        // The worker generates digests at end-of-day, so the most recent
        // digest is typically yesterday's. Try yesterday first, then today.
        let datesToTry = [yesterday, today]

        let knowledgeDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".clipir/knowledge")

        // Try digest files
        for dateStr in datesToTry {
            let digestPath = knowledgeDir
                .appendingPathComponent("observations/digests/\(dateStr).json")

            if let data = try? Data(contentsOf: digestPath),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                return parseDigest(json)
            }
        }

        // Fallback: build minimal digest from daily summary
        for dateStr in datesToTry {
            let summaryPath = knowledgeDir
                .appendingPathComponent("observations/daily/\(dateStr).json")

            if let data = try? Data(contentsOf: summaryPath),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                return buildMinimalDigest(from: json, date: dateStr)
            }
        }

        return nil
    }

    private nonisolated static func parseDigest(_ json: [String: Any]) -> DigestData {
        let highlights = (json["highlights"] as? [[String: Any]] ?? []).map { h in
            DigestHighlightData(
                type: h["type"] as? String ?? "",
                title: h["title"] as? String ?? "",
                detail: h["detail"] as? String ?? "",
                priority: h["priority"] as? Int ?? 3
            )
        }

        let sections = (json["sections"] as? [[String: Any]] ?? []).map { s in
            // Worker emits mixed-type values (ints, arrays, strings) so cast
            // as [[String: Any]] and stringify every value for display.
            let rawItems = s["items"] as? [[String: Any]] ?? []
            let stringItems: [[String: String]] = rawItems.map { dict in
                var out: [String: String] = [:]
                for (key, val) in dict {
                    if let str = val as? String {
                        out[key] = str
                    } else if let arr = val as? [Any] {
                        out[key] = arr.map { "\($0)" }.joined(separator: ", ")
                    } else {
                        out[key] = "\(val)"
                    }
                }
                return out
            }
            return DigestSectionData(
                title: s["title"] as? String ?? "",
                items: stringItems
            )
        }

        return DigestData(
            date: json["date"] as? String ?? "",
            summary: json["summary"] as? String ?? "",
            activeHours: json["active_hours"] as? Double ?? 0,
            tasksCompleted: json["tasks_completed"] as? Int ?? 0,
            proceduresObserved: json["procedures_observed"] as? Int ?? 0,
            highlights: highlights,
            sections: sections
        )
    }

    private nonisolated static func buildMinimalDigest(
        from summary: [String: Any], date: String
    ) -> DigestData {
        DigestData(
            date: date,
            summary: "Activity recorded for \(date).",
            activeHours: summary["active_hours"] as? Double ?? 0,
            tasksCompleted: summary["task_count"] as? Int ?? 0,
            proceduresObserved: (summary["procedures_observed"] as? [Any])?.count ?? 0,
            highlights: [],
            sections: [
                DigestSectionData(
                    title: "Top Apps",
                    items: (summary["top_apps"] as? [[String: Any]] ?? []).prefix(5).map { app in
                        [
                            "title": app["app"] as? String ?? "Unknown",
                            "detail": "\(app["minutes"] as? Int ?? 0) min"
                        ]
                    }
                )
            ]
        )
    }
}
