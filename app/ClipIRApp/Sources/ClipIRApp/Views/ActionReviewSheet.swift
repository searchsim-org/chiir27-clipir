import SwiftUI

/// The approval step before an action runs. The user reviews and edits the
/// concrete details ClipIR inferred (title, time, who, body), then confirms —
/// at which point it's executed for real via `ActionExecutor`. Nothing happens
/// until the user presses the confirm button here.
struct ActionReviewSheet: View {
    let proposal: Proposal
    /// Called once the action succeeds, so the caller can clear it from the list.
    var onExecuted: (Proposal) -> Void

    @Environment(\.dismiss) private var dismiss

    private let roseGold = Color(red: 0.83, green: 0.60, blue: 0.43)
    private let cardFill = Color.white.opacity(0.05)
    private let cardStroke = Color.white.opacity(0.08)

    @State private var title = ""
    @State private var date = Date()
    @State private var durationMin = 30
    @State private var attendees = ""
    @State private var emailTo = ""
    @State private var subject = ""
    @State private var emailBody = ""

    @State private var running = false
    @State private var resultMessage: String?
    @State private var resultOK = false

    private var kind: String { proposal.kind }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch kind {
                    case "calendar_invite": calendarFields
                    case "draft_email": emailFields
                    default: reminderFields
                    }
                    if let resultMessage {
                        Label(resultMessage, systemImage: resultOK ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .font(BrandFont.text(12))
                            .foregroundColor(resultOK ? .green : .orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(20)
            }
            footer
        }
        .frame(width: 460, height: 520)
        .background(
            LinearGradient(colors: [Color(red: 0.17, green: 0.14, blue: 0.15),
                                    Color(red: 0.06, green: 0.055, blue: 0.06)],
                           startPoint: .top, endPoint: .bottom)
        )
        .preferredColorScheme(.dark)
        .environment(\.colorScheme, .dark)
        .onAppear(perform: prefill)
    }

    // MARK: Sections

    private var header: some View {
        HStack(spacing: 11) {
            Image(systemName: icon).font(.system(size: 18)).foregroundColor(roseGold)
            VStack(alignment: .leading, spacing: 1) {
                Text(headerTitle).font(BrandFont.text(15, .bold)).foregroundColor(.primary)
                Text("Review before it runs").font(BrandFont.text(11)).foregroundColor(.secondary)
            }
            Spacer()
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundColor(.secondary)
                    .padding(7).background(Circle().fill(Color.white.opacity(0.06)))
            }.buttonStyle(.plain)
        }
        .padding(16)
        .background(Color.black.opacity(0.18))
    }

    private var calendarFields: some View {
        VStack(alignment: .leading, spacing: 16) {
            field("Title") { TextField("Meeting", text: $title).textFieldStyle(.plain) }
            field("When") {
                DatePicker("", selection: $date).labelsHidden().datePickerStyle(.compact)
            }
            field("Duration") {
                Stepper("\(durationMin) min", value: $durationMin, in: 15...240, step: 15)
                    .font(BrandFont.text(13))
            }
            field("With (optional)") { TextField("Names, comma-separated", text: $attendees).textFieldStyle(.plain) }
        }
    }

    private var emailFields: some View {
        VStack(alignment: .leading, spacing: 16) {
            field("To") { TextField("name@example.com", text: $emailTo).textFieldStyle(.plain) }
            field("Subject") { TextField("Subject", text: $subject).textFieldStyle(.plain) }
            field("Body") {
                TextEditor(text: $emailBody)
                    .font(BrandFont.text(13)).scrollContentBackground(.hidden)
                    .frame(minHeight: 140).foregroundColor(.primary)
            }
        }
    }

    private var reminderFields: some View {
        VStack(alignment: .leading, spacing: 16) {
            field("Remind me to") { TextField("…", text: $title).textFieldStyle(.plain) }
            field("When") {
                DatePicker("", selection: $date).labelsHidden().datePickerStyle(.compact)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Spacer()
            if resultOK {
                Button("Done") { dismiss() }
                    .buttonStyle(PrimaryActionButton(tint: roseGold))
            } else {
                Button("Cancel") { dismiss() }.buttonStyle(.plain).foregroundColor(.secondary)
                Button(action: run) {
                    HStack(spacing: 6) {
                        if running { ProgressView().controlSize(.small) }
                        Text(confirmLabel)
                    }
                }
                .buttonStyle(PrimaryActionButton(tint: roseGold))
                .disabled(running)
            }
        }
        .padding(16)
        .background(Color.black.opacity(0.18))
    }

    private func field<Content: View>(_ label: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label.uppercased()).font(BrandFont.text(10, .bold)).foregroundColor(.secondary)
            content()
                .font(BrandFont.text(13)).foregroundColor(.primary)
                .padding(.horizontal, 11).padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 10).fill(cardFill))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(cardStroke, lineWidth: 1))
        }
    }

    // MARK: Behaviour

    private func prefill() {
        let p = proposal.payload
        switch kind {
        case "calendar_invite":
            title = p?.title ?? proposal.title
            attendees = (p?.attendees ?? []).joined(separator: ", ")
            durationMin = p?.duration_min ?? 30
            date = WhenParser.parse(p?.suggested_when ?? "", base: Date())
        case "draft_email":
            emailTo = (p?.to ?? []).joined(separator: ", ")
            subject = p?.subject ?? ""
            emailBody = p?.body_hint ?? ""
        default:
            title = p?.what ?? proposal.title
            date = WhenParser.parse(p?.when ?? "", base: Date())
        }
    }

    private func run() {
        running = true
        resultMessage = nil
        let people = attendees.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let recipients = emailTo.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let useGemini = ActionConfig.backend() == .gemini
        Task {
            let outcome: ActionExecutor.Outcome
            if useGemini {
                let action: [String: Any] = [
                    "kind": kind,
                    "title": title,
                    "when": ISO8601DateFormatter().string(from: date),
                    "duration_min": durationMin,
                    "attendees": people,
                    "to": recipients,
                    "subject": subject,
                    "body": emailBody,
                    "what": title,
                ]
                outcome = await ActionExecutor.runViaGemini(action)
            } else {
                switch kind {
                case "calendar_invite":
                    outcome = await ActionExecutor.addCalendarEvent(
                        title: title, start: date, durationMinutes: durationMin,
                        attendees: people, notes: proposal.summary)
                case "draft_email":
                    outcome = ActionExecutor.openEmailDraft(to: recipients, subject: subject, body: emailBody)
                default:
                    outcome = await ActionExecutor.addReminder(title: title, due: date, notes: "")
                }
            }
            await MainActor.run {
                running = false
                resultMessage = outcome.message
                resultOK = outcome.ok
                if outcome.ok { onExecuted(proposal) }
            }
        }
    }

    // MARK: Labels

    private var icon: String {
        switch kind {
        case "calendar_invite": return "calendar.badge.plus"
        case "draft_email": return "envelope"
        default: return "bell"
        }
    }
    private var headerTitle: String {
        switch kind {
        case "calendar_invite": return "Add to calendar"
        case "draft_email": return "Draft email"
        default: return "Add reminder"
        }
    }
    private var confirmLabel: String {
        switch kind {
        case "calendar_invite": return "Add to Calendar"
        case "draft_email": return "Open draft"
        default: return "Add reminder"
        }
    }
}

