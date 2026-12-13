import Foundation
import AppKit
import Security

// MARK: - Team chats over the Stack relay (KUSH-DELL, Tailscale Funnel :10000)
//
// One-to-one chats, groups, and agent corners (the only chats coding agents can read, with their own
// agent key). The relay is the existing team relay; chats live next to the stacks there.
// Battery: one open event stream (a heartbeat every 25 s); the chat list is fetched only when it changes.
// Attachments are kept on this Mac once downloaded; the relay drops them after 30 days.

struct ChatRoom: Codable, Identifiable, Equatable {
    var id: String, kind: String, name: String, created_by: String, created: String, seq: Int, members: [String]
    var isAgent: Bool { kind == "agent" }
    var isDirect: Bool { kind == "dm" }
    func title(me: String) -> String {
        if isDirect { return members.first { $0.lowercased() != me.lowercased() } ?? name }
        return name.isEmpty ? members.filter { $0.lowercased() != me.lowercased() }.joined(separator: ", ") : name
    }
}

struct ChatMessage: Codable, Identifiable, Equatable {
    var id: Int, room: String, author: String, body: String
    var file: String?, file_name: String?, file_size: Int?
    var created: String, seq: Int
    var file_ok: Int?
    var date: Date { ChatStore.iso.date(from: created) ?? Date() }
}

private struct ChatCache: Codable { var rooms: [ChatRoom] = []; var messages: [String: [ChatMessage]] = [:]; var cursor = 0; var read: [String: Int] = [:]; var synced: Bool? }

/// A join link, the same one Stack for Windows makes: `https://<relay>/join#stack1:<base64 {n, k, u, m}>`.
/// Pasted into a browser by mistake it opens the relay's /join page instead of a web search, and the part
/// after "#" (the key) is never sent anywhere. Also accepts a bare `stack1:...` and the older `stack-join:...`.
struct ChatInvite {
    var url: String, name: String, key: String, members: [String] = []
    var link: String {
        let j = try? JSONSerialization.data(withJSONObject: ["n": name, "k": key, "u": url, "m": members])
        return url.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/join#stack1:" + (j ?? Data()).base64URL
    }
    init(url: String, name: String, key: String, members: [String] = []) { self.url = url; self.name = name; self.key = key; self.members = members }
    init?(link: String) {
        var t = link.components(separatedBy: .whitespacesAndNewlines).joined()
        if let r = t.range(of: "#stack1:") { t = String(t[t.index(after: r.lowerBound)...]) }
        let body: Substring
        if t.hasPrefix("stack1:") { body = t.dropFirst(7) } else if t.hasPrefix("stack-join:") { body = t.dropFirst(11) } else { return nil }
        var b = String(body).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b.count % 4 != 0 { b += "=" }
        guard let d = Data(base64Encoded: b), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let u = o["u"] as? String, let n = o["n"] as? String, let k = o["k"] as? String,
              k.hasPrefix("sk_"), u.hasPrefix("https://") || u.hasPrefix("http://127.0.0.1") else { return nil }
        url = u; name = n; key = k; members = (o["m"] as? [String]) ?? []
    }
}

