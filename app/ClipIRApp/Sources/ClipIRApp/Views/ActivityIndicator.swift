import SwiftUI

/// A calm, animated activity indicator — ClipIR's answer to the Claude Code
/// "thinking" shimmer. Replaces the hard colored status dot.
///
/// - `watching`:  a soft breathing dot (quietly keeping your context)
/// - `thinking`:  a three-dot wave (the worker is making sense of things)
/// - `paused`:    a still hollow ring
/// - `attention`: a gently pulsing amber dot (needs permission / not running)
struct ActivityIndicator: View {
    enum Mode: Equatable { case watching, thinking, paused, attention }

    let mode: Mode
    /// Show the text label beside the glyph (false = glyph only, for tight spots).
    var showsLabel: Bool = true

    private let roseGold = Color(red: 0.83, green: 0.60, blue: 0.43)
    private let amber = Color(red: 0.92, green: 0.57, blue: 0.20)
    @State private var phase = false

    var body: some View {
        HStack(spacing: 7) {
            glyph.frame(width: glyphWidth, height: 10, alignment: .leading)
            if showsLabel {
                Text(label)
                    .font(BrandFont.text(11, .semibold))
                    .foregroundColor(tint.opacity(0.95))
                    .fixedSize()
            }
        }
        .onAppear { phase = true }
    }

    private var glyphWidth: CGFloat { mode == .thinking ? 21 : 16 }

    private var tint: Color {
        switch mode {
        case .watching, .thinking: return roseGold
        case .paused:    return .secondary
        case .attention: return amber
        }
    }

    private var label: String {
        switch mode {
        case .watching:  return "Watching"
        case .thinking:  return "Thinking"
        case .paused:    return "Paused"
        case .attention: return "Needs setup"
        }
    }

    @ViewBuilder
    private var glyph: some View {
        switch mode {
        case .watching:
            ZStack(alignment: .leading) {
                Circle()
                    .fill(roseGold.opacity(0.35))
                    .frame(width: 9, height: 9)
                    .scaleEffect(phase ? 2.1 : 0.9)
                    .opacity(phase ? 0 : 0.6)
                    .animation(.easeOut(duration: 1.7).repeatForever(autoreverses: false), value: phase)
                Circle().fill(roseGold).frame(width: 7, height: 7)
                    .padding(.leading, 1)
            }
        case .thinking:
            HStack(spacing: 3) {
                ForEach(0..<3, id: \.self) { i in
                    Circle()
                        .fill(roseGold)
                        .frame(width: 5, height: 5)
                        .opacity(phase ? 1 : 0.25)
                        .scaleEffect(phase ? 1 : 0.6)
                        .animation(
                            .easeInOut(duration: 0.6)
                                .repeatForever(autoreverses: true)
                                .delay(Double(i) * 0.18),
                            value: phase
                        )
                }
            }
        case .paused:
            Circle()
                .stroke(Color.secondary.opacity(0.6), lineWidth: 1.5)
                .frame(width: 7, height: 7)
        case .attention:
            Circle().fill(amber).frame(width: 7, height: 7)
                .opacity(phase ? 1 : 0.45)
                .animation(.easeInOut(duration: 0.85).repeatForever(autoreverses: true), value: phase)
        }
    }
}
