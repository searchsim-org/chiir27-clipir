import Foundation
import EventKit
import AppKit

/// Runs an approved action for real on the local machine — no cloud, no API keys.
/// Calendar events and reminders go through EventKit (they appear in the user's
/// Calendar / Reminders apps); email opens a pre-filled draft in the default mail
/// client for the user to review and send. Nothing is sent or saved silently —
/// the user has already approved, and email still requires a final send.
enum ActionExecutor {
    enum Outcome {
        case success(String)   // human-readable confirmation
        case failure(String)   // human-readable reason

        var ok: Bool { if case .success = self { return true } else { return false } }
        var message: String {
            switch self {
            case .success(let m): return m
            case .failure(let m): return m
            }
        }
    }

    /// EventKit (Calendar/Reminders) hard-crashes if the calling binary has no
    /// usage string in its Info.plist. Unbundled dev runs (`swift run`) have no
    /// embedded Info.plist, so we refuse there with a clear message instead of
    /// crashing. The packaged ClipIR.app carries the usage strings and works.
    private static var canUseEventKit: Bool { Bundle.main.bundleIdentifier != nil }

    // MARK: Calendar

    static func addCalendarEvent(title: String, start: Date, durationMinutes: Int,
                                 attendees: [String], notes: String) async -> Outcome {
        guard canUseEventKit else {
            return .failure("Calendar actions need the installed ClipIR app (dev runs can't request Calendar access).")
        }
        let store = EKEventStore()
        guard await ensureEventAccess(store) else {
            return .failure("Calendar access was denied. Enable it in System Settings → Privacy & Security → Calendars.")
        }
        let event = EKEvent(eventStore: store)
        event.title = title.isEmpty ? "Meeting" : title
        event.startDate = start
        event.endDate = start.addingTimeInterval(Double(max(15, durationMinutes)) * 60)
        // EventKit's public API can't add attendees, so record them in the notes.
        var body = notes
        if !attendees.isEmpty {
            body = (body.isEmpty ? "" : body + "\n\n") + "With: " + attendees.joined(separator: ", ")
        }
        event.notes = body.isEmpty ? nil : body
        event.calendar = store.defaultCalendarForNewEvents
        guard event.calendar != nil else {
            return .failure("No default calendar is set up to add events to.")
        }
        do {
            try store.save(event, span: .thisEvent)
            return .success("Added “\(event.title ?? title)” to your calendar for \(Self.friendly(start)).")
        } catch {
            return .failure("Couldn't save the event: \(error.localizedDescription)")
        }
    }

    // MARK: Reminders

    static func addReminder(title: String, due: Date?, notes: String) async -> Outcome {
        guard canUseEventKit else {
            return .failure("Reminders need the installed ClipIR app (dev runs can't request Reminders access).")
        }
        let store = EKEventStore()
        guard await ensureReminderAccess(store) else {
            return .failure("Reminders access was denied. Enable it in System Settings → Privacy & Security → Reminders.")
        }
        let reminder = EKReminder(eventStore: store)
        reminder.title = title.isEmpty ? "Reminder" : title
        if !notes.isEmpty { reminder.notes = notes }
        reminder.calendar = store.defaultCalendarForNewReminders()
        guard reminder.calendar != nil else {
            return .failure("No default Reminders list is available.")
        }
        if let due {
            reminder.dueDateComponents = Calendar.current.dateComponents(
                [.year, .month, .day, .hour, .minute], from: due)
            reminder.addAlarm(EKAlarm(absoluteDate: due))
        }
        do {
            try store.save(reminder, commit: true)
            let when = due.map { " for \(Self.friendly($0))" } ?? ""
            return .success("Added a reminder “\(reminder.title ?? title)”\(when).")
        } catch {
            return .failure("Couldn't save the reminder: \(error.localizedDescription)")
        }
    }

    // MARK: Email draft