@MainActor
final class ChatStore: ObservableObject {
    static let shared = ChatStore()
    nonisolated static let iso: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f }()

    enum Status: Equatable { case notSetUp, connecting, online, offline(String) }
    @Published private(set) var status: Status = .notSetUp
    @Published private(set) var rooms: [ChatRoom] = []
    @Published private(set) var messages: [String: [ChatMessage]] = [:]
    @Published private(set) var members: [String] = []
    @Published private(set) var read: [String: Int] = [:]          // room → last seq you've seen
    @Published var openRoom: String?                                // the chat on screen (its messages count as read)
    @Published var sending: Set<String> = []

    /// A message from someone else arrived (room, author, text): the island shows it.
    var onIncoming: ((ChatRoom, ChatMessage) -> Void)?

    private(set) var me = UserDefaults.standard.string(forKey: "teamName") ?? ""
    private var base: URL? { UserDefaults.standard.string(forKey: "teamRelayURL").flatMap(URL.init(string:)) }
    private var key: String? { Keys.get(account: me) }
    private var cursor = 0
    private var synced = false
    private var stream: Task<Void, Never>?
    private var syncing = false, again = false
    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 30
        c.waitsForConnectivity = false
        return URLSession(configuration: c)
    }()

    static let folder: URL = {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Stack/Chats", isDirectory: true)
        try? FileManager.default.createDirectory(at: u.appendingPathComponent("files"), withIntermediateDirectories: true)
        return u
    }()
    /// Agent corners mirrored as plain files, so any agent on this Mac can read them without a key.
    static let cornerFolder: URL = {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Stack/Agent Corner", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()
    private var cacheURL: URL { Self.folder.appendingPathComponent("cache.json") }

    var configured: Bool { base != nil && !me.isEmpty && key != nil }
    var serverName: String { base?.host ?? "" }
    var isAdmin: Bool { (UserDefaults.standard.string(forKey: "teamAdmins") ?? "Kush").lowercased().split(separator: ",").contains { $0.trimmingCharacters(in: .whitespaces) == me.lowercased() } }

    func unread(_ room: ChatRoom) -> Int {
        let seen = read[room.id] ?? 0
        return (messages[room.id] ?? []).filter { $0.seq > seen && $0.author.lowercased() != me.lowercased() }.count
    }
    var totalUnread: Int { rooms.reduce(0) { $0 + unread($1) } }

    /// Rooms, most recent first.
    var sorted: [ChatRoom] {
        rooms.sorted { (messages[$0.id]?.last?.seq ?? $0.seq) > (messages[$1.id]?.last?.seq ?? $1.seq) }
    }

    /// Image checks only: fill the store with sample chats (no network, no Keychain).
    func loadPreview(rooms r: [ChatRoom], messages m: [String: [ChatMessage]], me name: String, members p: [String]) {
        preview = true
        me = name; rooms = r; messages = m; members = p; status = .online
    }
    private var preview = false

    // MARK: start, cache

    /// A key handed over in a file (set up from the command line): Stack moves it into its secrets file and deletes it.
    private func importKey() {
        let f = Self.folder.appendingPathComponent(".import-key.json")
        guard let d = try? Data(contentsOf: f), let o = try? JSONSerialization.jsonObject(with: d) as? [String: String],
              let name = o["name"], let k = o["key"] else { return }
        Keys.set(k, account: name)
        try? FileManager.default.removeItem(at: f)
        me = name
    }

    func start() {
        importKey()
        guard configured else { status = .notSetUp; return }
        if rooms.isEmpty, let d = try? Data(contentsOf: cacheURL), let c = try? JSONDecoder().decode(ChatCache.self, from: d) {
            rooms = c.rooms; messages = c.messages; cursor = c.cursor; read = c.read; synced = c.synced ?? (c.cursor > 0)
        }
        status = .connecting
        Task {
            await sync(); await loadMembers()
            if rooms.contains(where: \.isAgent) { _ = await ensureAgentKey() }
        }
        openStream()
        watchOutbox()
    }

    // MARK: agents posting (stack_corner_post in Stack's MCP server)
    //
    // An agent drops {"corner": name, "message": text, "file": path?} into Agent Corner/.outbox; Stack sends it
    // with the agent key (agent corners only) and removes the file, or leaves "<id>.error" saying why.
    private var outboxWatch: DispatchSourceFileSystemObject?
    static var outbox: URL { cornerFolder.appendingPathComponent(".outbox", isDirectory: true) }

    private func watchOutbox() {
        guard outboxWatch == nil else { return }
        try? FileManager.default.createDirectory(at: Self.outbox, withIntermediateDirectories: true)
        let fd = open(Self.outbox.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
        src.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.drainOutbox() } }
        src.setCancelHandler { close(fd) }
        src.resume()
        outboxWatch = src
        drainOutbox()
    }

    private var draining = false
    private func drainOutbox() {
        guard !draining else { return }
        let files = ((try? FileManager.default.contentsOfDirectory(at: Self.outbox, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" }
        guard !files.isEmpty else { return }
        draining = true
        Task {
            for f in files {
                let fail = { (why: String) in
                    try? why.write(to: f.deletingPathExtension().appendingPathExtension("error"), atomically: true, encoding: .utf8)
                    try? FileManager.default.removeItem(at: f)
                }
                guard let d = try? Data(contentsOf: f), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                      let corner = o["corner"] as? String else { fail("Not a valid outbox message"); continue }
                guard let room = rooms.first(where: { $0.isAgent && $0.name.caseInsensitiveCompare(corner) == .orderedSame }) else {
                    fail("No agent corner called \(corner). Corners: \(rooms.filter(\.isAgent).map(\.name).joined(separator: ", "))"); continue
                }
                guard await ensureAgentKey(), let key = Keys.get(account: me + ".agent") else { fail("Stack has no agent key yet"); continue }
                var body: [String: Any] = ["body": (o["message"] as? String) ?? ""]
                if let path = o["file"] as? String, !path.isEmpty {
                    let u = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
                    guard let fd = try? Data(contentsOf: u), fd.count <= 4 * 1024 * 1024 else { fail("Can't read \(path), or it's over 4 MB"); continue }
                    body["file"] = ["name": u.lastPathComponent, "data": fd.base64EncodedString()]
                }
                let (code, r) = await call("rooms/\(room.id)/messages", method: "POST", body: body, key: key)
                if code == 201 { try? FileManager.default.removeItem(at: f) } else { fail((r?["error"] as? String) ?? "Can't reach the chat server") }
            }
            draining = false
            await sync()
        }
    }

    private func save() {
        guard !preview else { return }                          // image checks never touch the real cache
        let c = ChatCache(rooms: rooms, messages: messages, cursor: cursor, read: read, synced: synced)
        if let d = try? JSONEncoder().encode(c) { try? d.write(to: cacheURL, options: .atomic) }
    }

    func markRead(_ room: String) {
        guard let last = messages[room]?.last?.seq, (read[room] ?? 0) < last else { return }
        read[room] = last
        save()
    }

    // MARK: HTTP

    private func request(_ path: String, method: String = "GET", body: Any? = nil, key k: String? = nil) -> URLRequest? {
        guard let base, let key = k ?? key, let url = URL(string: path, relativeTo: base) else { return nil }
        var r = URLRequest(url: url)
        r.httpMethod = method
        r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        if let body {
            r.httpBody = try? JSONSerialization.data(withJSONObject: body)
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return r
    }

    private func call(_ path: String, method: String = "GET", body: Any? = nil, key k: String? = nil) async -> (Int, [String: Any]?) {
        guard let r = request(path, method: method, body: body, key: k) else { return (0, nil) }
        do {
            let (d, resp) = try await session.data(for: r)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            return (code, try? JSONSerialization.jsonObject(with: d) as? [String: Any])
        } catch { return (0, ["error": error.localizedDescription]) }
    }

    private func decode<T: Decodable>(_ v: Any?, _ t: T.Type) -> T? {
        guard let v, let d = try? JSONSerialization.data(withJSONObject: v) else { return nil }
        return try? JSONDecoder().decode(t, from: d)
    }

    // MARK: sync

    func sync() async {
        if syncing { again = true; return }
        syncing = true
        defer { syncing = false; if again { again = false; Task { await sync() } } }
        var more = true
        while more {
            let (code, o) = await call("chat?since=\(cursor)")
            guard code == 200, let o else {
                status = code == 401 ? .offline("Your chat key stopped working. Ask Kush for a new join link.") : .offline("Can't reach the chat server")
                return
            }
            status = .online
            let fresh = decode(o["rooms"], [ChatRoom].self) ?? rooms
            let new = decode(o["messages"], [ChatMessage].self) ?? []
            let first = !synced                                       // the very first fetch is history: no island notes
            rooms = fresh
            for m in new {
                var list = messages[m.room] ?? []
                if let i = list.firstIndex(where: { $0.id == m.id }) { list[i] = m } else { list.append(m) }
                messages[m.room] = list
                if !first, m.author.lowercased() != me.lowercased(), let room = rooms.first(where: { $0.id == m.room }) {
                    if openRoom == m.room && NSApp.isActive { read[m.room] = m.seq } else { onIncoming?(room, m) }
                }
            }
            if first { for (r, list) in messages { if let s = list.last?.seq { read[r] = max(read[r] ?? 0, s) } } }
            cursor = o["cursor"] as? Int ?? cursor
            synced = true
            more = o["more"] as? Bool ?? false
            mirrorCorners(new)
        }
        if rooms.contains(where: \.isAgent) { _ = await ensureAgentKey() }
        if let o = openRoom, NSApp.isActive { markRead(o) }
        save()
    }

    func loadMembers() async {
        let (code, o) = await call("members")
        if code == 200, let m = o?["members"] as? [String] { members = m }
    }

    /// The event stream: wakes only when something changes (plus the relay's 25 s heartbeat).
    private func openStream() {
        stream?.cancel()
        stream = Task { [weak self] in
            var wait: UInt64 = 5
            while !Task.isCancelled {
                guard let self, var r = self.request("events") else { return }
                r.timeoutInterval = 90
                do {
                    let (bytes, resp) = try await self.session.bytes(for: r)
                    guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                    wait = 5
                    if self.status != .online { await self.sync() }
                    for try await line in bytes.lines {
                        guard line.hasPrefix("data:"), let d = line.dropFirst(5).data(using: .utf8),
                              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { continue }
                        if let c = o["chat"] as? Int, c != self.cursor { await self.sync() }
                    }
                } catch {
                    if Task.isCancelled { return }
                    if case .online = self.status { self.status = .offline("Reconnecting…") }
                }
                try? await Task.sleep(nanoseconds: wait * 1_000_000_000)
                wait = min(wait * 2, 120)                             // asleep or offline: back off, don't spin
            }
        }
    }

    // MARK: actions

    @discardableResult
    func send(_ room: String, text: String, file: URL? = nil) async -> String? {
        var body: [String: Any] = ["body": text]
        if let file {
            guard let d = try? Data(contentsOf: file) else { return "Couldn't read \(file.lastPathComponent)" }
            guard d.count <= 4 * 1024 * 1024 else { return "\(file.lastPathComponent) is over 4 MB" }
            body["file"] = ["name": file.lastPathComponent, "data": d.base64EncodedString()]
        }
        sending.insert(room)
        defer { sending.remove(room) }
        let (code, o) = await call("rooms/\(room)/messages", method: "POST", body: body)
        guard code == 201 else { return (o?["error"] as? String) ?? "Not sent: can't reach the chat server" }
        if let m = decode(o?["message"], ChatMessage.self) {
            var list = messages[room] ?? []
            if !list.contains(where: { $0.id == m.id }) { list.append(m) }
            messages[room] = list
            read[room] = max(read[room] ?? 0, m.seq)
            if let file, let fid = m.file {                          // keep your own copy: no download needed later
                try? FileManager.default.copyItem(at: file, to: localURL(fid, m.file_name ?? file.lastPathComponent))
            }
            mirrorCorners([m])
            save()
        }
        return nil
    }

    func create(kind: String, name: String, with people: [String]) async -> (ChatRoom?, String?) {
        let (code, o) = await call("rooms", method: "POST", body: ["kind": kind, "name": name, "members": people])
        guard code == 201, let r = decode(o?["room"], ChatRoom.self) else { return (nil, (o?["error"] as? String) ?? "Can't reach the chat server") }
        if !rooms.contains(where: { $0.id == r.id }) { rooms.append(r) }
        await sync()
        return (r, nil)
    }

    func addPeople(_ room: String, _ people: [String]) async -> String? {
        let (code, o) = await call("rooms/\(room)/members", method: "POST", body: ["add": people])
        if code == 200 { await sync(); return nil }
        return (o?["error"] as? String) ?? "Can't reach the chat server"
    }

    func leave(_ room: String) async -> String? {
        let (code, o) = await call("rooms/\(room)/members", method: "POST", body: ["leave": true])
        guard code == 200 else { return (o?["error"] as? String) ?? "Can't reach the chat server" }
        rooms.removeAll { $0.id == room }
        messages[room] = nil
        if openRoom == room { openRoom = nil }
        save()
        return nil
    }

    /// Admin only: a new teammate and their join link.
    func invite(_ name: String) async -> (String?, String?) {
        let (code, o) = await call("invites", method: "POST", body: ["name": name])
        guard code == 201, let k = o?["key"] as? String, let n = o?["name"] as? String, let base else {
            return (nil, (o?["error"] as? String) ?? "Can't reach the chat server")
        }
        await loadMembers()
        return (ChatInvite(url: base.absoluteString, name: n, key: k, members: members).link, nil)
    }

    /// Join with a link from Kush: checks it works, then keeps the key in Stack's private secrets file.
    func join(_ link: String) async -> String? {
        guard let inv = ChatInvite(link: link) else { return "That isn't a Stack join link. Paste the whole link you were sent." }
        UserDefaults.standard.set(inv.url, forKey: "teamRelayURL")
        let (code, _) = await call("chat?since=0", key: inv.key)
        guard code == 200 else {
            UserDefaults.standard.removeObject(forKey: "teamRelayURL")
            return code == 401 ? "That link doesn't work any more. Ask for a new one." : "Can't reach the chat server"
        }
        Keys.set(inv.key, account: inv.name)
        UserDefaults.standard.set(inv.name, forKey: "teamName")
        me = inv.name
        start()
        return nil
    }

    /// The key agents on this Mac use for agent corners (never your own key). Made once, kept with Stack's secrets.
    func ensureAgentKey() async -> Bool {
        if Keys.get(account: me + ".agent") != nil { return true }
        let (code, o) = await call("keys", method: "POST", body: ["scope": "agent", "label": "Agents on \(Host.current().localizedName ?? "Mac")"])
        guard code == 201, let k = o?["key"] as? String else { return false }
        Keys.set(k, account: me + ".agent")
        return true
    }

    // MARK: files

    func localURL(_ fid: String, _ name: String) -> URL { Self.folder.appendingPathComponent("files/\(fid)-\(name)") }

    /// A message's attachment on this Mac: downloaded once, then kept (the relay deletes its copy after 30 days).
    func fetch(_ m: ChatMessage) async -> URL? {
        guard let fid = m.file else { return nil }
        let u = localURL(fid, m.file_name ?? "file")
        if FileManager.default.fileExists(atPath: u.path) { return u }
        guard let r = request("files/\(fid)"), let (d, resp) = try? await session.data(for: r),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        try? d.write(to: u, options: .atomic)
        return u
    }

    /// Agent corners as files: one folder per corner, a running log plus every shared file.
    private func mirrorCorners(_ new: [ChatMessage]) {
        for m in new {
            guard let room = rooms.first(where: { $0.id == m.room }), room.isAgent else { continue }
            let dir = Self.cornerFolder.appendingPathComponent(room.name.replacingOccurrences(of: "/", with: "-"), isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let log = dir.appendingPathComponent("chat.md")
            let line = "\n**\(m.author)** · \(m.created)\n\n\(m.body)\(m.file_name.map { "\n\n[file: \($0)]" } ?? "")\n"
            if let h = try? FileHandle(forWritingTo: log) { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() }
            else { try? ("# \(room.name)\n" + line).write(to: log, atomically: true, encoding: .utf8) }
            if m.file != nil {
                Task { if let u = await fetch(m) { try? FileManager.default.copyItem(at: u, to: dir.appendingPathComponent(m.file_name ?? u.lastPathComponent)) } }
            }
        }
    }

    // MARK: keys (in Stack's private secrets file, never the Keychain: see Secrets.swift)

    enum Keys {
        static func set(_ v: String, account: String) { StackSecrets.set("chat:" + account, v) }
        static func get(account: String) -> String? { account.isEmpty ? nil : StackSecrets.get("chat:" + account) }
    }
}
