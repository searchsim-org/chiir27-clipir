import Foundation

/// Client for the local worker's study-data API (127.0.0.1:9477): the read-only
/// data inventory and the categorized export. Everything is local; the export
/// writes a zip to a destination the user picks. Nothing is uploaded.
@MainActor
final class StudyDataModel: ObservableObject {
    struct InventoryItem: Codable, Identifiable, Hashable {
        let category: String
        let what: String
        let path: String
        let count: Int?
        let unit: String
        let bytes: Int
        let leavesDevice: Bool
        var id: String { category }
        enum CodingKeys: String, CodingKey {
            case category, what, path, count, unit, bytes
            case leavesDevice = "leaves_device"
        }
    }
    private struct InventoryResponse: Codable { let inventory: [InventoryItem] }
    struct ExportResult: Codable { let path: String; let bytes: Int; let included: [String] }

    @Published var items: [InventoryItem] = []
    @Published var loading = false
    @Published var loadError: String?
    @Published var exporting = false
    @Published var lastExport: ExportResult?
    @Published var exportError: String?

    private let host = "http://127.0.0.1:9477"

    func loadInventory() async {
        loading = true; loadError = nil
        defer { loading = false }
        guard let url = URL(string: "\(host)/inventory") else { return }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            items = try JSONDecoder().decode(InventoryResponse.self, from: data).inventory
        } catch {
            loadError = "Could not reach ClipIR's local service. Is capture running?"
        }
    }

    func export(include: [String], dest: String) async {
        exporting = true; exportError = nil; lastExport = nil
        defer { exporting = false }
        guard let url = URL(string: "\(host)/export") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(
            withJSONObject: ["include": include, "dest": dest])
        do {
            let (data, _) = try await URLSession.shared.data(for: req)
            lastExport = try JSONDecoder().decode(ExportResult.self, from: data)
        } catch {
            exportError = "Export failed. Please try again."
        }
    }

    /// Total size on disk, de-duplicated by path (events.db backs several
    /// categories, so summing per-category would over-count it).
    func totalBytes(for categories: Set<String>? = nil) -> Int {
        var seen = Set<String>(); var total = 0
        for i in items {
            if let categories, !categories.contains(i.category) { continue }
            if seen.insert(i.path).inserted { total += i.bytes }
        }
        return total
    }

    /// Friendly title + SF Symbol for a category.
    static func display(_ category: String) -> (title: String, icon: String) {
        switch category {
        case "activity_events": return ("Activity events", "rectangle.on.rectangle")
        case "annotations_episodes": return ("Annotations & episodes", "text.viewfinder")
        case "skills": return ("Skills / routines", "list.bullet.rectangle")
        case "embeddings": return ("Embeddings", "point.3.connected.trianglepath.dotted")
        case "chat": return ("Chat history", "bubble.left.and.bubble.right")
        case "skillbook": return ("Feedback (skillbook)", "hand.thumbsup")
        case "recall_cache": return ("Recall cache", "clock.arrow.circlepath")
        case "observations": return ("Observations", "waveform.path.ecg")
        case "screenshots": return ("Screenshots (transient)", "camera")
        case "config": return ("Settings", "gearshape")
        default: return (category.replacingOccurrences(of: "_", with: " ").capitalized, "doc")
        }
    }
}
