import SwiftUI

/// Workflows ClipIR has learned, as a clean single-column list of cards with a
/// detail sheet. Replaces the old NavigationSplitView master-detail layout.
struct WorkflowInboxView: View {
    @StateObject private var sopManager = SOPIndexManager()
    @State private var filter: SOPFilter = .all
    @State private var sheetSOP: SOPEntry?

    enum SOPFilter: String, CaseIterable {
        case all = "All"
        case focus = "Focus"
        case passive = "Discovered"
        case agentReady = "Ready"
    }

    // Contra design tokens (system-adaptive)
    private let darkNavy = Color.primary
    private let warmOrange = Color(red: 0.83, green: 0.60, blue: 0.43)   // ClipIR rose-gold accent
    private let goldenYellow = Color(red: 1.0, green: 0.74, blue: 0.07)
    private let warmCream = Color(nsColor: .windowBackgroundColor)
    private let lightGray = Color(nsColor: .controlBackgroundColor)
    private let brightGreen = Color(red: 0.18, green: 0.80, blue: 0.34)
    private let cardRadius: CGFloat = 14
    private let contraBorder: CGFloat = 1.5

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                filterChips
                workflowList
            }
            .padding(26)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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
        .onAppear { sopManager.startPolling() }
        .onDisappear { sopManager.stopPolling() }
        .sheet(item: $sheetSOP) { sop in
            ZStack(alignment: .topTrailing) {
                LinearGradient(colors: [
                    Color(red: 0.13, green: 0.11, blue: 0.12),
                    Color(red: 0.08, green: 0.075, blue: 0.08)],
                    startPoint: .top, endPoint: .bottom).ignoresSafeArea()
                SOPDetailView(sop: sop, sopManager: sopManager)
                    .scrollContentBackground(.hidden)
                Button(action: { sheetSOP = nil }) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold)).foregroundColor(.secondary)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(Color.white.opacity(0.08)))
                        .overlay(Circle().stroke(Color.white.opacity(0.12), lineWidth: 1))
                }
                .buttonStyle(.plain).padding(14)
            }
            .frame(minWidth: 520, minHeight: 560)
            .preferredColorScheme(.dark)
            .environment(\.colorScheme, .dark)
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Routines")
                    .font(BrandFont.text(22, .heavy)).foregroundColor(.primary)
                Text("The repeated steps ClipIR has picked up from how you work.")
                    .font(BrandFont.text(13)).foregroundColor(.secondary)
            }
            Spacer()
            if let index = sopManager.index, index.approved_count + index.draft_count > 0 {
                HStack(spacing: 8) {
                    countPill("\(index.approved_count)", "ready", brightGreen)
                    if index.draft_count > 0 { countPill("\(index.draft_count)", "drafts", warmOrange) }
                }
            }
        }
    }

    private func countPill(_ n: String, _ label: String, _ color: Color) -> some View {
        HStack(spacing: 5) {
            Text(n).font(BrandFont.text(13, .bold)).foregroundColor(color)
            Text(label).font(BrandFont.text(11)).foregroundColor(.secondary)
        }
        .padding(.horizontal, 11).padding(.vertical, 6)
        .background(Capsule().fill(Color.white.opacity(0.05)))
    }

    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(SOPFilter.allCases, id: \.self) { tab in
                    Button(action: { withAnimation(.easeInOut(duration: 0.2)) { filter = tab } }) {
                        Text(tab.rawValue)
                            .font(BrandFont.text(12, .bold))
                            .foregroundColor(filter == tab ? .white : .secondary)
                            .padding(.horizontal, 14).padding(.vertical, 7)
                            .background(Capsule().fill(filter == tab ? warmOrange : Color.white.opacity(0.05)))
                    }.buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private var workflowList: some View {
        if sopManager.allSorted.isEmpty {
            emptyStateNew
        } else if filteredSOPs.isEmpty {
            noMatchNew
        } else {
            LazyVStack(spacing: 10) {
                ForEach(filteredSOPs) { sop in workflowCard(sop) }
            }
        }
    }

    private func workflowCard(_ sop: SOPEntry) -> some View {
        Button(action: { sheetSOP = sop }) {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11).fill(warmOrange.opacity(0.14)).frame(width: 42, height: 42)
                    Image(systemName: sop.sourceIcon).font(BrandFont.text(17)).foregroundColor(warmOrange)
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text(sop.displayTitle).font(BrandFont.text(14, .semibold)).foregroundColor(.primary).lineLimit(2)
                    HStack(spacing: 8) {
                        Text(sop.lifecycleLabel).font(BrandFont.text(10, .bold)).foregroundColor(sop.lifecycleColor)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Capsule().fill(sop.lifecycleColor.opacity(0.16)))
                        if sop.confidence > 0 {
                            Text("\(Int(sop.confidence * 100))% confidence").font(BrandFont.text(11)).foregroundColor(.secondary)
                        }
                        Spacer()
                        Text(sop.relativeTime).font(BrandFont.text(11)).foregroundColor(.secondary)
                    }
                }
                Image(systemName: "chevron.right").font(BrandFont.text(12, .semibold)).foregroundColor(.secondary.opacity(0.6))
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 16).fill(Color.white.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.white.opacity(0.08), lineWidth: 1))
        }.buttonStyle(.plain)
    }

    private var emptyStateNew: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle().fill(warmOrange.opacity(0.14)).frame(width: 72, height: 72)
                Image(systemName: "wand.and.stars").font(BrandFont.text(30)).foregroundColor(warmOrange)
            }
            Text("No workflows yet").font(BrandFont.text(17, .bold)).foregroundColor(.primary)
            Text("As you work, ClipIR notices the steps you repeat and turns them into workflows your agents can reuse. They show up here.")
                .font(BrandFont.text(13)).foregroundColor(.secondary)
                .multilineTextAlignment(.center).lineSpacing(3).frame(maxWidth: 380)
        }
        .frame(maxWidth: .infinity).padding(.top, 70)
    }

    private var noMatchNew: some View {
        VStack(spacing: 10) {
            Image(systemName: "line.3.horizontal.decrease.circle").font(BrandFont.text(24)).foregroundColor(warmOrange)
            Text("No \(filter.rawValue.lowercased()) workflows").font(BrandFont.text(14, .semibold)).foregroundColor(.primary)
        }
        .frame(maxWidth: .infinity).padding(.top, 70)
    }

    // MARK: - Filtering

    private var filteredSOPs: [SOPEntry] {
        switch filter {
        case .all: return sopManager.allSorted
        case .focus: return sopManager.allSorted.filter { $0.source == "focus" }
        case .passive: return sopManager.allSorted.filter { $0.source == "passive" }
        case .agentReady: return sopManager.allSorted.filter { $0.lifecycleState == "agent_ready" }
        }
    }
}

