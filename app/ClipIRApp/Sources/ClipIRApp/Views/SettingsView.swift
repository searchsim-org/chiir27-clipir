import SwiftUI
import AppKit
import ServiceManagement

/// ClipIR settings — a grouped, Claude-Code-style settings surface shown as a
/// sidebar tab in the main window: capture control, a configurable AI model,
/// the connected assistants (moved here from the menu bar), data/privacy, and
/// about. Renders inside MainWindowView, so it inherits the dark theme.
struct SettingsView: View {
    @EnvironmentObject var appState: AppState
    @StateObject private var agents = AgentDetector()

    private let roseGold = Color(red: 0.83, green: 0.60, blue: 0.43)
    private let cardFill = Color.white.opacity(0.05)
    private let cardStroke = Color.white.opacity(0.08)

    // AI model config (loaded from config.toml)
    @State private var modeLocal = true
    @State private var provider = "openai"
    @State private var apiKey = ""
    @State private var installedModels: [String] = []
    @State private var localModel = ""
    @State private var saveResult: Bool?
    @State private var launchAtLogin = false
    @State private var showClearConfirm = false
    @State private var actionBackend: ActionConfig.Backend = .local
    @State private var geminiKey = ""
    @State private var actionSaveResult: Bool?

    private struct Provider { let id, name, env, model: String }
    private let providers = [
        Provider(id: "openai", name: "OpenAI", env: "OPENAI_API_KEY", model: "gpt-4.1-mini"),
        Provider(id: "anthropic", name: "Anthropic", env: "ANTHROPIC_API_KEY", model: "claude-sonnet-4-6-20260320"),
        Provider(id: "google", name: "Google", env: "GOOGLE_API_KEY", model: "gemini-2.5-flash"),
    ]
    private var currentProvider: Provider { providers.first { $0.id == provider } ?? providers[0] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("Settings")
                    .font(BrandFont.text(22, .heavy)).foregroundColor(.primary)

                section("GENERAL") { generalRows }
                section("CAPTURE") { captureRows }
                section("AI MODEL") { modelRows }
                section("ACTIONS") { actionRows }
                section("ASSISTANTS") { assistantRows }
                section("DATA & PRIVACY") { dataRows }
                section("ABOUT") { aboutRows }
            }
            .padding(28)
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { agents.detect(); appState.refreshStatus(); loadModelConfig(); loadGeneral(); actionBackend = ActionConfig.backend() }
    }

    // MARK: - Actions

    private var actionRows: some View {
        VStack(spacing: 0) {
            row {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Run actions").font(BrandFont.text(14)).foregroundColor(.primary)
                        Spacer()
                        Picker("", selection: $actionBackend) {
                            Text("On this Mac").tag(ActionConfig.Backend.local)
                            Text("Gemini").tag(ActionConfig.Backend.gemini)
                        }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                        .onChange(of: actionBackend) { ActionConfig.setBackend($0); actionSaveResult = nil }
                    }
                    Text(actionBackend == .local
                         ? "Calendar events and reminders are created on this Mac (EventKit); emails open a draft in your mail app. No cloud, no keys."
                         : "Gemini Computer Use drives a real UI to carry out the action. Cloud-based and needs an API key.")
                        .font(BrandFont.text(11)).foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if actionBackend == .gemini {
                rowDivider
                row {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Gemini API key").font(BrandFont.text(14)).foregroundColor(.primary)
                        SecureField("Paste your Google AI Studio key", text: $geminiKey)
                            .textFieldStyle(.plain).font(BrandFont.text(12)).foregroundColor(.primary)
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.25)))
                        Text("Stored in your keychain. Model: \(ActionConfig.defaultGeminiModel)")
                            .font(BrandFont.text(11)).foregroundColor(.secondary)
                    }
                }
                rowDivider
                row {
                    HStack(spacing: 10) {
                        Button(action: saveGeminiKey) {
                            Text("Save").font(BrandFont.text(13, .bold)).foregroundColor(.white)
                                .padding(.horizontal, 20).padding(.vertical, 8)
                                .background(Capsule().fill(geminiKey.count < 8 ? roseGold.opacity(0.3) : roseGold))
                        }.buttonStyle(.plain).disabled(geminiKey.count < 8)
                        if let ok = actionSaveResult {
                            Label(ok ? "Saved" : "Failed", systemImage: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .font(BrandFont.text(12, .semibold)).foregroundColor(ok ? .green : .red)
                        }
                        Spacer()
                    }
                }
            }
        }
    }

    private func saveGeminiKey() {
        ActionConfig.storeGeminiKey(geminiKey)
        ActionConfig.setBackend(.gemini)
        actionSaveResult = true
    }

    // MARK: - General

    private var generalRows: some View {
        VStack(spacing: 0) {
            row {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Launch at login").font(BrandFont.text(14)).foregroundColor(.primary)
                        Text("Open ClipIR automatically when you sign in.")
                            .font(BrandFont.text(12)).foregroundColor(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: $launchAtLogin).labelsHidden()
                        .toggleStyle(.switch).tint(roseGold)
                        .onChange(of: launchAtLogin) { setLaunchAtLogin($0) }
                }
            }
            rowDivider
            row {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Updates").font(BrandFont.text(14)).foregroundColor(.primary)
                        Text("Check for a newer version of ClipIR.")
                            .font(BrandFont.text(12)).foregroundColor(.secondary)
                    }
                    Spacer()
                    Button(action: { (NSApp.delegate as? AppDelegate)?.checkForUpdates() }) {
                        Text("Check now").font(BrandFont.text(13, .bold)).foregroundColor(.primary)
                            .padding(.horizontal, 16).padding(.vertical, 8)
                            .background(Capsule().fill(Color.white.opacity(0.07)))
                    }.buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Section shell

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(BrandFont.text(11, .bold)).foregroundColor(.secondary).tracking(1)
            VStack(spacing: 0) { content() }
                .background(RoundedRectangle(cornerRadius: 14).fill(cardFill))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(cardStroke, lineWidth: 1))
        }
    }

    private func row<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        content().padding(.horizontal, 16).padding(.vertical, 13)
    }

    private var rowDivider: some View { Divider().overlay(Color.white.opacity(0.06)).padding(.leading, 16) }

    // MARK: - Capture

    private var captureRows: some View {
        row {
            HStack(spacing: 12) {
                ActivityIndicator(mode: appState.userStopped ? .paused : .watching)
                VStack(alignment: .leading, spacing: 2) {
                    Text(appState.userStopped ? "Paused" : "Watching")
                        .font(BrandFont.text(14, .semibold)).foregroundColor(.primary)
                    Text(appState.userStopped ? "ClipIR is not recording right now."
                                              : "ClipIR is remembering your work.")
                        .font(BrandFont.text(12)).foregroundColor(.secondary)
                }
                Spacer()
                Button(action: toggleCapture) {
                    Text(appState.userStopped ? "Start" : "Pause")
                        .font(BrandFont.text(13, .bold)).foregroundColor(.white)
                        .padding(.horizontal, 16).padding(.vertical, 8)
                        .background(Capsule().fill(roseGold))
                }.buttonStyle(.plain)
            }
        }
    }

    // MARK: - AI model

    private var modelRows: some View {
        VStack(spacing: 0) {
            row {
                HStack {
                    Text("Run on").font(BrandFont.text(14)).foregroundColor(.primary)
                    Spacer()
                    Picker("", selection: $modeLocal) {
                        Text("This Mac").tag(true)
                        Text("Cloud").tag(false)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
            }
            rowDivider
            if modeLocal { localModelRows } else { cloudModelRows }
        }
    }

    @ViewBuilder
    private var localModelRows: some View {
        if installedModels.isEmpty {
            row {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.circle").foregroundColor(roseGold)
                    Text("No local models found. Download one in the walkthrough, or install Ollama and pull a model.")
                        .font(BrandFont.text(12)).foregroundColor(.secondary)
                    Spacer()
                }
            }
        } else {
            row {
                HStack {
                    Text("Model").font(BrandFont.text(14)).foregroundColor(.primary)
                    Spacer()
                    Picker("", selection: $localModel) {
                        ForEach(installedModels, id: \.self) { Text($0).tag($0) }
                    }.labelsHidden().fixedSize()
                }
            }
            rowDivider
            row { saveRow { saveLocal() } }
        }
    }

    private var cloudModelRows: some View {
        VStack(spacing: 0) {
            row {
                HStack {
                    Text("Provider").font(BrandFont.text(14)).foregroundColor(.primary)
                    Spacer()
                    Picker("", selection: $provider) {
                        ForEach(providers, id: \.id) { Text($0.name).tag($0.id) }
                    }.labelsHidden().fixedSize()
                }
            }
            rowDivider
            row {
                VStack(alignment: .leading, spacing: 6) {
                    Text("API key").font(BrandFont.text(14)).foregroundColor(.primary)
                    SecureField("Paste your \(currentProvider.name) key", text: $apiKey)
                        .textFieldStyle(.plain).font(BrandFont.text(12)).foregroundColor(.primary)
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.25)))
                    Text("Stored in your keychain. Model: \(currentProvider.model)")
                        .font(BrandFont.text(11)).foregroundColor(.secondary)
                }
            }
            rowDivider
            row { saveRow(disabled: apiKey.count < 8) { saveCloud() } }
        }
    }

    private func saveRow(disabled: Bool = false, _ action: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Button(action: action) {
                Text("Save").font(BrandFont.text(13, .bold)).foregroundColor(.white)
                    .padding(.horizontal, 20).padding(.vertical, 8)
                    .background(Capsule().fill(disabled ? roseGold.opacity(0.3) : roseGold))
            }.buttonStyle(.plain).disabled(disabled)
            if let ok = saveResult {
                Label(ok ? "Saved" : "Failed", systemImage: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .font(BrandFont.text(12, .semibold)).foregroundColor(ok ? .green : .red)
            }
            Spacer()
        }
    }

    // MARK: - Assistants

    private var assistantRows: some View {
        VStack(spacing: 0) {
            row {
                Text("Connecting writes ClipIR's MCP server into the agent's own config file. "
                     + "The agent launches that server the next time it starts — there's no always-on "
                     + "link to keep open. \u{201C}Configured\u{201D} means the entry is in the file.")
                    .font(BrandFont.text(12)).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !agents.mcpResolved {
                rowDivider
                row {
                    Label("clipir-mcp isn't installed on disk yet, so a configured agent can't launch it. "
                          + "Install the ClipIR package to enable this.", systemImage: "exclamationmark.triangle.fill")
                        .font(BrandFont.text(11)).foregroundColor(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if agents.agents.isEmpty {
                rowDivider
                row {
                    Text("No assistants detected. Install Claude Code, Cursor, Codex, or OpenClaw.")
                        .font(BrandFont.text(12)).foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                ForEach(agents.agents) { agent in
                    rowDivider
                    row {
                        VStack(alignment: .leading, spacing: 7) {
                            HStack(spacing: 12) {
                                agentIcon(agent)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(agent.name).font(BrandFont.text(14, .medium)).foregroundColor(.primary)
                                    Text(agent.isConnected ? "MCP configured" : "Not configured")
                                        .font(BrandFont.text(11)).foregroundColor(agent.isConnected ? .green : .secondary)
                                }
                                Spacer()
                                if agent.isConnected {
                                    Button(action: { agents.revealConfig(agent) }) {
                                        Text("Reveal").font(BrandFont.text(12, .semibold)).foregroundColor(.secondary)
                                            .padding(.horizontal, 12).padding(.vertical, 7)
                                            .background(Capsule().fill(Color.white.opacity(0.06)))
                                    }.buttonStyle(.plain)
                                }
                                Button(action: { agents.toggle(agent) }) {
                                    Text(agent.isConnected ? "Disconnect" : "Connect")
                                        .font(BrandFont.text(12, .bold))
                                        .foregroundColor(agent.isConnected ? .secondary : .white)
                                        .padding(.horizontal, 14).padding(.vertical, 7)
                                        .background(Capsule().fill(agent.isConnected ? Color.white.opacity(0.06) : roseGold))
                                        .overlay(Capsule().stroke(agent.isConnected ? Color.white.opacity(0.15) : Color.clear, lineWidth: 1))
                                }.buttonStyle(.plain)
                            }
                            Text(agent.configPath.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                                .font(.system(size: 10, design: .monospaced)).foregroundColor(.secondary.opacity(0.7))
                                .lineLimit(1).truncationMode(.middle)
                            if let note = agents.notes[agent.id] {
                                Text(note).font(BrandFont.text(11))
                                    .foregroundColor(note.hasPrefix("Couldn't") ? .orange : .green)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func agentIcon(_ agent: DetectedAgent) -> some View {
        if let img = agent.appIcon {
            Image(nsImage: img).resizable().interpolation(.high)
                .frame(width: 28, height: 28).cornerRadius(6)
        } else {
            Image(systemName: agent.icon).font(BrandFont.text(16))
                .foregroundColor(.secondary).frame(width: 28, height: 28)
        }
    }

    // MARK: - Data & About

    private var dataRows: some View {
        VStack(spacing: 0) {
            row {
                Text("Everything stays on your Mac. Capture, recall, and the model all run locally.")
                    .font(BrandFont.text(12)).foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            rowDivider
            row {
                Button(action: revealDataFolder) {
                    Label("Show data folder", systemImage: "folder")
                        .font(BrandFont.text(13, .semibold)).foregroundColor(roseGold)
                }.buttonStyle(.plain)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            rowDivider
            row {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Clear everything").font(BrandFont.text(14)).foregroundColor(.primary)
                        Text("Delete all captured activity and everything ClipIR has learned.")
                            .font(BrandFont.text(12)).foregroundColor(.secondary)
                    }
                    Spacer()
                    Button(role: .destructive, action: { showClearConfirm = true }) {
                        Text("Clear…").font(BrandFont.text(13, .bold)).foregroundColor(.red)
                            .padding(.horizontal, 14).padding(.vertical, 7)
                            .background(Capsule().fill(Color.red.opacity(0.14)))
                    }.buttonStyle(.plain)
                }
            }
        }
        .alert("Clear everything?", isPresented: $showClearConfirm) {
            Button("Cancel", role: .cancel) {}
            Button("Clear", role: .destructive) { clearAllData() }
        } message: {
            Text("This deletes all captured activity and learned workflows. Your settings stay. This can't be undone.")
        }
    }

    private var aboutRows: some View {
        row {
            HStack {
                Text("ClipIR").font(BrandFont.text(14, .semibold)).foregroundColor(.primary)
                Spacer()
                Text("Version \(appVersion)").font(BrandFont.text(12)).foregroundColor(.secondary)
            }
        }
    }

    // MARK: - Actions

    private func loadGeneral() {
        if #available(macOS 13.0, *) {
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }

    private func setLaunchAtLogin(_ on: Bool) {
        guard #available(macOS 13.0, *) else { return }
        do {
            if on { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch {
            // Unbundled dev runs can't register; reflect the real state.
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }

    private func loadModelConfig() {
        let c = VLMConfig.read()
        modeLocal = c.mode != "remote"
        if let p = c.provider { provider = p }
        installedModels = VLMConfig.installedModels()
        localModel = c.model ?? installedModels.first ?? ""
    }

    private func saveLocal() {
        VLMConfig.update(["mode": "local", "annotation_model": localModel, "sop_model": localModel])
        saveResult = true
    }

    private func saveCloud() {
        let p = currentProvider
        VLMConfig.storeAPIKey(account: p.env, value: apiKey)
        VLMConfig.update(["mode": "remote", "provider": p.id, "model": p.model, "api_key_env": p.env])
        saveResult = true
    }

    private func toggleCapture() {
        let stopping = !appState.userStopped
        appState.userStopped = stopping
        UserDefaults.standard.set(stopping, forKey: "observingPaused")
        DispatchQueue.global(qos: .userInitiated).async {
            if stopping { ServiceController.stopAll() } else { ServiceController.startAll() }
        }
    }

    private func clearAllData() {
        // Pause first so nothing is mid-write, then delete the data + knowledge.
        appState.userStopped = true
        UserDefaults.standard.set(true, forKey: "observingPaused")
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let dir = home.appendingPathComponent("Library/Application Support/clipir")
        let knowledge = home.appendingPathComponent(".clipir/knowledge")
        DispatchQueue.global(qos: .userInitiated).async {
            ServiceController.stopAll()
            for name in ["events.db", "events.db-wal", "events.db-shm",
                         "sops-index.json", "curation-queue.json", "focus-session.json",
                         "daemon-status.json", "worker-status.json"] {
                try? fm.removeItem(at: dir.appendingPathComponent(name))
            }
            try? fm.removeItem(at: dir.appendingPathComponent("screenshots"))
            try? fm.removeItem(at: knowledge)
            DispatchQueue.main.async { appState.refreshStatus() }
        }
    }

    private func revealDataFolder() {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/clipir")
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: dir.path)
    }

    private var appVersion: String {
        if let url = Bundle.clipirResources.url(forResource: "version", withExtension: "txt"),
           let s = try? String(contentsOf: url).trimmingCharacters(in: .whitespacesAndNewlines),
           !s.isEmpty {
            return s
        }
        return Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
    }
}
