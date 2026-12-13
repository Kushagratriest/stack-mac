import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Chats: your team, one-to-one and in groups, plus agent corners (the only chats coding agents can read).
/// Lives on the team relay on KUSH-DELL; see Chat_Model.swift.
struct ChatsScreen: View {
    static let isReady = true
    @ObservedObject private var store = ChatStore.shared
    var body: some View {
        Group {
            if store.configured { ChatsView(store: store) } else { ChatJoinView(store: store) }
        }
        .onAppear { if store.configured && store.status == .notSetUp { store.start() } }
    }
}

// MARK: join (not set up yet)

struct ChatJoinView: View {
    @ObservedObject var store: ChatStore
    @State private var link = ""
    @State private var error: String?
    @State private var busy = false
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Chats").font(.system(size: 28, weight: .bold))
            Text("Chat with your team, share .md files, and keep an agent corner your coding agents can read. Paste the join link you got from your team's admin.")
                .font(.system(size: 14)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                TextField("https://…/join#stack1:…", text: $link).textFieldStyle(.plain).font(.system(size: 13, design: .monospaced))
                    .padding(.horizontal, 14).frame(height: 38)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.07)))
                    .onSubmit(join)
                Button(busy ? "Joining…" : "Join", action: join).buttonStyle(CLSmallPill(on: true)).disabled(busy || link.isEmpty)
            }
            if let error { Text(error).font(.system(size: 12)).foregroundStyle(.orange) }
            Spacer()
        }
        .padding(32).frame(maxWidth: 560, alignment: .leading).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    private func join() {
        busy = true; error = nil
        Task { error = await store.join(link); busy = false }
    }
}

// MARK: the two panes

