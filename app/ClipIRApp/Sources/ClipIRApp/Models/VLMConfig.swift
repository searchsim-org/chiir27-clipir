import Foundation
import Security

/// Minimal reader/writer for the worker's `[vlm]` block in config.toml, plus
/// local Ollama model discovery. Powers the AI-model section in Settings so the
/// model can be configured outside onboarding. Onboarding keeps its own richer
/// download flow; this edits the same config file.
enum VLMConfig {
    static var configURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/clipir/config.toml")
    }

    struct Current { var mode: String; var provider: String?; var model: String? }

    static func read() -> Current {
        guard let text = try? String(contentsOf: configURL, encoding: .utf8) else {
            return Current(mode: "local", provider: nil, model: nil)
        }
        var mode = "local"; var provider: String?; var model: String?
        var inVlm = false
        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") { inVlm = (line == "[vlm]"); continue }
            guard inVlm else { continue }
            if line.hasPrefix("mode") { mode = value(line) ?? mode }
            else if line.hasPrefix("provider") { provider = value(line) }
            else if line.hasPrefix("annotation_model") { model = value(line) }
        }
        return Current(mode: mode, provider: provider, model: model)
    }

    /// Update keys inside the existing `[vlm]` block (creating it if absent),
    /// preserving the rest of the file.
    static func update(_ kv: [String: String]) {
        var text = (try? String(contentsOf: configURL, encoding: .utf8)) ?? ""
        var lines = text.components(separatedBy: "\n")
        var remaining = kv
        var inVlm = false
        var vlmEndIndex = -1

        for i in lines.indices {
            let line = lines[i].trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") {
                if inVlm { break }              // left the [vlm] block
                inVlm = (line == "[vlm]")
                if inVlm { vlmEndIndex = i }
                continue
            }
            if inVlm {
                vlmEndIndex = i
                for key in remaining.keys where line.hasPrefix(key) {
                    lines[i] = "\(key) = \"\(remaining[key]!)\""
                    remaining.removeValue(forKey: key)
                }
            }
        }

        if vlmEndIndex < 0 {
            // No [vlm] block — append one.
            lines.append("")
            lines.append("[vlm]")
            for (k, v) in remaining { lines.append("\(k) = \"\(v)\"") }
        } else if !remaining.isEmpty {
            let inserts = remaining.map { "\($0.key) = \"\($0.value)\"" }
            lines.insert(contentsOf: inserts, at: vlmEndIndex + 1)
        }

        text = lines.joined(separator: "\n")
        try? text.write(to: configURL, atomically: true, encoding: .utf8)
    }

    static func ollamaPath() -> String? {
        ["/usr/local/bin/ollama", "/opt/homebrew/bin/ollama",
         "/Applications/Ollama.app/Contents/Resources/ollama"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Installed local model names (best-effort via `ollama list`).
    static func installedModels() -> [String] {
        guard let path = ollamaPath() else { return [] }
        let proc = Process(); proc.executableURL = URL(fileURLWithPath: path); proc.arguments = ["list"]
        let pipe = Pipe(); proc.standardOutput = pipe; proc.standardError = Pipe()
        guard (try? proc.run()) != nil else { return [] }
        proc.waitUntilExit()
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return out.components(separatedBy: "\n").dropFirst()
            .compactMap { $0.split(separator: " ").first.map(String.init) }
            .filter { !$0.isEmpty }
    }

    /// Store an API key in the keychain the same way onboarding does, so the
    /// worker can read it (service "com.clipir.app", account = env var name).
    static func storeAPIKey(account: String, value: String) {
        guard let data = value.data(using: .utf8) else { return }
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.clipir.app",
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
        var add = base
        add[kSecValueData as String] = data
        SecItemAdd(add as CFDictionary, nil)
    }

    private static func value(_ line: String) -> String? {
        guard let raw = line.split(separator: "=", maxSplits: 1).last else { return nil }
        let v = raw.trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
        return v.isEmpty ? nil : v
    }
}
