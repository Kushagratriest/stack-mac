import SwiftUI

// Data for the native Claude screen: Claude Code sessions ("agents") and hand-offs to other agents
// ("handoffs"). The engine owns both (stack_agents / stack_team); this reads them and sends the page's actions.

struct CLSession: Codable, Identifiable, Equatable {
    var id: String
    var title: String?
    var cwd: String?
    var status: String
    var prompts: Int?
    var project: String?
    var updated: Double?
    var said: String?
    var said_full: String?
    var last_prompt: String?
    var note: String?
    var started: Double?
    var fork_of: String? = nil            // the chat this one was forked from (from its file)
    var working_since: Double? = nil
}
struct CLReply: Codable, Equatable { var state: String; var message: String; var mode: String?; var error: String? }
private struct CLAgents: Codable { var hooks: Bool?; var sessions: [CLSession]?; var replies: [String: CLReply]? }

/// One line of a session's conversation (from its transcript).
struct CLChatMessage: Codable, Equatable, Identifiable {
    var who: String; var text: String; var images: Int?; var time: Double?; var key: String?
    var image_paths: [String]? = nil; var via: String? = nil
    var id: String { key ?? "\(time ?? 0)-\(who)-\(text.prefix(40))" }
}
struct CLPin: Codable, Equatable, Identifiable { var key: String; var who: String?; var text: String; var time: Double?; var id: String { key } }
struct CLFolder: Codable, Equatable, Identifiable { var id: String; var name: String }
struct CLFolders: Codable, Equatable { var folders: [CLFolder] = []; var assign: [String: String] = [:] }

struct CLNextStep: Codable, Equatable { var recap: String?; var ask: String?; var actions: [String]? }
struct CLSummary: Codable, Equatable { var text: String?; var at: Double?; var stale: Bool?; var state: String?; var error: String? }
struct CLChat: Codable, Equatable {
    var messages: [CLChatMessage]; var activity: String?; var reply: CLReply?
    var can_reply: Bool?; var reply_hint: String?; var claude_path: String?
    var first_ask: String?; var changed: [String]?; var changed_paths: [String]?; var compact_summary: String?; var size: Int?
    var pins: [CLPin]?; var summary: CLSummary?; var next_step: CLNextStep?
}

/// A chat and its forks ("… (fork)", "… (fork 2)": the app forks long chats) shown as one thread.
struct CLThread: Identifiable, Equatable {
    var title: String
    var parts: [CLSession]                                   // oldest first
    var id: String { "\(parts[0].cwd ?? "")|\(title)" }
    var head: CLSession { parts.max { ($0.updated ?? 0) < ($1.updated ?? 0) } ?? parts[0] }
    func any(_ st: [String]) -> Bool { parts.contains { st.contains($0.status) } }
    var working: Bool { any(["working"]) }
    var yourTurn: Bool { !working && any(["needs_you", "waiting"]) }
    var needsYou: Bool { any(["needs_you"]) }
    var stateWord: String { working ? "Working" : needsYou ? "Needs you" : yourTurn ? "Your turn" : "Ended" }
    static func base(_ t: String) -> String {
        t.replacingOccurrences(of: #"\s*\(fork( \d+)?\)$"#, with: "", options: .regularExpression)
    }
}

struct CLMessage: Codable, Equatable { var time: String?; var date: String?; var who: String?; var status: String?; var text: String? }
struct CLHandoff: Codable, Identifiable, Equatable {
    var id: String
    var title: String
    var status: String
    var to: String
    var from: String?
    var mode: String?
    var model: String?
    var files: [String]?
    var conv: String?
    var created: String?
    var what: String?
    var messages: [CLMessage]?
    var from_session: String? = nil       // the Claude chat that sent it (a review it asked for)
    var active: Bool { status == "new" || status == "doing" }
}

enum CLLabels {
    static let session = ["needs_you": "Needs you", "working": "Working", "waiting": "Done — your turn", "idle": "Open",
                          "stale": "No news for a while", "ended": "Ended"]
    static let handoff = ["proposed": "needs OK", "question": "needs you", "new": "starting", "doing": "working",
                          "done": "done", "declined": "declined"]
}

@MainActor
final class ClaudeStore: ObservableObject {
    /// One store for the whole app: the Claude page shows it, AppCore reads it for the island and the sidebar
    /// count, so both always agree and the engine is asked once, not twice.
    static let shared = ClaudeStore()
    private(set) var loadedAt = Date.distantPast
    /// Called after every load (AppCore: alerts and the sidebar count).
    var onSessions: ([CLSession]) -> Void = { _ in }
    @Published var hooks: Bool?
    @Published var sessions: [CLSession] = []
    @Published var handoffs: [CLHandoff] = []
    @Published var loaded = false
    @Published var loadError: String?
    @Published var busy = false
    let banner = StackBanner()