struct ChatsView: View {
    @ObservedObject var store: ChatStore
    @State private var creating: String?                    // "dm" | "group" | "agent"
    @State private var inviting = false
    var body: some View {
        HStack(spacing: 0) {
            ChatList(store: store, create: { creating = $0 }, invite: { inviting = true })
                .frame(width: 270)
            Divider().opacity(0.4)
            Group {
                if let id = store.openRoom, let room = store.rooms.first(where: { $0.id == id }) {
                    ChatConversation(store: store, room: room).id(room.id)
                } else {
                    VStack(spacing: 6) {
                        Text(store.rooms.isEmpty ? "No chats yet" : "Pick a chat").font(.system(size: 15, weight: .semibold))
                        Text(store.rooms.isEmpty ? "Start one with the + button." : "Or start a new one with +.").font(.system(size: 13)).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .sheet(item: Binding(get: { creating.map { ChatKind(id: $0) } }, set: { creating = $0?.id })) { k in
            ChatNewSheet(store: store, kind: k.id) { creating = nil }
        }
        .sheet(isPresented: $inviting) { ChatInviteSheet(store: store) { inviting = false } }
    }
}

private struct ChatKind: Identifiable { var id: String }

struct ChatList: View {
    @ObservedObject var store: ChatStore
    var create: (String) -> Void
    var invite: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Chats").font(.system(size: 22, weight: .bold))
                Spacer()
                Menu {
                    Button("Message someone") { create("dm") }
                    Button("New group") { create("group") }
                    Button("New agent corner") { create("agent") }
                    if store.isAdmin { Divider(); Button("Invite someone…") { invite() } }
                } label: { Image(systemName: "square.and.pencil").font(.system(size: 15, weight: .medium)) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("New chat")
            }
            .padding(.horizontal, 18).padding(.top, 22).padding(.bottom, 6)
            ChatStatusLine(store: store).padding(.horizontal, 18).padding(.bottom, 10)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    let people = store.sorted.filter { !$0.isAgent }, corners = store.sorted.filter(\.isAgent)
                    ForEach(people) { r in row(r) }
                    if !corners.isEmpty {
                        Text("Agent corners").font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary)
                            .padding(.horizontal, 10).padding(.top, 14).padding(.bottom, 4)
                        ForEach(corners) { r in row(r) }
                    }
                }
                .padding(.horizontal, 8)
            }
        }
    }
    private func row(_ r: ChatRoom) -> some View {
        let on = store.openRoom == r.id, n = store.unread(r), last = store.messages[r.id]?.last
        return Button { store.openRoom = r.id; store.markRead(r.id) } label: {
            HStack(spacing: 10) {
                ChatAvatar(name: r.title(me: store.me), agent: r.isAgent, group: r.kind == "group", size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(r.title(me: store.me)).font(.system(size: 13, weight: n > 0 ? .bold : .semibold)).lineLimit(1)
                    Text(last.map { preview($0, r) } ?? (r.isAgent ? "Agents can read this" : "No messages yet"))
                        .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                if n > 0 {
                    Text("\(n)").font(.system(size: 11, weight: .bold)).foregroundStyle(.black)
                        .padding(.horizontal, 6).frame(minWidth: 18, minHeight: 18).background(Capsule().fill(Color.white))
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(on ? Color.white.opacity(0.1) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
    private func preview(_ m: ChatMessage, _ r: ChatRoom) -> String {
        let who = m.author.lowercased() == store.me.lowercased() ? "You: " : (r.isDirect ? "" : "\(m.author): ")
        let what = m.body.isEmpty ? (m.file_name.map { "📎 \($0)" } ?? "") : m.body.replacingOccurrences(of: "\n", with: " ")
        return who + what
    }
}

struct ChatStatusLine: View {
    @ObservedObject var store: ChatStore
    var body: some View {
        let (text, color): (String, Color) = {
            switch store.status {
            case .online: return ("Connected · \(store.me)", .green)
            case .connecting, .notSetUp: return ("Connecting…", .secondary)
            case .offline(let why): return (why, .orange)
            }
        }()
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(text).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

struct ChatAvatar: View {
    var name: String, agent = false, group = false, size: CGFloat
    var body: some View {
        let p = IslePerson.from(name)
        Circle().fill(agent ? AnyShapeStyle(Color(red: 0.85, green: 0.47, blue: 0.34).opacity(0.85))
                            : AnyShapeStyle(LinearGradient(colors: [p.hue.0, p.hue.1], startPoint: .top, endPoint: .bottom)))
            .frame(width: size, height: size)
            .overlay {
                if agent { Image(systemName: "sparkles").font(.system(size: size * 0.42, weight: .semibold)).foregroundStyle(.white) }
                else if group { Image(systemName: "person.2.fill").font(.system(size: size * 0.38)).foregroundStyle(.white) }
                else { Text(p.initials).font(.system(size: size * 0.4, weight: .semibold)).foregroundStyle(.white) }
            }
    }
}

// MARK: conversation

struct ChatConversation: View {
    @ObservedObject var store: ChatStore
    let room: ChatRoom
    @State private var draft = ""
    @State private var attach: URL?
    @State private var error: String?
    @State private var dropping = false
    @State private var adding = false
    @FocusState private var focused: Bool

    private var list: [ChatMessage] { store.messages[room.id] ?? [] }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.4)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(list.enumerated()), id: \.element.id) { i, m in
                            let prev = i > 0 ? list[i - 1] : nil
                            if prev == nil || !Calendar.current.isDate(prev!.date, inSameDayAs: m.date) {
                                Text(m.date.formatted(.dateTime.weekday(.wide).day().month()))
                                    .font(.system(size: 11, weight: .medium)).foregroundStyle(.tertiary)
                                    .frame(maxWidth: .infinity).padding(.vertical, 8)
                            }
                            ChatBubble(store: store, m: m, mine: m.author.lowercased() == store.me.lowercased(),
                                       showName: !room.isDirect && prev?.author != m.author)
                                .id(m.id)
                        }
                    }
                    .padding(.horizontal, 20).padding(.vertical, 14)
                }
                .onAppear { proxy.scrollTo(list.last?.id, anchor: .bottom) }
                .onChange(of: list.last?.id) { _, id in withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .bottom) }; store.markRead(room.id) }
            }
            composer
        }
        .onDrop(of: [.fileURL], isTargeted: $dropping) { items in
            _ = items.first?.loadObject(ofClass: URL.self) { u, _ in if let u { DispatchQueue.main.async { attach = u } } }
            return true
        }
        .overlay { if dropping { RoundedRectangle(cornerRadius: 14).strokeBorder(Color.white.opacity(0.4), style: StrokeStyle(lineWidth: 2, dash: [6])).padding(8) } }
        .sheet(isPresented: $adding) { ChatNewSheet(store: store, kind: "add", room: room) { adding = false } }
        .onAppear { store.markRead(room.id); focused = true }
    }

    private var header: some View {
        HStack(spacing: 12) {
            ChatAvatar(name: room.title(me: store.me), agent: room.isAgent, group: room.kind == "group", size: 36)
            VStack(alignment: .leading, spacing: 1) {
                Text(room.title(me: store.me)).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Text(room.isAgent ? "Agent corner · coding agents can read this · \(room.members.joined(separator: ", "))"
                                  : room.isDirect ? "Direct chat" : room.members.joined(separator: ", "))
                    .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if room.isAgent {
                Button { NSWorkspace.shared.open(ChatStore.cornerFolder.appendingPathComponent(room.name)) } label: { Image(systemName: "folder") }
                    .buttonStyle(.plain).help("The files agents read on this Mac")
            }
            if !room.isDirect {
                Menu {
                    Button("Add people…") { adding = true }
                    Button("Leave", role: .destructive) { Task { _ = await store.leave(room.id) } }
                } label: { Image(systemName: "ellipsis.circle").font(.system(size: 15)) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let error { Text(error).font(.system(size: 12)).foregroundStyle(.orange) }
            if let attach {
                HStack(spacing: 6) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: attach.path)).resizable().frame(width: 16, height: 16)
                    Text(attach.lastPathComponent).font(.system(size: 12, weight: .medium)).lineLimit(1)
                    Button { self.attach = nil } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10).frame(height: 28).background(Capsule().fill(Color.white.opacity(0.07)))
            }
            HStack(alignment: .bottom, spacing: 8) {
                Button(action: pick) { Image(systemName: "paperclip").font(.system(size: 15)) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).frame(height: 34).help("Attach a file (4 MB at most)")
                TextField(room.isAgent ? "Message the agent corner…" : "Message", text: $draft, axis: .vertical)
                    .textFieldStyle(.plain).font(.system(size: 14)).lineLimit(1...8).focused($focused)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 17, style: .continuous).fill(Color.white.opacity(0.07)))
                    .onSubmit(send)
                Button(action: send) {
                    Image(systemName: "arrow.up").font(.system(size: 14, weight: .bold)).foregroundStyle(.black)
                        .frame(width: 34, height: 34).background(Circle().fill(Color.white))
                }
                .buttonStyle(.plain).disabled(store.sending.contains(room.id) || (draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && attach == nil))
                .opacity(store.sending.contains(room.id) ? 0.5 : 1)
            }
        }
        .padding(.horizontal, 16).padding(.bottom, 14).padding(.top, 8)
    }

    private func pick() {
        let p = NSOpenPanel()
        p.canChooseFiles = true; p.canChooseDirectories = false; p.allowsMultipleSelection = false
        if p.runModal() == .OK { attach = p.url }
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines), file = attach
        guard !text.isEmpty || file != nil else { return }
        draft = ""; attach = nil; error = nil
        Task {
            if let e = await store.send(room.id, text: text, file: file) { error = e; draft = text; attach = file }
        }
    }
}

