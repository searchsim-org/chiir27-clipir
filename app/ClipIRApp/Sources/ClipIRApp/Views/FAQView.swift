import SwiftUI

/// ClipIR help — plain answers about what ClipIR does, in the brand dark style.
struct FAQView: View {
    @State private var expandedId: String?

    private let roseGold = Color(red: 0.83, green: 0.60, blue: 0.43)
    private let cardFill = Color.white.opacity(0.05)
    private let cardStroke = Color.white.opacity(0.08)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 9) {
                        Image(systemName: "paperclip")
                            .font(BrandFont.text(18, .semibold)).foregroundColor(roseGold)
                        Text("How ClipIR works")
                            .font(BrandFont.title(24, .heavy)).foregroundColor(.primary)
                    }
                    Text("Short answers to the things people ask.")
                        .font(BrandFont.text(13)).foregroundColor(.secondary)
                }

                ForEach(sections) { section in
                    VStack(alignment: .leading, spacing: 9) {
                        HStack(spacing: 8) {
                            Image(systemName: section.icon)
                                .font(BrandFont.text(12, .semibold)).foregroundColor(roseGold)
                            Text(section.title)
                                .font(BrandFont.text(12, .bold)).foregroundColor(.secondary)
                                .textCase(.uppercase)
                        }
                        VStack(spacing: 8) {
                            ForEach(section.items) { faqRow($0) }
                        }
                    }
                }
            }
            .padding(28)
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
    }

    private func faqRow(_ item: FAQItem) -> some View {
        let open = expandedId == item.id
        return VStack(alignment: .leading, spacing: 0) {
            Button(action: { withAnimation(.easeInOut(duration: 0.18)) { expandedId = open ? nil : item.id } }) {
                HStack(alignment: .top, spacing: 10) {
                    Text(item.question)
                        .font(BrandFont.text(14, .semibold)).foregroundColor(.primary)
                        .multilineTextAlignment(.leading)
                    Spacer()
                    Image(systemName: open ? "minus" : "plus")
                        .font(BrandFont.text(11, .bold)).foregroundColor(roseGold).padding(.top, 2)
                }
                .padding(14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open {
                Text(item.answer)
                    .font(BrandFont.text(13)).foregroundColor(.secondary).lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14).padding(.bottom, 14)
            }
        }
        .background(RoundedRectangle(cornerRadius: 14).fill(cardFill))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(open ? roseGold.opacity(0.3) : cardStroke, lineWidth: 1))
    }

    private var sections: [FAQSection] {
        [
            FAQSection(id: "basics", title: "The basics", icon: "sparkles", items: [
                FAQItem(id: "what", question: "What is ClipIR?",
                    answer: "ClipIR quietly keeps track of what you were doing on your Mac. When you come back, it shows you where you stopped, who you were with, and what is next. It can also draft the follow-up for you to approve."),
                FAQItem(id: "watching", question: "What do Watching and Paused mean?",
                    answer: "Watching means ClipIR is recording your context in the background so it can remember it later. Paused means it is not recording anything. Toggle it from the menu bar or Settings any time."),
                FAQItem(id: "private", question: "Is my data private?",
                    answer: "Yes. Everything stays on your Mac. Screens are read by a local model, recall runs locally, and nothing is sent to the cloud unless you choose a cloud model yourself in Settings. You can pause or wipe your data whenever you want."),
            ]),
            FAQSection(id: "using", title: "Using it", icon: "rectangle.3.group", items: [
                FAQItem(id: "recall", question: "What is \"Pick up where you left off\"?",
                    answer: "It is a short summary of your recent work: the apps and docs you had open, the people involved, and a suggested next step. Open ClipIR and it is the first thing you see."),
                FAQItem(id: "workflows", question: "What are Workflows?",
                    answer: "As you work, ClipIR notices steps you repeat and turns them into reusable workflows. Your connected AI assistants can read these so they can do the task the way you would."),
                FAQItem(id: "empty", question: "Why is everything empty at first?",
                    answer: "ClipIR has to watch and make sense of a bit of your activity before recall, the digest, and workflows have anything to show. It reads your captured screens with a local model in the background, so give it a little time after you start Watching."),
            ]),
            FAQSection(id: "ask", title: "What you can ask", icon: "text.bubble", items: [
                FAQItem(id: "how", question: "How do I tell it to do something?",
                    answer: "Type a plain request in the Home chat. ClipIR runs it on your Mac and tells you what happened. If it can't do something, it says so rather than pretending."),
                FAQItem(id: "commands", question: "What can it do?",
                    answer: "Open apps, files, and links; find files by type, size, name, date, or folder (\"find PDFs over 10 MB modified this week\"); reveal a file in Finder; search the web; take a screenshot; lock or sleep the screen; quit an app; set the volume; control music; toggle dark mode; make a note or folder; copy or read the clipboard; empty the Trash (with a confirmation); set a timer; and start or stop a recording."),
                FAQItem(id: "actions", question: "Will it act without asking?",
                    answer: "No. Calendar events, reminders, and emails are shown for you to review and confirm first, and irreversible things like emptying the Trash ask before they run. Some actions ask macOS for permission (Automation) the first time."),
            ]),
            FAQSection(id: "model", title: "The AI model", icon: "cpu", items: [
                FAQItem(id: "which", question: "What model does it use?",
                    answer: "By default a small model that runs on your Mac through Ollama (gemma4). You can switch to a cloud provider (OpenAI, Anthropic, or Google) in Settings, AI Model, if you would rather use a hosted model."),
                FAQItem(id: "ram", question: "Why does it use memory?",
                    answer: "Running an AI model locally needs RAM while it works. ClipIR releases that memory when it has been idle for a couple of minutes. If you want a lighter footprint, pick a smaller model in Settings."),
            ]),
            FAQSection(id: "assistants", title: "Your AI assistants", icon: "wand.and.stars", items: [
                FAQItem(id: "connect", question: "How do I connect an assistant?",
                    answer: "Open Settings, Assistants. ClipIR detects tools like Claude Code, Cursor, Codex, and OpenClaw. Press Connect and it adds ClipIR to that tool over MCP. Press Disconnect to remove it."),
                FAQItem(id: "mcp", question: "What is MCP?",
                    answer: "MCP is a standard way for AI tools to read from outside sources. ClipIR exposes what it has learned over MCP, so a connected assistant can look up your workflows and context when it helps you."),
            ]),
            FAQSection(id: "trouble", title: "If something is off", icon: "wrench.and.screwdriver", items: [
                FAQItem(id: "perms", question: "It says it needs permission",
                    answer: "ClipIR needs Screen Recording and Accessibility to see your work. Open System Settings, Privacy & Security, and turn ClipIR on for both. Then quit and reopen ClipIR."),
                FAQItem(id: "data", question: "Where is my data kept?",
                    answer: "Captured activity lives in ~/Library/Application Support/clipir, and what ClipIR learns lives in ~/.clipir/knowledge. Settings, Data & Privacy has a button to open the folder."),
            ]),
        ]
    }
}

private struct FAQSection: Identifiable {
    let id: String
    let title: String
    let icon: String
    let items: [FAQItem]
}

private struct FAQItem: Identifiable {
    let id: String
    let question: String
    let answer: String
}