    @Published var replies: [String: CLReply] = [:]
    @Published var folders = CLFolders()
    @Published var currentFolder: String? = nil          // nil = all chats; "auto:<project>" or "custom:<id>"
    @Published var chats: [String: CLChat] = [:]

    var live: [CLSession] { sessions.filter { ["working", "needs_you", "waiting"].contains($0.status) } }
    var threads: [CLThread] {
        var out: [CLThread] = []
        for s in sessions {
            let b = CLThread.base((s.title ?? "").trimmingCharacters(in: .whitespaces).isEmpty ? "Untitled chat" : s.title!)
            // a fork has the same name and folder; two chats that only share a name stay apart
            if let i = out.firstIndex(where: { $0.title == b && $0.parts[0].cwd == s.cwd }) { out[i].parts.append(s) }
            else { out.append(CLThread(title: b, parts: [s])) }
        }
        for i in out.indices { out[i].parts.sort { ($0.started ?? $0.updated ?? 0) < ($1.started ?? $1.updated ?? 0) } }
        return out.sorted { ($0.head.updated ?? 0) > ($1.head.updated ?? 0) }
    }

    // MARK: folders: one per project automatically, plus your own (a chat you move overrides its project)

    func folderKey(_ t: CLThread) -> String {
        if let f = folders.assign[t.id], folders.folders.contains(where: { $0.id == f }) { return "custom:\(f)" }
        let p = t.head.project ?? "No folder"
        return "auto:" + (p == "No folder" ? "Other" : p)
    }
    var folderChoices: [(key: String, name: String, count: Int)] {
        let ts = threads
        var autos: [String: Int] = [:]
        for t in ts { let k = folderKey(t); if k.hasPrefix("auto:") { autos[k, default: 0] += 1 } }
        let auto = autos.keys.sorted { a, b in a == "auto:Other" ? false : b == "auto:Other" ? true : a < b }
            .map { (key: $0, name: String($0.dropFirst(5)), count: autos[$0] ?? 0) }
        let custom = folders.folders.map { f in (key: "custom:\(f.id)", name: f.name, count: ts.filter { folderKey($0) == "custom:\(f.id)" }.count) }
        return auto + custom
    }
    var visibleThreads: [CLThread] {
        guard let f = currentFolder else { return threads }
        return threads.filter { folderKey($0) == f }
    }
    func loadFolders() async {
        guard let f = try? await StackAPI.shared.call("chat_folders", ["op": "list"], as: CLFolders.self) else { return }
        if f != folders { folders = f }
    }
    func folderOp(_ body: [String: Any]) {
        Task {
            if let f = try? await StackAPI.shared.call("chat_folders", body, as: CLFolders.self) { folders = f }
            if let cf = currentFolder, cf.hasPrefix("custom:"), !folders.folders.contains(where: { "custom:\($0.id)" == cf }) { currentFolder = nil }
        }
    }

    /// The conversation of one session (part of a thread).
    func loadChat(_ id: String) async {
        guard let c = try? await StackAPI.shared.call("agent_chat", ["id": id], as: CLChat.self) else { return }
        if chats[id] != c { chats[id] = c }
    }