struct ChatBubble: View, Equatable {
    @ObservedObject var store: ChatStore
    var m: ChatMessage, mine: Bool, showName: Bool
    static func == (a: ChatBubble, b: ChatBubble) -> Bool { a.m == b.m && a.mine == b.mine && a.showName == b.showName }
    var body: some View {
        HStack {
            if mine { Spacer(minLength: 60) }
            VStack(alignment: mine ? .trailing : .leading, spacing: 3) {
                if showName && !mine { Text(m.author).font(.system(size: 11, weight: .semibold)).foregroundStyle(IslePerson.from(m.author).hue.0) }
                VStack(alignment: .leading, spacing: 6) {
                    if m.file != nil { ChatFileChip(store: store, m: m) }
                    if !m.body.isEmpty { CLMarkdown(text: m.body, size: 13.5).textSelection(.enabled) }
                }
                .padding(.horizontal, 13).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(mine ? Color.white.opacity(0.16) : Color.white.opacity(0.06)))
                Text(m.date.formatted(date: .omitted, time: .shortened)).font(.system(size: 10)).foregroundStyle(.tertiary)
            }
            if !mine { Spacer(minLength: 60) }
        }
    }
}

/// An attachment: downloads on click (then kept on this Mac) and opens in Quick Look.
struct ChatFileChip: View {
    @ObservedObject var store: ChatStore
    var m: ChatMessage
    @State private var busy = false
    @State private var gone = false
    var body: some View {
        let name = m.file_name ?? "file"
        let local = m.file.map { store.localURL($0, name) }
        let have = local.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        Button {
            Task {
                busy = true
                if let u = await store.fetch(m) { QuickLook.shared.show(u) } else { gone = true }
                busy = false
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: name.lowercased().hasSuffix(".md") ? "doc.text" : "doc").font(.system(size: 13))
                Text(name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                if let s = m.file_size { Text(ByteCountFormatter.string(fromByteCount: Int64(s), countStyle: .file)).font(.system(size: 11)).foregroundStyle(.tertiary) }
                if busy { ProgressView().controlSize(.mini) }
                if gone || (!have && m.file_ok == nil) { Text("removed after 30 days").font(.system(size: 11)).foregroundStyle(.orange) }
            }
            .padding(.horizontal, 10).frame(height: 28).background(Capsule().fill(Color.black.opacity(0.25)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if let local, have {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([local]) }
                Button("Copy Path") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(local.path, forType: .string) }
            }
        }
    }
}