    static func openEmailDraft(to recipients: [String], subject: String, body: String) -> Outcome {
        var comps = URLComponents()
        comps.scheme = "mailto"
        comps.path = recipients.joined(separator: ",")
        var items: [URLQueryItem] = []
        if !subject.isEmpty { items.append(URLQueryItem(name: "subject", value: subject)) }
        if !body.isEmpty { items.append(URLQueryItem(name: "body", value: body)) }
        comps.queryItems = items.isEmpty ? nil : items
        guard let url = comps.url else {
            return .failure("Couldn't build the email draft.")
        }
        if NSWorkspace.shared.open(url) {
            let who = recipients.isEmpty ? "" : " to \(recipients.joined(separator: ", "))"
            return .success("Opened an email draft\(who) in your mail app — review and send when ready.")
        }
        return .failure("No mail app is set up to open the draft.")
    }

    // MARK: Gemini Computer Use (cloud, optional)

    /// Hand the action to the worker, which drives a browser via Gemini Computer
    /// Use. Used only when the user selects the Gemini backend in Settings.
    static func runViaGemini(_ action: [String: Any]) async -> Outcome {
        guard let url = URL(string: "http://127.0.0.1:9477/actions/execute") else {
            return .failure("Couldn't reach the local worker.")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 300   // Computer Use runs an agentic loop; allow time.
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["action": action])
        do {
            let (data, _) = try await URLSession.shared.data(for: req)
            let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            let detail = (obj?["detail"] as? String) ?? "No response from the Gemini backend."
            return (obj?["executed"] as? Bool == true) ? .success(detail) : .failure(detail)
        } catch {
            return .failure("Couldn't reach the local worker. Make sure ClipIR is Watching.")
        }
    }

    // MARK: Open apps, files, and links

    /// Open an app, a file, or a web link named in a chat command. Tries, in
    /// order: a URL, an application by name, then a Spotlight file search.
    /// Returns an honest failure if nothing matches — it never reports a success
    /// it didn't perform. Fully local, no permission prompt.
    static func openTarget(_ query: String) -> Outcome {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return .failure("There was nothing to open.") }

        // An absolute / ~ path the worker already resolved (e.g. a folder).
        let expanded = (q as NSString).expandingTildeInPath
        if expanded.hasPrefix("/"), FileManager.default.fileExists(atPath: expanded) {
            return NSWorkspace.shared.open(URL(fileURLWithPath: expanded))
                ? .success("Opened \((expanded as NSString).lastPathComponent).")
                : .failure("Couldn't open \(q).")
        }