// MARK: - Row

struct SOPRow: View {
    let sop: SOPEntry
    let isSelected: Bool

    @State private var isHovered = false

    // Contra design tokens (system-adaptive)
    private let darkNavy = Color.primary
    private let warmOrange = Color(red: 0.83, green: 0.60, blue: 0.43)   // ClipIR rose-gold accent
    private let goldenYellow = Color(red: 1.0, green: 0.74, blue: 0.07)
    private let warmCream = Color(nsColor: .windowBackgroundColor)
    private let lightGray = Color(nsColor: .controlBackgroundColor)
    private let cardRadius: CGFloat = 14
    private let contraBorder: CGFloat = 1.5

    var body: some View {
        HStack(spacing: 12) {
            // Source icon with Contra border
            ZStack {
                RoundedRectangle(cornerRadius: 9)
                    .fill(
                        isSelected
                            ? goldenYellow.opacity(0.15)
                            : lightGray
                    )
                    .frame(width: 38, height: 38)
                    .overlay(
                        RoundedRectangle(cornerRadius: 9)
                            .stroke(darkNavy.opacity(isSelected ? 0.3 : 0.12), lineWidth: contraBorder)
                    )
                Image(systemName: sop.sourceIcon)
                    .font(BrandFont.text(15))
                    .foregroundColor(isSelected ? warmOrange : darkNavy.opacity(0.5))
            }

            VStack(alignment: .leading, spacing: 5) {
                // Title
                Text(sop.displayTitle)
                    .font(BrandFont.text(13, .medium))
                    .lineLimit(2)
                    .foregroundColor(darkNavy)

                // Metadata row
                HStack(spacing: 6) {
                    // Lifecycle state pill
                    Text(sop.lifecycleLabel)
                        .font(BrandFont.text(9, .bold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(sop.lifecycleColor.opacity(0.1))
                        .foregroundColor(sop.lifecycleColor)
                        .clipShape(Capsule())
                        .overlay(
                            Capsule()
                                .stroke(darkNavy.opacity(0.08), lineWidth: 1)
                        )

                    if sop.confidence > 0 {
                        Text(String(format: "%.0f%%", sop.confidence * 100))
                            .font(BrandFont.text(10))
                            .foregroundColor(darkNavy.opacity(0.5))
                    }

                    Spacer()

                    Text(sop.relativeTime)
                        .font(BrandFont.text(10))
                        .foregroundColor(darkNavy.opacity(0.35))
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(
                    isSelected
                        ? goldenYellow.opacity(0.15)
                        : (isHovered ? lightGray : Color.clear)
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(
                    isSelected ? darkNavy.opacity(0.15) : Color.clear,
                    lineWidth: contraBorder
                )
        )
        .padding(.horizontal, 6)
        .onHover { isHovered = $0 }
    }
}

// MARK: - Confidence bar

struct ConfidenceBar: View {
    let value: Double

    private let darkNavy = Color.primary
    private let warmOrange = Color(red: 0.83, green: 0.60, blue: 0.43)   // ClipIR rose-gold accent

    var body: some View {
        GeometryReader { _ in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(darkNavy.opacity(0.08))
                RoundedRectangle(cornerRadius: 2)
                    .fill(warmOrange.opacity(value >= 0.8 ? 0.7 : 0.4))
                    .frame(width: CGFloat(value) * 30)
            }
        }
        .frame(width: 30, height: 4)
    }
}

// MARK: - Status Badge

struct StatusBadge: View {
    let status: String

    private let darkNavy = Color.primary

    var body: some View {
        Text(status.capitalized)
            .font(BrandFont.text(9, .bold))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(darkNavy.opacity(0.06))
            .foregroundColor(darkNavy.opacity(0.6))
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .stroke(darkNavy.opacity(0.12), lineWidth: 1)
            )
    }
}

// MARK: - Stat Pill (header)

struct StatPill: View {
    let count: Int
    let label: String

    // Contra tokens passed from parent for flexibility
    private let navyColor: Color
    private let accentColor: Color

    /// Approved-style pill (green accent).
    init(count: Int, label: String, darkNavy: Color, brightGreen: Color) {
        self.count = count
        self.label = label
        self.navyColor = darkNavy
        self.accentColor = brightGreen
    }

    /// Draft/warning-style pill (orange accent).
    init(count: Int, label: String, darkNavy: Color, warmOrange: Color) {
        self.count = count
        self.label = label
        self.navyColor = darkNavy
        self.accentColor = warmOrange
    }

    var body: some View {
        HStack(spacing: 3) {
            Text("\(count)")
                .font(BrandFont.text(10, .bold))
            Text(label)
                .font(BrandFont.text(9, .medium))
        }
        .lineLimit(1)
        .fixedSize()
        .foregroundColor(navyColor)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(accentColor.opacity(0.12))
        .clipShape(Capsule())
        .overlay(
            Capsule()
                .stroke(navyColor.opacity(0.12), lineWidth: 1.5)
        )
    }
}
