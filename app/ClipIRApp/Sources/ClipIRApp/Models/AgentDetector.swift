import Foundation
import SwiftUI
import AppKit

struct DetectedAgent: Identifiable {
    let id: String
    let name: String
    let icon: String          // SF Symbol fallback when no app icon is found
    let configPath: URL
    var isConnected: Bool
    var appURL: URL? = nil     // installed .app, used to show the real icon

    /// The icon to show: a user-supplied logo if present, then the installed
    /// app's real icon, else nil (the view falls back to an SF Symbol).
    /// Drop `<id>.png` (e.g. openclaw.png) into
    /// ~/Library/Application Support/clipir/agent-icons/ to set a logo for tools
    /// that aren't installed as a normal .app (OpenClaw, Codex, …).
    var appIcon: NSImage? {
        let custom = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/clipir/agent-icons/\(id).png")
        if let img = NSImage(contentsOf: custom) { return img }
        if let appURL { return NSWorkspace.shared.icon(forFile: appURL.path) }
        return nil
    }
}

class AgentDetector: ObservableObject {
    @Published var agents: [DetectedAgent] = []
    /// Per-agent confirmation of the last connect/disconnect (agent id -> text).
    @Published var notes: [String: String] = [:]

    /// The `clipir-mcp` command path written into agent configs. The first one
    /// that actually exists wins; the last (clipiir) covers a dev machine whose
    /// install dir wasn't renamed. Falls back to the bare name if none resolve.
    var mcpCommand: String {
        let candidates = [
            "/usr/local/bin/clipir-mcp",
            "/usr/local/lib/clipir/venv/bin/clipir-mcp",
            "/usr/local/lib/clipiir/venv/bin/clipir-mcp",
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) } ?? "clipir-mcp"
    }

    /// True when the command we'd write actually points at a real executable.
    var mcpResolved: Bool { mcpCommand.hasPrefix("/") }

    private var mcpEntry: [String: Any] { ["command": mcpCommand] }

    func revealConfig(_ agent: DetectedAgent) {
        let p = agent.configPath
        if FileManager.default.fileExists(atPath: p.path) {
            NSWorkspace.shared.activateFileViewerSelecting([p])
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([p.deletingLastPathComponent()])
        }
    }

    private func shortPath(_ url: URL) -> String {
        url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }

    /// Locate an installed .app by name in /Applications or ~/Applications.
    private func installedApp(_ names: [String]) -> URL? {
        let dirs = ["/Applications", NSHomeDirectory() + "/Applications"]
        for dir in dirs {
            for name in names {
                let p = "\(dir)/\(name).app"
                if FileManager.default.fileExists(atPath: p) { return URL(fileURLWithPath: p) }
            }
        }
        return nil
    }

    func detect() {
        var detected: [DetectedAgent] = []
        let home = FileManager.default.homeDirectoryForCurrentUser
        let fm = FileManager.default

        // Claude Code — CLI lives at ~/.claude; icon from the Claude desktop app if present.
        let claudeDir = home.appendingPathComponent(".claude")
        let claudeConfig = claudeDir.appendingPathComponent("settings.json")
        if fm.fileExists(atPath: claudeDir.path) {
            detected.append(DetectedAgent(
                id: "claude-code", name: "Claude Code", icon: "terminal",
                configPath: claudeConfig,
                isConnected: isAgentConnected(at: claudeConfig),
                appURL: installedApp(["Claude"])
            ))
        }

        // Cursor
        let cursorDir = home.appendingPathComponent(".cursor")
        let cursorConfig = cursorDir.appendingPathComponent("mcp.json")
        if fm.fileExists(atPath: cursorDir.path) {
            detected.append(DetectedAgent(
                id: "cursor", name: "Cursor", icon: "cursorarrow.rays",
                configPath: cursorConfig,
                isConnected: isAgentConnected(at: cursorConfig),
                appURL: installedApp(["Cursor"])
            ))
        }

        // Windsurf
        let windsurfDir = home.appendingPathComponent(".windsurf")
        let windsurfConfig = windsurfDir.appendingPathComponent("mcp.json")
        if fm.fileExists(atPath: windsurfDir.path) {
            detected.append(DetectedAgent(
                id: "windsurf", name: "Windsurf", icon: "wind",
                configPath: windsurfConfig,
                isConnected: isAgentConnected(at: windsurfConfig),
                appURL: installedApp(["Windsurf"])
            ))
        }

        // Codex CLI
        if fm.fileExists(atPath: "/usr/local/bin/codex") || fm.fileExists(atPath: "/opt/homebrew/bin/codex") {
            let codexConfig = home.appendingPathComponent(".codex/mcp.json")
            detected.append(DetectedAgent(
                id: "codex", name: "Codex", icon: "chevron.left.forwardslash.chevron.right",
                configPath: codexConfig,
                isConnected: isAgentConnected(at: codexConfig)
            ))
        }

        // OpenClaw — connect via the same mcp.json convention; only "connected"
        // when the clipir MCP entry is actually written (not just a folder).
        let openclawDir = home.appendingPathComponent(".openclaw")
        if fm.fileExists(atPath: openclawDir.path) {
            let openclawConfig = openclawDir.appendingPathComponent("mcp.json")
            detected.append(DetectedAgent(
                id: "openclaw", name: "OpenClaw", icon: "pawprint.fill",
                configPath: openclawConfig,
                isConnected: isAgentConnected(at: openclawConfig),
                appURL: installedApp(["OpenClaw"])
            ))
        }

        agents = detected
    }

    func connect(_ agent: DetectedAgent) {
        guard let idx = agents.firstIndex(where: { $0.id == agent.id }) else { return }
        do {
            var config = readConfig(at: agent.configPath) ?? [:]
            var servers = config["mcpServers"] as? [String: Any] ?? [:]
            servers["clipir"] = mcpEntry
            config["mcpServers"] = servers
            try writeConfig(config, to: agent.configPath)
            agents[idx].isConnected = true
            let warn = mcpResolved ? "" : " (warning: clipir-mcp wasn't found on disk — install ClipIR so the agent can launch it)"
            notes[agent.id] = "Added ClipIR to \(shortPath(agent.configPath))\(warn)"
        } catch {
            notes[agent.id] = "Couldn't write \(shortPath(agent.configPath)): \(error.localizedDescription)"
        }
    }

    func disconnect(_ agent: DetectedAgent) {
        guard let idx = agents.firstIndex(where: { $0.id == agent.id }) else { return }
        do {
            var config = readConfig(at: agent.configPath) ?? [:]
            var servers = config["mcpServers"] as? [String: Any] ?? [:]
            servers.removeValue(forKey: "clipir")
            config["mcpServers"] = servers
            try writeConfig(config, to: agent.configPath)
            agents[idx].isConnected = false
            notes[agent.id] = "Removed ClipIR from \(shortPath(agent.configPath))"
        } catch {
            notes[agent.id] = "Couldn't update \(shortPath(agent.configPath)): \(error.localizedDescription)"
        }
    }

    func toggle(_ agent: DetectedAgent) {
        if agent.isConnected { disconnect(agent) } else { connect(agent) }
    }

    private func isAgentConnected(at path: URL) -> Bool {
        guard let config = readConfig(at: path),
              let servers = config["mcpServers"] as? [String: Any] else {
            return false
        }
        return servers["clipir"] != nil
    }

    private func readConfig(at path: URL) -> [String: Any]? {
        guard FileManager.default.fileExists(atPath: path.path),
              let data = try? Data(contentsOf: path),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return json
    }

    private func writeConfig(_ config: [String: Any], to path: URL) throws {
        try FileManager.default.createDirectory(
            at: path.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let data = try JSONSerialization.data(
            withJSONObject: config,
            options: [.prettyPrinted, .sortedKeys]
        )
        try data.write(to: path, options: .atomic)
    }
}
