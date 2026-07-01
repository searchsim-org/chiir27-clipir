import Foundation

/// Reader/writer for the worker's `[actions]` block in config.toml — which
/// backend runs an approved action and (for the cloud backend) which model.
/// The default is the fully-local macOS path; the optional Gemini Computer Use
/// path drives a real UI and needs an API key (stored in the keychain).
enum ActionConfig {
    static var configURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/clipir/config.toml")
    }

    enum Backend: String, CaseIterable, Identifiable {
        case local            // EventKit + mailto, on this machine
        case gemini           // Gemini Computer Use (cloud)
        var id: String { rawValue }
        var label: String {
            switch self {
            case .local: return "On this Mac (local)"
            case .gemini: return "Gemini Computer Use"
            }
        }
    }

    static let defaultGeminiModel = "gemini-2.5-computer-use-preview-10-2025"
    // Matches the worker's keychain convention: service com.clipir.app,
    // account clipir-{provider}-key.
    static let geminiKeyAccount = "clipir-gemini-key"

    static func backend() -> Backend {
        Backend(rawValue: read("backend") ?? "local") ?? .local
    }

    static func geminiModel() -> String {
        let m = read("gemini_model") ?? ""
        return m.isEmpty ? defaultGeminiModel : m
    }

    static func setBackend(_ b: Backend) { update(["backend": b.rawValue]) }
    static func setGeminiModel(_ m: String) { update(["gemini_model": m]) }

    static func storeGeminiKey(_ value: String) {
        VLMConfig.storeAPIKey(account: geminiKeyAccount, value: value)
    }

    // MARK: TOML [actions] block

    private static func read(_ key: String) -> String? {
        guard let text = try? String(contentsOf: configURL, encoding: .utf8) else { return nil }
        var inSection = false
        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") { inSection = (line == "[actions]"); continue }
            guard inSection, line.hasPrefix(key) else { continue }
            if let v = line.split(separator: "=", maxSplits: 1).last {
                let s = v.trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                return s.isEmpty ? nil : s
            }
        }
        return nil
    }

    /// Update keys inside `[actions]`, creating the block if absent, preserving
    /// the rest of the file.
    private static func update(_ kv: [String: String]) {
        var lines = ((try? String(contentsOf: configURL, encoding: .utf8)) ?? "")
            .components(separatedBy: "\n")
        var remaining = kv
        var inSection = false
        var endIndex = -1

        for i in lines.indices {
            let line = lines[i].trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") {
                if inSection { break }
                inSection = (line == "[actions]")
                if inSection { endIndex = i }
                continue
            }
            if inSection {
                endIndex = i
                for key in remaining.keys where line.hasPrefix(key) {
                    lines[i] = "\(key) = \"\(remaining[key]!)\""
                    remaining.removeValue(forKey: key)
                }
            }
        }

        if endIndex < 0 {
            lines.append(""); lines.append("[actions]")
            for (k, v) in remaining { lines.append("\(k) = \"\(v)\"") }
        } else if !remaining.isEmpty {
            lines.insert(contentsOf: remaining.map { "\($0.key) = \"\($0.value)\"" }, at: endIndex + 1)
        }

        try? lines.joined(separator: "\n").write(to: configURL, atomically: true, encoding: .utf8)
    }
}