/// Rose-gold pill button used for the confirm action.
private struct PrimaryActionButton: ButtonStyle {
    let tint: Color
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(BrandFont.text(13, .bold)).foregroundColor(.white)
            .padding(.horizontal, 16).padding(.vertical, 9)
            .background(Capsule().fill(tint.opacity(configuration.isPressed ? 0.75 : 1)))
    }
}

/// Best-effort conversion of a loose "when" phrase ("tomorrow", "3pm",
/// "next week", "Tuesday") into a concrete date. The review sheet's DatePicker
/// lets the user correct it, so this only needs a sensible starting point.
enum WhenParser {
    static func parse(_ raw: String, base: Date) -> Date {
        let cal = Calendar.current
        let s = raw.lowercased()
        var day = cal.startOfDay(for: base)

        if s.contains("tomorrow") { day = cal.date(byAdding: .day, value: 1, to: day) ?? day }
        else if s.contains("next week") { day = cal.date(byAdding: .day, value: 7, to: day) ?? day }
        else if let wd = weekday(in: s) { day = nextWeekday(wd, after: base, cal: cal) }
        else if !s.contains("today") && !s.contains("tonight") {
            // No explicit day → default to tomorrow so it's not in the past.
            day = cal.date(byAdding: .day, value: 1, to: day) ?? day
        }

        // Time of day.
        var hour = 10, minute = 0
        if s.contains("tonight") { hour = 19 }
        if let t = time(in: s) { hour = t.0; minute = t.1 }
        return cal.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? base
    }

    private static func weekday(in s: String) -> Int? {
        let names = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
        for (i, n) in names.enumerated() where s.contains(n) { return i + 1 } // 1 = Sunday
        return nil
    }

    private static func nextWeekday(_ weekday: Int, after base: Date, cal: Calendar) -> Date {
        var d = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: base)) ?? base
        for _ in 0..<7 {
            if cal.component(.weekday, from: d) == weekday { return d }
            d = cal.date(byAdding: .day, value: 1, to: d) ?? d
        }
        return d
    }

    /// Pulls "3pm", "3:30 pm", "15:00" out of the phrase.
    private static func time(in s: String) -> (Int, Int)? {
        let pattern = #"(\d{1,2})(?::(\d{2}))?\s*(am|pm)?"#
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        func grp(_ i: Int) -> String? {
            guard let r = Range(m.range(at: i), in: s) else { return nil }
            return String(s[r])
        }
        guard let hStr = grp(1), var h = Int(hStr) else { return nil }
        let minute = grp(2).flatMap { Int($0) } ?? 0
        let ampm = grp(3)
        // Bare numbers like a lone "30" aren't times; require am/pm or a colon.
        if ampm == nil && grp(2) == nil { return nil }
        if ampm == "pm" && h < 12 { h += 12 }
        if ampm == "am" && h == 12 { h = 0 }
        guard (0...23).contains(h), (0...59).contains(minute) else { return nil }
        return (h, minute)
    }
}