        if let url = webURL(from: q) {
            return NSWorkspace.shared.open(url)
                ? .success("Opened \(q) in your browser.")
                : .failure("Couldn't open \(q).")
        }
        if openApplication(named: q) {
            return .success("Opened \(q).")
        }
        if let fileURL = spotlightFile(matching: q) {
            return NSWorkspace.shared.open(fileURL)
                ? .success("Opened \(fileURL.lastPathComponent).")
                : .failure("Found \(fileURL.lastPathComponent) but couldn't open it.")
        }
        return .failure("I couldn't find “\(q)” to open. Try the exact app or file name.")
    }

    private static func webURL(from q: String) -> URL? {
        let lower = q.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") { return URL(string: q) }
        if !q.contains(" "),
           q.range(of: #"^[\w.-]+\.[a-zA-Z]{2,}(/.*)?$"#, options: .regularExpression) != nil {
            return URL(string: "https://\(q)")
        }
        return nil
    }

    private static func openApplication(named name: String) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = ["-a", name]
        p.standardOutput = Pipe(); p.standardError = Pipe()
        do { try p.run() } catch { return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }

    private static func spotlightFile(matching name: String) -> URL? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        p.arguments = ["-name", name]
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = Pipe()
        do { try p.run() } catch { return nil }
        p.waitUntilExit()
        guard let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)
        else { return nil }
        let lines = out.split(separator: "\n").map(String.init)
        let fm = FileManager.default
        for path in lines {   // prefer a real file over a folder or app bundle
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: path, isDirectory: &isDir), !isDir.boolValue {
                return URL(fileURLWithPath: path)
            }
        }
        return lines.first.map { URL(fileURLWithPath: $0) }
    }

    // MARK: File search

    struct FileHit { let url: URL; let size: Int64 }

    /// Run a Spotlight (mdfind) query for files matching a type/size/scope. Runs
    /// in the app (which has the user's file access), not the background worker.
    static func searchFiles(ext: String?, category: String?, minBytes: Int64?,
                            maxBytes: Int64?, scope: String?, name: String? = nil,
                            modifiedAfter: String? = nil, limit: Int = 15) -> [FileHit] {
        var clauses: [String] = []
        if let ext, !ext.isEmpty { clauses.append("kMDItemFSName == \"*.\(ext)\"c") }
        if let category, !category.isEmpty { clauses.append("kMDItemContentTypeTree == \"\(category)\"") }
        if let name, !name.isEmpty { clauses.append("kMDItemFSName == \"*\(name)*\"c") }
        if let minBytes { clauses.append("kMDItemFSSize > \(minBytes)") }
        if let maxBytes { clauses.append("kMDItemFSSize < \(maxBytes)") }
        // modifiedAfter is an mdfind time token (e.g. $time.this_week) — unquoted.
        if let modifiedAfter, !modifiedAfter.isEmpty {
            clauses.append("kMDItemContentModificationDate >= \(modifiedAfter)")
        }
        guard !clauses.isEmpty else { return [] }

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        var args: [String] = []
        if let scope, !scope.isEmpty { args += ["-onlyin", scope] }
        args.append(clauses.joined(separator: " && "))
        p.arguments = args
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = Pipe()
        do { try p.run() } catch { return [] }
        p.waitUntilExit()
        guard let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)
        else { return [] }

        let fm = FileManager.default
        var hits: [FileHit] = []
        for line in out.split(separator: "\n") {
            let path = String(line)
            if let attrs = try? fm.attributesOfItem(atPath: path), let sz = attrs[.size] as? Int64 {
                hits.append(FileHit(url: URL(fileURLWithPath: path), size: sz))
            }
        }
        hits.sort { $0.size > $1.size }
        return Array(hits.prefix(limit))
    }

    static func humanSize(_ n: Int64) -> String {
        var s = Double(n); let units = ["B", "KB", "MB", "GB", "TB"]; var i = 0
        while s >= 1000, i < units.count - 1 { s /= 1000; i += 1 }
        if i == 0 { return "\(Int(s)) B" }
        return s == s.rounded() ? "\(Int(s)) \(units[i])" : String(format: "%.1f %@", s, units[i])
    }

    // MARK: Other native tasks (not Finder)

    /// Open a web search in the default browser.
    static func webSearch(_ query: String) -> Outcome {
        let enc = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
        guard !query.isEmpty, let url = URL(string: "https://www.google.com/search?q=\(enc)") else {
            return .failure("There was nothing to search for.")
        }
        return NSWorkspace.shared.open(url)
            ? .success("Searching the web for “\(query)”.")
            : .failure("Couldn't open a browser.")
    }

    /// Capture the full screen to the Desktop and reveal it.
    static func takeScreenshot() -> Outcome {
        let fmt = DateFormatter(); fmt.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let dest = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Desktop/ClipIR Screenshot \(fmt.string(from: Date())).png")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x", dest.path]
        do { try p.run() } catch { return .failure("Couldn't run screencapture.") }
        p.waitUntilExit()
        if p.terminationStatus == 0, FileManager.default.fileExists(atPath: dest.path) {
            NSWorkspace.shared.activateFileViewerSelecting([dest])
            return .success("Saved a screenshot to your Desktop.")
        }
        return .failure("Couldn't take the screenshot — ClipIR may need Screen Recording permission.")
    }

    /// Lock the screen immediately using the system Lock Screen shortcut
    /// (Ctrl+Cmd+Q on macOS 10.13+), falling back to display sleep.
    static func lockScreen() -> Outcome {
        let osa = "tell application \"System Events\" to keystroke \"q\" using {control down, command down}"
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", osa]
        p.standardOutput = Pipe(); p.standardError = Pipe()
        do { try p.run() } catch { return sleepDisplayFallback() }
        p.waitUntilExit()
        return p.terminationStatus == 0 ? .success("Locking the screen.") : sleepDisplayFallback()
    }

    /// Fallback when the lock keystroke cannot be sent: sleep the display, which
    /// locks the Mac if it requires a password on wake.
    private static func sleepDisplayFallback() -> Outcome {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        p.arguments = ["displaysleepnow"]
        do { try p.run() } catch { return .failure("Couldn't lock the screen.") }
        p.waitUntilExit()
        return p.terminationStatus == 0
            ? .success("Locking the screen.")
            : .failure("Couldn't lock the screen.")
    }

    /// Quit an application by name (asks macOS Automation permission the first time).
    static func quitApp(_ name: String) -> Outcome {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", "tell application \"\(name)\" to quit"]
        p.standardOutput = Pipe(); p.standardError = Pipe()
        do { try p.run() } catch { return .failure("Couldn't quit \(name).") }
        p.waitUntilExit()
        return p.terminationStatus == 0
            ? .success("Quit \(name).")
            : .failure("Couldn't quit \(name) — it may not be running, or ClipIR needs Automation permission for it.")
    }

    // MARK: System + media + notes + folders

    static func setVolume(op: String, value: Int?) -> Outcome {
        let cur = "output volume of (get volume settings)"
        switch op {
        case "mute":   return runOsa("set volume with output muted", ok: "Muted.", fail: "Couldn't mute.")
        case "unmute": return runOsa("set volume without output muted", ok: "Unmuted.", fail: "Couldn't unmute.")
        case "up":     return runOsa("set volume output volume ((\(cur)) + 12)", ok: "Turned the volume up.", fail: "Couldn't change the volume.")
        case "down":   return runOsa("set volume output volume ((\(cur)) - 12)", ok: "Turned the volume down.", fail: "Couldn't change the volume.")
        default:       let v = value ?? 50
                       return runOsa("set volume output volume \(v)", ok: "Set the volume to \(v)%.", fail: "Couldn't change the volume.")
        }
    }

    /// Play/pause, next, previous — tries Music, then Spotify.
    static func mediaControl(_ op: String) -> Outcome {
        let cmd = op == "next" ? "next track" : op == "previous" ? "previous track" : "playpause"
        for app in ["Music", "Spotify"] where osa("tell application \"\(app)\" to \(cmd)") {
            let verb = op == "next" ? "Skipped ahead" : op == "previous" ? "Went back a track" : "Toggled playback"
            return .success("\(verb) in \(app).")
        }
        return .failure("Couldn't control playback — open Music or Spotify (ClipIR may need Automation permission).")
    }

    static func setAppearance(_ mode: String) -> Outcome {
        let value = mode == "dark" ? "true" : mode == "light" ? "false" : "not dark mode"
        let ok = mode == "toggle" ? "Toggled dark mode." : mode == "dark" ? "Switched to dark mode." : "Switched to light mode."
        return runOsa("tell application \"System Events\" to tell appearance preferences to set dark mode to \(value)",
                      ok: ok, fail: "Couldn't change the appearance — ClipIR may need Automation permission for System Events.")
    }

    static func newNote(_ text: String) -> Outcome {
        let esc = text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return runOsa("tell application \"Notes\" to make new note with properties {body:\"\(esc)\"}",
                      ok: "Added a note in Notes.", fail: "Couldn't create the note — ClipIR may need Automation permission for Notes.")
    }

    static func newFolder(name: String, scope: String?) -> Outcome {
        let base = scope.map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")
        let dir = base.appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            NSWorkspace.shared.activateFileViewerSelecting([dir])
            return .success("Created the folder “\(name)” in \(base.lastPathComponent).")
        } catch {
            return .failure("Couldn't create the folder: \(error.localizedDescription)")
        }
    }

    static func revealNamed(_ name: String) -> Outcome {
        let hits = searchFiles(ext: nil, category: nil, minBytes: nil, maxBytes: nil,
                               scope: nil, name: name, limit: 5)
        guard let first = hits.first else { return .failure("I couldn't find “\(name)” to reveal.") }
        NSWorkspace.shared.activateFileViewerSelecting([first.url])
        return .success("Showing “\(first.url.lastPathComponent)” in Finder.")
    }

    @discardableResult
    private static func osa(_ script: String) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", script]
        p.standardOutput = Pipe(); p.standardError = Pipe()
        do { try p.run() } catch { return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }

    private static func runOsa(_ script: String, ok: String, fail: String) -> Outcome {
        osa(script) ? .success(ok) : .failure(fail)
    }

    // MARK: Clipboard, Trash, timer, recording

    static func copyToClipboard(_ text: String) -> Outcome {
        let pb = NSPasteboard.general
        pb.clearContents()
        return pb.setString(text, forType: .string)
            ? .success("Copied to the clipboard.")
            : .failure("Couldn't copy to the clipboard.")
    }

    static func readClipboard() -> Outcome {
        guard let s = NSPasteboard.general.string(forType: .string), !s.isEmpty else {
            return .success("Your clipboard is empty, or doesn't hold text.")
        }
        let shown = s.count > 600 ? String(s.prefix(600)) + "…" : s
        return .success("Your clipboard has:\n\(shown)")
    }

    /// Empty the Trash, behind a confirmation dialog (this is irreversible).
    static func emptyTrash() -> Outcome {
        let alert = NSAlert()
        alert.messageText = "Empty the Trash?"
        alert.informativeText = "This permanently deletes the items in your Trash."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Empty Trash")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else {
            return .success("Left the Trash as it is.")
        }
        return runOsa("tell application \"Finder\" to empty trash",
                      ok: "Emptied the Trash.",
                      fail: "Couldn't empty the Trash — ClipIR may need Automation permission for Finder.")
    }

    /// Start a timer that chimes when it finishes. The fire closure is owned by
    /// the dispatch queue, so it runs even if the chat view goes away.
    static func setTimer(seconds: Int, label: String) -> Outcome {
        guard seconds > 0 else { return .failure("That timer duration didn't make sense.") }
        let secs = min(seconds, 24 * 3600)
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(secs)) {
            NSSound(named: "Glass")?.play()
            NSApp.requestUserAttention(.criticalRequest)
        }
        return .success("Timer set for \(label.isEmpty ? "\(secs) seconds" : label). I'll chime when it's done.")
    }

    // MARK: ClipIR recording (reuses the app's focus-session mechanism)

    private static var focusSignalURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/clipir/focus-session.json")
    }

    static func startRecording(title: String) -> Outcome {
        let t = title.isEmpty ? "Focus session" : title
        writeFocusSignal(["session_id": UUID().uuidString, "title": t,
                          "started_at": ISO8601DateFormatter().string(from: Date()),
                          "status": "recording"])
        DispatchQueue.global(qos: .userInitiated).async {
            ServiceController.startDaemon()
            Thread.sleep(forTimeInterval: 0.5)
            Task { @MainActor in _ = await CaptureAgentClient().resumeCapture() }
        }
        return .success("Started recording “\(t)”. Say “stop recording” when you're done.")
    }

    static func stopRecording() -> Outcome {
        var sig = readFocusSignal() ?? [
            "session_id": UUID().uuidString, "title": "Focus session",
            "started_at": ISO8601DateFormatter().string(from: Date()),
        ]
        sig["status"] = "stopped"
        writeFocusSignal(sig)
        return .success("Stopped the recording. ClipIR will turn it into a routine.")
    }

    private static func writeFocusSignal(_ sig: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: sig, options: .prettyPrinted) else { return }
        try? FileManager.default.createDirectory(
            at: focusSignalURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: focusSignalURL, options: .atomic)
    }

    private static func readFocusSignal() -> [String: Any]? {
        guard let data = try? Data(contentsOf: focusSignalURL) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// Reveal a set of files in Finder (opens a Finder window with them selected).
    static func reveal(_ paths: [String]) -> Outcome {
        let urls = paths.compactMap { p -> URL? in
            FileManager.default.fileExists(atPath: p) ? URL(fileURLWithPath: p) : nil
        }
        guard !urls.isEmpty else { return .failure("Those files are no longer where I found them.") }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
        return .success("")
    }

    // MARK: Access

    private static func ensureEventAccess(_ store: EKEventStore) async -> Bool {
        if #available(macOS 14.0, *) {
            return (try? await store.requestFullAccessToEvents()) ?? false
        } else {
            return await withCheckedContinuation { cont in
                store.requestAccess(to: .event) { granted, _ in cont.resume(returning: granted) }
            }
        }
    }

    private static func ensureReminderAccess(_ store: EKEventStore) async -> Bool {
        if #available(macOS 14.0, *) {
            return (try? await store.requestFullAccessToReminders()) ?? false
        } else {
            return await withCheckedContinuation { cont in
                store.requestAccess(to: .reminder) { granted, _ in cont.resume(returning: granted) }
            }
        }
    }

    // MARK: Helpers

    private static func friendly(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f.string(from: date)
    }
}