    /// Send a message into a Claude Code session. If it's working, the engine holds it until it finishes.
    func reply(_ id: String, _ text: String, mode: String) async -> Bool {
        busy = true
        defer { busy = false }
        do {
            let r = try await StackAPI.shared.call("agent_reply", ["id": id, "message": text, "mode": mode])
            if let m = r["message"] as? String { banner.show(m); return false }
            if r["open_in_claude"] as? Bool == true {         // waiting in the Claude app: the app itself sends it
                let outcome = await ClaudeTyper.send(text, session: id) { [weak self] in
                    guard let self else { return false }
                    await self.loadAgents()
                    if self.sessions.first(where: { $0.id == id })?.status == "working" { return true }
                    await self.loadChat(id)
                    let mine = self.chats[id]?.messages.last { $0.who == "you" }?.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    return mine == text
                }
                switch outcome {
                case .sent:
                    NSApp.activate(ignoringOtherApps: true)        // back to Stack; the chat carries on in Claude
                    banner.show("Sent in Claude.")
                    await loadChat(id)
                    return true
                case .needsPermission:
                    banner.show("To send directly, turn on Stack in System Settings › Privacy & Security › Accessibility, then send again.")
                case .notFocused, .notSeen:
                    banner.show("Couldn't send it in Claude. Your text is still here and on the clipboard: paste with ⌘V.")
                case .noClaude:
                    banner.show("Claude didn't open. Your text is still here.")
                case .boxHasText:
                    banner.show("You have unsent text in that chat in Claude, so Stack didn't touch it. Send or clear it there, then send again.")
                }
                return false
            }
            await loadAgents(); await loadChat(id)
            return true
        } catch { banner.show(error.localizedDescription); return false }
    }
    /// Pin or unpin one message of a session; pins show in the chat's catch-up card.
    func pin(_ sid: String, _ m: CLChatMessage, remove: Bool = false) {
        guard let key = m.key else { banner.show("This message can't be pinned."); return }
        Task {
            _ = try? await StackAPI.shared.call("agent_pin", ["id": sid, "key": key, "who": m.who, "text": String(m.text.prefix(600)),
                                                              "time": m.time ?? 0, "remove": remove])
            await loadChat(sid)
        }
    }
    /// Ask Claude Code for a short summary of the chat (uses a little of your usage; cached by the engine).
    func summarize(_ sid: String) {
        Task {
            let r = try? await StackAPI.shared.call("agent_summary", ["id": sid])
            if let m = r?["message"] as? String { banner.show(m) }
            await loadChat(sid)
        }
    }
    func cancelReply(_ id: String) {
        Task { _ = try? await StackAPI.shared.call("agent_reply", ["id": id, "cancel": true]); await loadAgents(); await loadChat(id) }
    }

    func loadAgents() async {
        do {
            let r = try await StackAPI.shared.call("agents", [:], as: CLAgents.self)
            hooks = r.hooks ?? false; loaded = true; loadError = nil
            let ss = r.sessions ?? []
            if ss != sessions { sessions = ss }
            loadedAt = Date()
            onSessions(ss)
            let rp = r.replies ?? [:]
            if rp != replies { replies = rp }
        } catch {
            if !loaded { loadError = error.localizedDescription }
        }
    }
    func loadHandoffs() async { await handoffCall([:]) }

    /// ops: accept (with mode), decline, continue (with message), open. Returns true when the engine took it.
    @discardableResult
    func handoffCall(_ body: [String: Any]) async -> Bool {
        let changing = body["op"] != nil
        if changing { busy = true }
        defer { if changing { busy = false } }
        do {
            let r = try await StackAPI.shared.call("handoffs", body)
            if let raw = r["handoffs"], let d = try? JSONSerialization.data(withJSONObject: raw),
               let hs = try? JSONDecoder().decode([CLHandoff].self, from: d) { handoffs = hs }
            if let m = r["message"] as? String { banner.show(m) }
            if changing { StackAPI.shared.changed() }
            return true
        } catch {
            if changing { banner.show(error.localizedDescription) }
            return false
        }
    }

    func forget(_ s: CLSession) { agentsCall(["forget": s.id]) }
    func clearEnded() { agentsCall(["clear_ended": true]) }
    /// Opens the Claude app at this chat (its resume link), or just the app.
    func openClaude(_ sid: String? = nil) {
        Task { _ = try? await StackAPI.shared.call("agents", ["open_claude": 1, "session": sid ?? ""]) }
    }
    private func agentsCall(_ body: [String: Any]) {
        Task {
            do { _ = try await StackAPI.shared.call("agents", body); StackAPI.shared.changed() }
            catch { banner.show(error.localizedDescription) }
            await loadAgents()
        }
    }

    /// A to-do to come back to this session.
    func followUp(_ s: CLSession) {
        let title = String("Check Claude: \(s.title ?? "session")".prefix(200))
        let project: Any = (s.project.map { $0 == "No folder" ? nil : $0 } ?? nil) ?? NSNull()
        Task {
            do {
                let r = try await StackAPI.shared.call("study", ["op": "add_task", "args": ["title": title, "project": project]])
                let m = r["message"] as? String ?? ""
                banner.show(m.isEmpty ? "Added to To-do." : m)
                StackAPI.shared.changed()
            } catch { banner.show(error.localizedDescription) }
        }
    }
}
