import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// The "Your Data" pane: a live inventory of what ClipIR has captured, and a
/// transparent, user-controlled export. Reads the worker's /inventory and writes
/// a study bundle via /export to a location the user picks. Nothing is uploaded.
struct YourDataView: View {
    @StateObject private var model = StudyDataModel()
    @State private var selected: Set<String> = []
    @State private var didInit = false

    private let rose = Color(red: 0.83, green: 0.60, blue: 0.43)
    private let card = Color.white.opacity(0.05)
    private let stroke = Color.white.opacity(0.09)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                if model.loading && model.items.isEmpty {
                    ProgressView().controlSize(.small).padding(.vertical, 24)
                } else if let e = model.loadError, model.items.isEmpty {
                    infoBox(e, systemImage: "exclamationmark.triangle", tint: .orange)
                } else {
                    inventoryCard
                    exportCard
                }
                footer
            }
            .padding(24)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .task {
            guard !didInit else { return }
            didInit = true
            await model.loadInventory()
            selected = Set(model.items.map(\.category).filter { $0 != "screenshots" })
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Your Data").font(BrandFont.title(26, .bold)).foregroundColor(.white)
            Text("Everything ClipIR has captured lives on this Mac. Review it here, and export a study bundle you fully control. Nothing is uploaded.")
                .font(BrandFont.text(13)).foregroundColor(.white.opacity(0.6))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var inventoryCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("What's captured").font(BrandFont.text(13, .bold)).foregroundColor(.white.opacity(0.8))
                Spacer()
                Button { Task { await model.loadInventory() } } label: {
                    Label("Refresh", systemImage: "arrow.clockwise").font(BrandFont.text(11, .semibold))
                }.buttonStyle(.plain).foregroundColor(.white.opacity(0.6))
            }.padding(.bottom, 10)
            ForEach(model.items) { item in
                inventoryRow(item)
                if item.id != model.items.last?.id { Divider().overlay(stroke) }
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 16).fill(card))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(stroke, lineWidth: 1))
    }

    private func inventoryRow(_ item: StudyDataModel.InventoryItem) -> some View {
        let d = StudyDataModel.display(item.category)
        let exportable = item.category != "screenshots"
        return HStack(spacing: 12) {
            if exportable {
                Button { toggle(item.category) } label: {
                    Image(systemName: selected.contains(item.category) ? "checkmark.square.fill" : "square")
                        .foregroundColor(selected.contains(item.category) ? rose : .white.opacity(0.35))
                }.buttonStyle(.plain).frame(width: 20)
            } else {
                Color.clear.frame(width: 20)
            }
            Image(systemName: d.icon).foregroundColor(rose).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(d.title).font(BrandFont.text(13, .semibold)).foregroundColor(.white)
                Text(item.what).font(BrandFont.text(11)).foregroundColor(.white.opacity(0.5))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                if let c = item.count {
                    Text("\(c) \(item.unit)").font(BrandFont.text(12, .medium)).foregroundColor(.white.opacity(0.8))
                } else {
                    Text(item.unit).font(BrandFont.text(11)).foregroundColor(.white.opacity(0.4))
                }
                Text(byteStr(item.bytes)).font(BrandFont.text(10)).foregroundColor(.white.opacity(0.4))
            }
        }.padding(.vertical, 8)
    }

    private var exportCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Export a study bundle").font(BrandFont.text(13, .bold)).foregroundColor(.white.opacity(0.8))
            Text("A single zip with the categories you check above, plus a manifest and derived measures. You choose the file location; nothing leaves this Mac until you do.")
                .font(BrandFont.text(11)).foregroundColor(.white.opacity(0.5)).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Image(systemName: "shippingbox").foregroundColor(rose)
                Text("\(selected.count) categories, about \(byteStr(model.totalBytes(for: selected)))")
                    .font(BrandFont.text(12, .medium)).foregroundColor(.white.opacity(0.85))
            }
            HStack(spacing: 10) {
                Button(action: chooseAndExport) {
                    HStack(spacing: 7) {
                        if model.exporting { ProgressView().controlSize(.small) }
                        else { Image(systemName: "square.and.arrow.up") }
                        Text(model.exporting ? "Exporting…" : "Choose destination and export…")
                            .font(BrandFont.text(12, .bold))
                    }
                    .foregroundColor(.white).padding(.horizontal, 16).padding(.vertical, 9)
                    .background(Capsule().fill(selected.isEmpty ? rose.opacity(0.3) : rose))
                }.buttonStyle(.plain).disabled(selected.isEmpty || model.exporting)
                if let r = model.lastExport {
                    Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: r.path)]) } label: {
                        Label("Reveal", systemImage: "folder").font(BrandFont.text(11, .semibold))
                    }.buttonStyle(.plain).foregroundColor(.white.opacity(0.7))
                }
            }
            if let r = model.lastExport {
                infoBox("Saved \((r.path as NSString).lastPathComponent), \(byteStr(r.bytes)), \(r.included.count) items",
                        systemImage: "checkmark.circle.fill", tint: .green)
            }
            if let e = model.exportError { infoBox(e, systemImage: "exclamationmark.triangle", tint: .orange) }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 16).fill(card))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(stroke, lineWidth: 1))
    }

    private var footer: some View {
        HStack(spacing: 14) {
            Button { openStorage() } label: {
                Label("Open storage folder", systemImage: "folder").font(BrandFont.text(11, .semibold))
            }.buttonStyle(.plain).foregroundColor(.white.opacity(0.6))
            Spacer()
            HStack(spacing: 5) { Image(systemName: "lock.fill"); Text("Nothing is uploaded") }
                .font(BrandFont.text(11)).foregroundColor(.white.opacity(0.4))
        }
    }

    // MARK: - Helpers

    private func toggle(_ c: String) {
        if selected.contains(c) { selected.remove(c) } else { selected.insert(c) }
    }
    private func byteStr(_ b: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(b), countStyle: .file)
    }
    private func openStorage() {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/clipir")
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: dir.path)
    }
    private func chooseAndExport() {
        let panel = NSSavePanel()
        let stamp = ISO8601DateFormatter().string(from: Date()).prefix(10)
        panel.nameFieldStringValue = "clipir-study-\(stamp).zip"
        panel.allowedContentTypes = [UTType.zip]
        panel.canCreateDirectories = true
        panel.begin { resp in
            guard resp == .OK, let url = panel.url else { return }
            Task { await model.export(include: Array(selected), dest: url.path) }
        }
    }
    private func infoBox(_ text: String, systemImage: String, tint: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage).foregroundColor(tint)
            Text(text).font(BrandFont.text(11)).foregroundColor(.white.opacity(0.78))
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(tint.opacity(0.10)))
    }
}