// MARK: sheets

struct ChatNewSheet: View {
    @ObservedObject var store: ChatStore
    var kind: String                       // dm | group | agent | add
    var room: ChatRoom? = nil
    var done: () -> Void
    @State private var name = ""
    @State private var picked: Set<String> = []
    @State private var error: String?
    @State private var busy = false
    private var others: [String] {
        store.members.filter { $0.lowercased() != store.me.lowercased() && !(room?.members.contains($0) ?? false) }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(kind == "dm" ? "Message someone" : kind == "group" ? "New group" : kind == "agent" ? "New agent corner" : "Add people")
                .font(.system(size: 17, weight: .semibold))
            if kind == "agent" {
                Text("Coding agents on each member's Mac can read and post here, never in your other chats. Share specs and .md files here.")
                    .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if kind == "group" || kind == "agent" {
                TextField(kind == "agent" ? "Name, e.g. Hackathon agents" : "Group name", text: $name).textFieldStyle(.roundedBorder)
            }
            if others.isEmpty {
                Text(store.members.isEmpty ? "Loading people…" : "Nobody else yet. Kush can invite people.").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 4) {
                ForEach(others, id: \.self) { p in
                    Button {
                        if kind == "dm" { picked = [p] } else if picked.contains(p) { picked.remove(p) } else { picked.insert(p) }
                    } label: {
                        HStack(spacing: 10) {
                            ChatAvatar(name: p, size: 26)
                            Text(p).font(.system(size: 13))
                            Spacer()
                            Image(systemName: picked.contains(p) ? "checkmark.circle.fill" : "circle").foregroundStyle(picked.contains(p) ? .white : .secondary)
                        }
                        .padding(.vertical, 4).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
            if let error { Text(error).font(.system(size: 12)).foregroundStyle(.orange) }
            HStack {
                Spacer()
                Button("Cancel", action: done).keyboardShortcut(.cancelAction)
                Button(kind == "add" ? "Add" : "Start", action: go).keyboardShortcut(.defaultAction)
                    .disabled(busy || picked.isEmpty || ((kind == "group" || kind == "agent") && name.trimmingCharacters(in: .whitespaces).isEmpty))
            }
        }
        .padding(22).frame(width: 380)
        .task { if store.members.isEmpty { await store.loadMembers() } }
    }
    private func go() {
        busy = true; error = nil
        Task {
            if kind == "add", let room {
                error = await store.addPeople(room.id, Array(picked))
            } else {
                let (r, e) = await store.create(kind: kind, name: name.trimmingCharacters(in: .whitespaces), with: Array(picked))
                error = e
                if let r { store.openRoom = r.id }
                if kind == "agent", r != nil { _ = await store.ensureAgentKey() }
            }
            busy = false
            if error == nil { done() }
        }
    }
}

struct ChatInviteSheet: View {
    @ObservedObject var store: ChatStore
    var done: () -> Void
    @State private var name = ""
    @State private var link: String?
    @State private var error: String?
    @State private var copied = false
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Invite someone").font(.system(size: 17, weight: .semibold))
            if let link {
                Text("Send this link to \(name) privately (not in a group). Anyone with it can sign in as \(name). They paste it into Stack → Chats, on Mac or Windows.")
                    .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Text(link).font(.system(size: 11, design: .monospaced)).textSelection(.enabled).lineLimit(3)
                    .padding(10).background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.06)))
                HStack {
                    Spacer()
                    Button(copied ? "Copied" : "Copy link") {
                        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(link, forType: .string); copied = true
                    }
                    Button("Done", action: done).keyboardShortcut(.defaultAction)
                }
            } else {
                Text("They get a join link to paste into Stack → Chats.").font(.system(size: 12)).foregroundStyle(.secondary)
                TextField("Their name, e.g. Riya", text: $name).textFieldStyle(.roundedBorder)
                if let error { Text(error).font(.system(size: 12)).foregroundStyle(.orange) }
                HStack {
                    Spacer()
                    Button("Cancel", action: done).keyboardShortcut(.cancelAction)
                    Button("Create link") { Task { (link, error) = await store.invite(name.trimmingCharacters(in: .whitespaces)) } }
                        .keyboardShortcut(.defaultAction).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .padding(22).frame(width: 420)
    }
}
