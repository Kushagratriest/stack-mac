import SwiftUI
import AppKit

/// Claude: your Claude Code sessions and hand-offs to Antigravity.
/// The list is a grid of cards (your turn, working, earlier); a card opens its chat, where you can read
/// the whole conversation and reply. Forks of one chat ("… (fork)") are one thread with parts.
struct ClaudeScreen: View {
    static let isReady = true
    @ObservedObject private var store = ClaudeStore.shared
    var body: some View { ClaudeView(store: store) }
}

enum CLTab: Hashable { case code, agents }
enum CLOpen: Equatable { case thread(String), handoff(String) }

struct ClaudeView: View {
    @ObservedObject var store: ClaudeStore
    var live = true                                  // false in image checks: no polling, no scroll views
    var initialOpen: CLOpen? = nil
    var initialTab: CLTab = .code
    @State private var tab: CLTab = .code
    @State private var open: CLOpen?
    @State private var forgetting: CLSession?
    @State private var showAllEarlier = false
    @State private var askingNewFolder = false
    @State private var newFolderName = ""
    @State private var newFolderFor: String?            // a chat to move into the new folder
    @State private var renaming: CLFolder?
    @ObservedObject private var vis = WindowVisibility.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var anim: Animation { reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.42, dampingFraction: 0.88) }

    var body: some View {
        ZStack {
            if let o = open {
                CLChatScreen(store: store, open: o, live: live,
                             select: { n in withAnimation(anim) { open = n } },
                             close: { withAnimation(anim) { open = nil } },
                             forget: { forgetting = $0 })
                    .transition(reduceMotion ? .opacity : .asymmetric(insertion: .scale(scale: 0.97).combined(with: .opacity), removal: .opacity))
            } else {
                Group {
                    if live { ScrollView { listPage } } else { listPage.frame(maxHeight: .infinity, alignment: .top) }
                }
                .transition(.opacity)
            }
            StackBannerView(banner: store.banner)
        }
        .environment(\.openURL, OpenURLAction { url in               // file links open in Quick Look, web links in the browser
            if url.isFileURL { QuickLook.shared.show(url); return .handled }
            return .systemAction
        })
        .onAppear { tab = initialTab; if let o = initialOpen { open = o } }
        // other parts of the Mac (later: the island's notifications) can open a chat by its title
        .onReceive(DistributedNotificationCenter.default().publisher(for: Notification.Name("com.user.stack.chat"))) { n in
            guard let want = (n.object as? String)?.lowercased() else { return }
            // "id:<session id>" opens the chat holding that session; anything else matches a chat's title
            let t = want.hasPrefix("id:") ? store.threads.first { $0.parts.contains { $0.id.lowercased() == want.dropFirst(3) } }
                                          : store.threads.first { $0.title.lowercased().hasPrefix(want) }
            guard let t else { return }
            withAnimation(anim) { tab = .code; open = .thread(t.id) }
        }
        .task(id: vis.visible) {                        // sessions every 5 s, hand-offs every 6 s while one works; nothing while hidden
            guard live else { return }
            await store.loadAgents()
            await store.loadHandoffs()
            guard vis.visible else { return }
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                if Task.isCancelled { break }
                tick += 1
                await store.loadAgents()
                if store.handoffs.contains(where: { $0.active }) || tick % 6 == 0 { await store.loadHandoffs() }
            }
        }
        .confirmationDialog("Remove “\(forgetting?.title ?? "New session")” from the list?",
                            isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } })) {
            Button("Remove") { if let s = forgetting { store.forget(s) }; forgetting = nil; withAnimation(anim) { open = nil } }
        } message: { Text("The session itself stays in Claude.") }
    }

    // MARK: list

    private var listPage: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center) {
                Text("Claude").font(.system(size: 28, weight: .bold))
                Spacer()
                CLTabs(tab: $tab, code: store.threads.filter { $0.working || $0.yourTurn }.count,
                       agents: store.handoffs.filter { $0.active || ["proposed", "question"].contains($0.status) }.count,
                       agentsAlert: store.handoffs.contains { ["proposed", "question"].contains($0.status) })
            }
            if tab == .code && store.loaded && !store.sessions.isEmpty { folderBar }
            if tab == .code { sessionsList } else { handoffList }
        }
        .frame(maxWidth: 860)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 28).padding(.top, 56).padding(.bottom, 40)
        .animation(anim, value: tab)
    }

    /// Folders: All, one per project (automatic), then yours. Right-click yours to rename or delete.
    private var folderBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                folderPill(key: nil, name: "All", count: store.threads.count)
                ForEach(store.folderChoices, id: \.key) { c in
                    folderPill(key: c.key, name: c.name, count: c.count, custom: c.key.hasPrefix("custom:"))
                }
                Button { newFolderFor = nil; newFolderName = ""; askingNewFolder = true } label: {
                    Image(systemName: "folder.badge.plus").font(.system(size: 13)).frame(width: 34, height: 30)
                        .background(Capsule().fill(Color.white.opacity(0.06)))
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .help("New folder")
                .accessibilityLabel("New folder")
            }
        }
        .alert(renaming == nil ? "New folder" : "Rename folder", isPresented: $askingNewFolder) {
            TextField("Name", text: $newFolderName)
            Button(renaming == nil ? "Create" : "Rename") { saveFolderName() }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
        .task { await store.loadFolders() }
    }

    private func folderPill(key: String?, name: String, count: Int, custom: Bool = false) -> some View {
        let on = store.currentFolder == key
        return Button { withAnimation(anim) { store.currentFolder = key } } label: {
            HStack(spacing: 6) {
                if custom { Image(systemName: "folder").font(.system(size: 11)) }
                Text(name)
                Text("\(count)").opacity(0.5)
            }
            .font(.system(size: 12.5, weight: .semibold)).padding(.horizontal, 13).frame(height: 30)
            .foregroundStyle(on ? Color.black : Color.white)
            .background(Capsule().fill(on ? Color.white : Color.white.opacity(0.07)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .dropDestination(for: String.self) { items, _ in          // drag a chat card onto a folder
            guard custom, let k = key, let thread = items.first else { return false }
            store.folderOp(["op": "move", "key": thread, "folder": String(k.dropFirst(7))])
            return true
        }
        .contextMenu {
            if custom, let k = key, let f = store.folders.folders.first(where: { "custom:\($0.id)" == k }) {
                Button("Rename…") { renaming = f; newFolderName = f.name; askingNewFolder = true }
                Button("Delete Folder") { store.folderOp(["op": "delete", "id": f.id]) }
            }
        }
    }

    private func saveFolderName() {
        let name = newFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
        defer { renaming = nil; newFolderFor = nil }
        guard !name.isEmpty else { return }
        if let f = renaming { store.folderOp(["op": "rename", "id": f.id, "name": name]); return }
        let moveThis = newFolderFor
        Task {
            guard let made = try? await StackAPI.shared.call("chat_folders", ["op": "create", "name": name]) else { return }
            let id = ((made["created"] as? [String: Any])?["id"] as? String)
                ?? ((made["folders"] as? [[String: Any]])?.last { ($0["name"] as? String) == name }?["id"] as? String)
            if let t = moveThis, let id { store.folderOp(["op": "move", "key": t, "folder": id]) } else { await store.loadFolders() }
        }
    }

    private let cols = [GridItem(.adaptive(minimum: 300), spacing: 14, alignment: .top)]

    @ViewBuilder private var sessionsList: some View {
        if let e = store.loadError, !store.loaded {
            SMCard {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Couldn't load your sessions").font(.system(size: 14, weight: .semibold))
                        Text(e).font(.system(size: 12.5)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Try again") { Task { await store.loadAgents() } }.buttonStyle(PillButtonStyle())
                }
            }
        } else if store.hooks == false {
            SMCard {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Not connected yet").font(.system(size: 16, weight: .semibold))
                    Text("Stack shows every Claude Code session — what it's doing, when it's done, when it needs you — using Claude Code hooks. They run inside Claude, so tracking uses none of your usage limit.")
                        .font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Text("Ask Claude to “turn on the Stack tracker” to connect it.").font(.system(size: 13))
                }
            }
        } else if store.loaded && store.sessions.isEmpty {
            CLEmpty(title: "Nothing yet", text: "Start a Claude Code session and it shows up here.")
        } else if store.loaded {
            let ts = store.visibleThreads
            let turn = ts.filter { $0.yourTurn }, working = ts.filter { $0.working }
            let earlier = ts.filter { !$0.yourTurn && !$0.working }
            if turn.isEmpty && working.isEmpty { CLEmpty(title: "All quiet", text: "No session needs you right now.") }
            if !turn.isEmpty {
                CLSectionTitle(title: "Your turn", count: turn.count)
                LazyVGrid(columns: cols, spacing: 14) { ForEach(turn) { threadCard($0) } }
            }
            if !working.isEmpty {
                CLSectionTitle(title: "Working", count: working.count).padding(.top, 6)
                LazyVGrid(columns: cols, spacing: 14) { ForEach(working) { threadCard($0) } }
            }
            if !earlier.isEmpty {
                HStack(alignment: .firstTextBaseline) {
                    CLSectionTitle(title: "Earlier", count: earlier.count)
                    Spacer()
                    Button("Clear") { store.clearEnded() }.buttonStyle(.plain)
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                        .help("Remove ended sessions from the list")
                }
                .padding(.top, 6)
                CLFlow(spacing: 8) {
                    ForEach(showAllEarlier ? earlier : Array(earlier.prefix(6))) { t in
                        Button { withAnimation(anim) { open = .thread(t.id) } } label: {
                            HStack(spacing: 6) {
                                Text(t.title).lineLimit(1)
                                if t.parts.count > 1 { Text("\(t.parts.count)").foregroundStyle(.tertiary) }
                            }
                            .font(.system(size: 13, weight: .medium)).padding(.horizontal, 14).frame(height: 34)
                            .background(Capsule().fill(Color.white.opacity(0.07)))
                            .foregroundStyle(.secondary)
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .contextMenu { Button("Remove from list…") { forgetting = t.head } }
                    }
                    if earlier.count > 6 {
                        Button(showAllEarlier ? "Less" : "+\(earlier.count - 6)") { withAnimation(anim) { showAllEarlier.toggle() } }
                            .buttonStyle(.plain).font(.system(size: 13, weight: .medium)).foregroundStyle(.tertiary)
                            .frame(height: 34).padding(.horizontal, 6)
                    }
                }
            }
        }
    }

    private func threadCard(_ t: CLThread) -> some View {
        let s = t.head
        let meta = [s.project == "No folder" ? nil : s.project, t.stateWord + (t.needsYou && !(s.note ?? "").isEmpty ? " — \(s.note!)" : ""),
                    t.parts.count > 1 ? "\(t.parts.count) parts" : nil, s.updated.map { TodoDate.ago($0) }].compactMap { $0 }.joined(separator: " · ")
        let reply = t.parts.compactMap { store.replies[$0.id] }.first
        return CLCard(deck: t.parts.count, status: t.working ? "working" : t.needsYou ? "needs_you" : "") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(t.title).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 6)
                    Menu { sessionMenu(t) } label: { Image(systemName: "ellipsis").frame(width: 24, height: 20) }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .accessibilityLabel("More for \(t.title)")
                }
                Text(meta).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
                if let r = reply, r.state != "error" {
                    Label(r.state == "queued" ? "Sends when it finishes: \(r.message)" : "Sending: \(r.message)", systemImage: "arrow.up.circle")
                        .font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
                }
                Text(s.said ?? s.last_prompt ?? "").font(.system(size: 14.5)).foregroundStyle(Color.white.opacity(0.85))
                    .lineLimit(3).lineSpacing(2).padding(.top, 2)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .onTapGesture { withAnimation(anim) { open = .thread(t.id) } }
        .draggable(t.id)                                  // drop it on a folder
        .contextMenu { sessionMenu(t) }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Opens the chat")
    }

    @ViewBuilder private func sessionMenu(_ t: CLThread) -> some View {
        Button("Open chat") { withAnimation(anim) { open = .thread(t.id) } }
        Menu("Move to Folder") {
            ForEach(store.folders.folders) { f in
                Button(f.name) { store.folderOp(["op": "move", "key": t.id, "folder": f.id]) }
                    .disabled(store.folderKey(t) == "custom:\(f.id)")
            }
            if !store.folders.folders.isEmpty { Divider() }
            Button("Back to \(t.head.project.map { $0 == "No folder" ? "Other" : $0 } ?? "Other") (automatic)") {
                store.folderOp(["op": "move", "key": t.id, "folder": NSNull()])
            }
            .disabled(store.folders.assign[t.id] == nil)
            Divider()
            Button("New Folder…") { newFolderFor = t.id; newFolderName = ""; askingNewFolder = true }
        }
        Button("Open in Claude") { store.openClaude(t.head.id) }
        Button("Add a follow-up to-do") { store.followUp(t.head) }
        Divider()
        Button("Remove from list…") { forgetting = t.head }
    }

    // MARK: hand-offs (Antigravity)

    @ViewBuilder private var handoffList: some View {
        let hs = store.handoffs
        let you = hs.filter { ["proposed", "question"].contains($0.status) }
        let working = hs.filter { $0.active }
        let earlier = hs.filter { !you.contains($0) && !working.contains($0) }
        if hs.isEmpty {
            CLEmpty(title: "No hand-offs", text: "Ask Claude to hand a task to Antigravity and it shows up here.")
        }
        if !you.isEmpty {
            CLSectionTitle(title: "Your turn", count: you.count)
            LazyVGrid(columns: cols, spacing: 14) { ForEach(you) { handoffCard($0) } }
        }
        if !working.isEmpty {
            CLSectionTitle(title: "Working", count: working.count).padding(.top, 6)
            LazyVGrid(columns: cols, spacing: 14) { ForEach(working) { handoffCard($0) } }
        }
        if !earlier.isEmpty {
            CLSectionTitle(title: "Earlier", count: earlier.count).padding(.top, 6)
            LazyVGrid(columns: cols, spacing: 14) { ForEach(earlier) { handoffCard($0).opacity(0.6) } }
        }
    }

    private func handoffCard(_ h: CLHandoff) -> some View {
        let last = (h.messages ?? []).last { !($0.text ?? "").isEmpty && $0.text != "accepted" }?.text ?? h.what ?? ""
        return CLCard(deck: 1, status: h.active ? "working" : ["proposed", "question"].contains(h.status) ? "needs_you" : "") {
            VStack(alignment: .leading, spacing: 8) {
                Text(h.title).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                Text(["to \(h.to)", CLLabels.handoff[h.status] ?? h.status, h.mode.map { "mode \($0)" }].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
                Text(CLPlain.text(last)).font(.system(size: 14.5)).foregroundStyle(Color.white.opacity(0.85)).lineLimit(3).lineSpacing(2).padding(.top, 2)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .onTapGesture { withAnimation(anim) { open = .handoff(h.id) } }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - Chat

struct CLChatScreen: View {
    @ObservedObject var store: ClaudeStore
    let open: CLOpen
    var live = true
    let select: (CLOpen) -> Void
    let close: () -> Void
    let forget: (CLSession) -> Void
    @State private var part: String?
    @State private var draft = ""
    @State private var mode = "plan"
    @State private var agyMode = "plan"
    @State private var nearBottom = true
    @State private var unseenBelow = false
    @State private var seenBefore: Double?               // last message time you'd seen when you opened this chat
    @State private var jumpTo: String?
    @State private var catchUpOpen = false
    @State private var closedFolders: Set<String> = []       // folders you folded in the sidebar
    @State private var openForks: Set<String> = []           // threads whose forks are shown
    @State private var openSteps: Set<String> = []
    @State private var attachments: [URL] = []
    @State private var quoteAt: CGPoint?                 // where the floating Quote button sits (pane coordinates)
    @State private var paneFrame: CGRect = .zero         // the chat pane, in window coordinates
    @State private var mouseWatch: Any?
    @State private var keyWatch: Any?
    @State private var grabbed: String?                  // the selection, read the moment you press the Quote button
    @ObservedObject private var vis = WindowVisibility.shared
    @FocusState private var typing: Bool

    private var thread: CLThread? {
        if case .thread(let id) = open { return store.threads.first { $0.id == id } }
        return nil
    }
    private var handoff: CLHandoff? {
        if case .handoff(let id) = open { return store.handoffs.first { $0.id == id } }
        return nil
    }
    /// The session (part) on screen: the one picked, else the newest.
    private var sid: String? { thread.map { t in t.parts.first { $0.id == part }?.id ?? t.head.id } }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            rail.frame(width: 220)
            VStack(alignment: .leading, spacing: 0) {
                if let t = thread { threadPane(t) }
                else if let h = handoff { handoffPane(h) }
                else { CLEmpty(title: "Gone", text: "This chat isn't in the list any more."); Spacer() }
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.top, 28)                                   // clears the window's drag strip, like the list's top
            .coordinateSpace(name: "chatpane")
            .onDrop(of: [.fileURL, .image], isTargeted: nil) { providers in takeAttachments(providers); return true }
            .background(GeometryReader { g in Color.clear.onAppear { paneFrame = g.frame(in: .global) }
                .onChange(of: g.frame(in: .global)) { _, f in paneFrame = f } })
            .overlay(alignment: .topLeading) {
                if let p = quoteAt {
                    Button(action: quoteSelection) {
                        Label("Quote", systemImage: "quote.opening").font(.system(size: 12.5, weight: .semibold))
                            .padding(.horizontal, 12).frame(height: 28)
                            .foregroundStyle(.black).background(Capsule().fill(Color.white))
                            .shadow(color: .black.opacity(0.4), radius: 8, y: 2)
                    }
                    .buttonStyle(.plain)
                    .position(x: min(max(p.x, 50), paneFrame.width - 50), y: max(p.y - 26, 20))
                    .transition(.opacity)
                    .help("Quote the selected text in your reply")
                }
            }
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(white: 0.03)))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.white.opacity(0.08)))
        }
        .padding(8).padding(.trailing, 16)
        .padding(.leading, live ? -StackLayout.pageX : 0)        // reaches into the sidebar's spot (the sidebar fades out)
        .onAppear { if live { Chrome.shared.immersive = true; watchSelection() }; markOpened() }
        .onDisappear {
            markSeen()
            if live { Chrome.shared.immersive = false }
            if let m = mouseWatch { NSEvent.removeMonitor(m); mouseWatch = nil }
            if let k = keyWatch { NSEvent.removeMonitor(k); keyWatch = nil }
        }
        .onChange(of: sid) { old, _ in markSeen(old); markOpened() }
        .task(id: "\(sid ?? "")|\(vis.visible)") {           // the open chat refreshes every 4 s while you can see it
            guard live, let id = sid else { return }
            await store.loadChat(id)
            while !Task.isCancelled && vis.visible {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                if Task.isCancelled { break }
                await store.loadChat(id)
            }
        }
        .onExitCommand { close() }
    }

    /// A drag or double-click over the messages selects text: offer a Quote button where it ended.
    private func watchSelection() {
        guard mouseWatch == nil else { return }
        var downAt: NSPoint?
        keyWatch = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            // ⌘V with a picture (a screenshot) on the clipboard: attach it. The text box would ignore it.
            guard e.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, e.charactersIgnoringModifiers == "v" else { return e }
            let pb = NSPasteboard.general
            let files = (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
            let pics = files.filter { ["png", "jpg", "jpeg", "heic", "gif", "webp", "tiff", "pdf"].contains($0.pathExtension.lowercased()) }
            if !pics.isEmpty { attachments += pics.filter { !attachments.contains($0) }; return nil }
            if pb.string(forType: .string) == nil, let img = NSImage(pasteboard: pb), let url = Attachments.save(img) {
                attachments.append(url); return nil
            }
            return e
        }
        mouseWatch = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { e in
            guard let win = e.window else { return e }
            let p = e.locationInWindow
            let g = CGPoint(x: p.x, y: win.contentLayoutRect.height + (win.frame.height - win.contentLayoutRect.height) - p.y)
            let local = CGPoint(x: g.x - paneFrame.minX, y: g.y - paneFrame.minY)
            if e.type == .leftMouseDown {
                if let q = quoteAt, abs(local.x - min(max(q.x, 50), paneFrame.width - 50)) < 55, abs(local.y - max(q.y - 26, 20)) < 16 {
                    grabbed = readSelection()                  // read it now, before the click can clear the selection
                    return e
                }
                downAt = p
                if quoteAt != nil { withAnimation(.easeOut(duration: 0.12)) { quoteAt = nil } }
            } else if let d = downAt {
                let dragged = hypot(p.x - d.x, p.y - d.y) > 4 || e.clickCount >= 2
                downAt = nil
                if dragged && paneFrame.contains(g) && local.y > 140 {     // over the messages, not the header
                    DispatchQueue.main.async { withAnimation(.easeOut(duration: 0.12)) { quoteAt = local } }
                }
            }
            return e
        }
    }

    /// The selected text, read through Copy; your clipboard is put back right after.
    private func readSelection() -> String? {
        let pb = NSPasteboard.general
        let before = pb.changeCount, saved = pb.string(forType: .string)
        NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil)
        guard pb.changeCount != before, let sel = pb.string(forType: .string) else { return nil }
        if let s = saved { pb.clearContents(); pb.setString(s, forType: .string) }
        return sel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : sel
    }

    private func quoteSelection() {
        if let sel = grabbed ?? readSelection() { quote(sel) }
        grabbed = nil
        withAnimation(.easeOut(duration: 0.12)) { quoteAt = nil }
    }

    // "New since you were here": the newest message time you've seen, per session
    private func markOpened() {
        guard let id = sid else { return }
        let v = UserDefaults.standard.double(forKey: "clSeen.\(id)")
        seenBefore = v > 0 ? v : nil
        nearBottom = true; unseenBelow = false; catchUpOpen = false
    }
    private func markSeen(_ id: String? = nil) {
        guard let id = id ?? sid, let last = store.chats[id]?.messages.last?.time else { return }
        UserDefaults.standard.set(last, forKey: "clSeen.\(id)")
    }

    // MARK: rail (takes the main sidebar's place)

    private var rail: some View {
        VStack(alignment: .leading, spacing: 2) {
            Button(action: close) {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold))
                    Text("All chats").font(.system(size: 13.5, weight: .semibold))
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10).frame(height: 32).contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(.secondary)
            .keyboardShortcut("[", modifiers: .command)
            .help("Back to all chats (Esc)")
            .padding(.bottom, 8)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    if handoff != nil {
                        ForEach(store.handoffs) { h in
                            railRow(title: h.title, sub: CLLabels.handoff[h.status] ?? h.status, on: h.id == handoff?.id,
                                    lit: h.active || ["proposed", "question"].contains(h.status), working: h.active) { select(.handoff(h.id)) }
                        }
                    } else {
                        ForEach(store.folderChoices, id: \.key) { f in
                            folderHeader(f.key, f.name, f.count)
                            if !closedFolders.contains(f.key) {
                                ForEach(store.threads.filter { store.folderKey($0) == f.key }) { t in threadRows(t) }
                            }
                        }
                    }
                }
            }
            .scrollIndicators(.never)
        }
        .padding(.horizontal, 10).padding(.top, 48).padding(.bottom, 10)
        .frame(maxHeight: .infinity, alignment: .top)
        .modifier(CLGlass())
    }

    /// A folder in the sidebar: click to fold; drop a chat on one of your folders to move it there.
    private func folderHeader(_ key: String, _ name: String, _ count: Int) -> some View {
        let closed = closedFolders.contains(key), custom = key.hasPrefix("custom:")
        return Button {
            withAnimation(.snappy) { if closed { closedFolders.remove(key) } else { closedFolders.insert(key) } }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                    .rotationEffect(.degrees(closed ? 0 : 90))
                Text(name).font(.system(size: 11.5, weight: .semibold))
                Text("\(count)").font(.system(size: 11)).opacity(0.6)
                Spacer(minLength: 0)
            }
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .dropDestination(for: String.self) { items, _ in
            guard custom, let k = items.first else { return false }
            store.folderOp(["op": "move", "key": k, "folder": String(key.dropFirst(7))])
            return true
        }
        .accessibilityLabel("\(name) folder, \(count) chats")
    }

    /// A chat in the sidebar, and under it (when opened with its arrow) the forks it has, nested by parent.
    @ViewBuilder private func threadRows(_ t: CLThread) -> some View {
        let forksOpen = openForks.contains(t.id)
        HStack(spacing: 0) {
            railRow(title: t.title, sub: t.stateWord + (t.parts.count > 1 ? " · \(t.parts.count - 1) fork\(t.parts.count == 2 ? "" : "s")" : ""),
                    on: t.id == thread?.id && (part == nil || part == t.parts.first?.id || t.parts.count == 1),
                    lit: t.working || t.yourTurn, working: t.working) { part = nil; select(.thread(t.id)) }
            if t.parts.count > 1 {
                Button { withAnimation(.snappy) { if forksOpen { openForks.remove(t.id) } else { openForks.insert(t.id) } } } label: {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                        .rotationEffect(.degrees(forksOpen ? 90 : 0))
                        .frame(width: 22, height: 30).contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(.tertiary)
                .help(forksOpen ? "Hide forks" : "Show forks")
            }
        }
        .draggable(t.id)
        if forksOpen {
            ForEach(Array(forkRows(t).dropFirst().enumerated()), id: \.element.0.id) { _, row in
                let (p, d) = row
                railRow(title: (p.title.map { CLThread.base($0) == $0 ? $0 : String($0.dropFirst(CLThread.base($0).count)).trimmingCharacters(in: .whitespaces) } ?? "Fork")
                            .replacingOccurrences(of: "(", with: "").replacingOccurrences(of: ")", with: "").capitalized,
                        sub: CLLabels.session[p.status] ?? p.status,
                        on: t.id == thread?.id && part == p.id,
                        lit: ["working", "waiting", "needs_you"].contains(p.status), working: p.status == "working") {
                    select(.thread(t.id)); part = p.id
                }
                .padding(.leading, CGFloat(d) * 14)
                .overlay(alignment: .leading) {
                    Rectangle().fill(Color.white.opacity(0.12)).frame(width: 1).padding(.leading, CGFloat(d) * 14 - 6).padding(.vertical, 4)
                }
            }
        }
    }

    private func railRow(title: String, sub: String, on: Bool, lit: Bool, working: Bool = false, _ go: @escaping () -> Void) -> some View {
        Button(action: go) {
            HStack(spacing: 10) {
                Circle().fill(lit ? (on ? Color.black : Color.white) : Color.clear)
                    .overlay(Circle().strokeBorder((on ? Color.black : Color.white).opacity(0.4), lineWidth: lit ? 0 : 1))
                    .frame(width: 7, height: 7)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(sub).font(.system(size: 11.5)).opacity(0.6)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(on ? Color.black : (lit ? Color.white : Color.white.opacity(0.55)))
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(on ? Color.white : Color.clear))
            .overlay { if working && !on { CLCardEdge(status: "working", radius: 11) } }
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: Claude Code thread

    @ViewBuilder private func threadPane(_ t: CLThread) -> some View {
        let s = t.parts.first { $0.id == sid } ?? t.head
        let chat = store.chats[s.id]
        let reply = store.replies[s.id] ?? chat?.reply
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(t.title).font(.system(size: 20, weight: .bold)).lineLimit(2)
                Text(["Claude Code", t.stateWord, s.project == "No folder" ? nil : s.project, stackPlural(s.prompts ?? 0, "message")]
                        .compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 12.5)).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Open in Claude") { store.openClaude(s.id) }.buttonStyle(PillButtonStyle())
            Menu {
                Button("Add a follow-up to-do") { store.followUp(s) }
                Divider()
                Button("Remove from list…") { forget(s) }
            } label: { Image(systemName: "ellipsis").frame(width: 28, height: 32) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }
        reviewsSent(t).padding(.top, 10)
        if let c = chat { catchUp(s, c).padding(.top, 14) }
        Divider().padding(.top, 14)
        messages(chat?.messages ?? [], loading: chat == nil, activity: s.status == "working" ? (chat?.activity ?? "Working") : nil,
                 pins: Set((chat?.pins ?? []).map(\.key)), sid: s.id, base: s.cwd)
            .environment(\.clBase, s.cwd)
        composer(s, chat: chat, reply: reply)
    }

    // MARK: forks as a tree, and the reviews this chat asked Antigravity for

    /// A thread's chats as a tree: the original first, each fork under the chat it came from (read from its file).
    private func forkRows(_ t: CLThread) -> [(CLSession, Int)] {
        let ids = Set(t.parts.map(\.id))
        let roots = t.parts.filter { $0.fork_of.map { !ids.contains($0) } ?? true }
        var rows: [(CLSession, Int)] = []
        func walk(_ p: CLSession, _ d: Int) {
            rows.append((p, d))
            for c in t.parts.filter({ $0.fork_of == p.id }).sorted(by: { ($0.started ?? 0) < ($1.started ?? 0) }) { walk(c, d + 1) }
        }
        for r in roots.sorted(by: { ($0.started ?? 0) < ($1.started ?? 0) }) { walk(r, 0) }
        return rows
    }

    /// Hand-offs this chat sent (Claude asking Antigravity to review): open them from here.
    @ViewBuilder private func reviewsSent(_ t: CLThread) -> some View {
        let ids = Set(t.parts.map(\.id))
        let sent = store.handoffs.filter { $0.from_session.map(ids.contains) ?? false }
        if !sent.isEmpty {
            HStack(spacing: 6) {
                ForEach(sent) { h in
                    Button { select(.handoff(h.id)) } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.triangle.branch").font(.system(size: 10))
                            Text("Antigravity: \(h.title)").lineLimit(1)
                            Text(CLLabels.handoff[h.status] ?? h.status).opacity(0.55)
                        }
                        .font(.system(size: 12, weight: .medium)).padding(.horizontal, 11).frame(height: 26)
                        .background(Capsule().fill(Color.white.opacity(0.07)))
                        .overlay { if h.active { CLCardEdge(status: "working", radius: 13) } }
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .help("Open Antigravity's review")
                }
            }
        }
    }

    // MARK: catch-up card

    @ViewBuilder private func catchUp(_ s: CLSession, _ c: CLChat) -> some View {
        let sum = c.summary
        let pins = c.pins ?? []
        let line = sum?.text?.components(separatedBy: "\n").first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            ?? c.first_ask.map { "Asked: \($0)" } ?? "What this chat is about"
        VStack(alignment: .leading, spacing: 10) {
            Button { withAnimation(.snappy) { catchUpOpen.toggle() } } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "text.alignleft").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                    Text("Catch up").font(.system(size: 13, weight: .semibold))
                    if !pins.isEmpty { Text("\(pins.count) pinned").font(.system(size: 12)).foregroundStyle(.tertiary) }
                    Text(CLPlain.text(line)).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: 6)
                    Image(systemName: catchUpOpen ? "chevron.up" : "chevron.down").font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if catchUpOpen {
                VStack(alignment: .leading, spacing: 12) {
                    if let txt = sum?.text, !txt.isEmpty {
                        row("Summary") { Text(txt).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) }
                    }
                    if let a = c.first_ask, !a.isEmpty { row("Asked") { Text(CLPlain.text(a)).font(.system(size: 13)).lineLimit(4) } }
                    if let w = s.said, !w.isEmpty { row("Where it stands") { Text(w).font(.system(size: 13)).lineLimit(4) } }
                    if let ch = c.changed, !ch.isEmpty {
                        row("Changed") {
                            let paths = c.changed_paths ?? []
                            CLFlow(spacing: 6) {
                                ForEach(Array(ch.enumerated()), id: \.offset) { i, name in
                                    Button {
                                        let urls = paths.map { URL(fileURLWithPath: $0) }
                                        if !urls.isEmpty { QuickLook.shared.show(urls, at: i) }
                                    } label: {
                                        Text(name).font(.system(size: 12, design: .monospaced))
                                            .padding(.horizontal, 10).frame(height: 24)
                                            .background(Capsule().fill(Color.white.opacity(0.07)))
                                    }
                                    .buttonStyle(.plain).foregroundStyle(.secondary)
                                    .help(i < paths.count ? "Preview \(paths[i])" : name)
                                    .contextMenu { if i < paths.count { CLFileMenu(url: URL(fileURLWithPath: paths[i])) } }
                                }
                            }
                        }
                    }
                    if !pins.isEmpty {
                        row("Pinned") {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(pins) { p in
                                    Button { jumpTo = p.key } label: {
                                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                                            Image(systemName: "pin.fill").font(.system(size: 10))
                                            Text(CLPlain.text(p.text)).font(.system(size: 13)).lineLimit(2).multilineTextAlignment(.leading)
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .help("Jump to this message")
                                }
                            }
                        }
                    }
                    HStack(spacing: 8) {
                        if sum?.state == "pending" {
                            ProgressView().controlSize(.small)
                            Text("Summarizing…").font(.system(size: 12.5)).foregroundStyle(.secondary)
                        } else {
                            Button(sum?.text == nil ? "Summarize" : (sum?.stale == true ? "Update summary" : "Summarize again")) { store.summarize(s.id) }
                                .buttonStyle(PillButtonStyle())
                                .disabled(c.can_reply == false)
                                .help("Claude Code writes 3–5 lines about this chat. Uses a little of your usage.")
                            if let e = sum?.error, sum?.state == "error" { Text(e).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1) }
                        }
                    }
                }
                .transition(.opacity)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.04)))
    }

    private func row<C: View>(_ label: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.tertiary)
            content()
        }
    }

    // MARK: messages

    private func messages(_ ms: [CLChatMessage], loading: Bool, activity: String?, pins: Set<String> = [], sid: String? = nil,
                          base: String? = nil) -> some View {
        // Each Claude turn: the last message is the answer; the notes before it ("Builds. Installing…") are steps.
        var stepsOf: [Int: [Int]] = [:], isStep = Set<Int>()
        var k = 0
        while k < ms.count {
            if ms[k].who == "claude" {
                var j = k
                while j + 1 < ms.count && ms[j + 1].who == "claude" { j += 1 }
                // only short progress notes fold away; a real answer written mid-turn stays visible
                let notes = (k..<j).filter { ms[$0].text.count < 280 && !ms[$0].text.contains("\n\n") }
                if !notes.isEmpty { stepsOf[j] = notes; isStep.formUnion(notes) }
                k = j + 1
            } else { k += 1 }
        }
        let firstNew: Int? = seenBefore.flatMap { seen in ms.firstIndex { ($0.time ?? 0) > seen + 0.5 } }
            .map { i in isStep.contains(i) ? (stepsOf.first { $0.value.contains(i) }?.key ?? i) : i }
        let list = LazyVStack(alignment: .leading, spacing: 20) {
            ForEach(Array(ms.enumerated()), id: \.element.id) { i, m in
              if !isStep.contains(i) {
                if let d = m.time, i == 0 || !Calendar.current.isDate(Date(timeIntervalSince1970: d), inSameDayAs: Date(timeIntervalSince1970: ms[i - 1].time ?? 0)) {
                    Text(SMTime.day(Date(timeIntervalSince1970: d))).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity).padding(.top, 6)
                }
                if i == firstNew && i > 0 {
                    HStack(spacing: 10) {
                        Rectangle().fill(Color.white.opacity(0.25)).frame(height: 1)
                        Text("New since you were here").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary).fixedSize()
                        Rectangle().fill(Color.white.opacity(0.25)).frame(height: 1)
                    }
                    .padding(.vertical, 4)
                }
                if let steps = stepsOf[i] { stepsRow(steps.map { ms[$0] }, turn: m.id) }
                CLBubble(mine: m.who == "you", text: m.text, images: m.images ?? 0, time: m.time,
                         imagePaths: m.image_paths ?? [], via: m.via, pinned: pins.contains(m.key ?? "-"),
                         canPin: sid != nil && m.key != nil, base: base,
                         onPin: { if let sid { store.pin(sid, m, remove: pins.contains(m.key ?? "-")) } },
                         onQuote: { quote($0) })
                    .equatable()
                    .id(m.id)
              }
            }
            if let a = activity { CLTyping(text: a) }
            Color.clear.frame(height: 1).id("end")
        }
        .padding(.vertical, 14).padding(.trailing, 4)
        return Group {
            if loading {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if live {
                ScrollViewReader { proxy in
                    ScrollView { list }
                        .defaultScrollAnchor(.bottom)                   // opens at the latest message, no scrolling
                        .onScrollGeometryChange(for: Bool.self) { g in
                            g.contentOffset.y + g.containerSize.height >= g.contentSize.height - 80
                        } action: { _, near in nearBottom = near; if near { unseenBelow = false } }
                        .onAppear {                                      // the lazy list can start blank at the bottom: go there explicitly
                            DispatchQueue.main.async { proxy.scrollTo("end", anchor: .bottom) }
                        }
                        .onChange(of: sid) { _, _ in DispatchQueue.main.async { proxy.scrollTo("end", anchor: .bottom) } }
                        .onChange(of: ms.last?.id) { _, _ in           // something new arrived while you're here
                            if nearBottom { withAnimation(.snappy) { proxy.scrollTo("end", anchor: .bottom) } } else { unseenBelow = true }
                        }
                        .onChange(of: jumpTo) { _, k in
                            guard let k else { return }
                            withAnimation(.snappy) { proxy.scrollTo(k, anchor: .center) }
                            jumpTo = nil
                        }
                        .overlay(alignment: .bottom) {
                            if unseenBelow {
                                Button { withAnimation(.snappy) { proxy.scrollTo("end", anchor: .bottom) }; unseenBelow = false } label: {
                                    Label("New messages", systemImage: "arrow.down").font(.system(size: 12.5, weight: .semibold))
                                        .padding(.horizontal, 14).frame(height: 30)
                                        .foregroundStyle(.black).background(Capsule().fill(Color.white))
                                }
                                .buttonStyle(.plain).padding(.bottom, 8)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                            }
                        }
                }
            } else { list.frame(maxHeight: .infinity, alignment: .bottom).clipped() }
        }
    }

    /// The notes Claude wrote while working on one answer: folded to one quiet line, open on click.
    @ViewBuilder private func stepsRow(_ steps: [CLChatMessage], turn: String) -> some View {
        let open = openSteps.contains(turn)
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.snappy) { if open { openSteps.remove(turn) } else { openSteps.insert(turn) } }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 10, weight: .semibold))
                    Text(steps.count == 1 ? "1 step" : "\(steps.count) steps").font(.system(size: 12.5, weight: .medium))
                    if !open, let last = steps.last {
                        Text(CLPlain.text(last.text)).font(.system(size: 12.5)).lineLimit(1).foregroundStyle(.tertiary)
                    }
                }
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(steps) { st in
                        CLMarkdown(text: st.text, size: 13, reading: false).foregroundStyle(.secondary)
                    }
                }
                .padding(.leading, 16)
                .overlay(alignment: .leading) { Rectangle().fill(Color.white.opacity(0.12)).frame(width: 1) }
                .transition(.opacity)
            }
        }
        .frame(maxWidth: 680, alignment: .leading)
        .padding(.horizontal, 2)
    }

    // MARK: composer

    @ViewBuilder private func composer(_ s: CLSession, chat: CLChat?, reply: CLReply?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let step = chat?.next_step, s.status != "working", reply == nil,
               !(step.ask ?? "").isEmpty || !(step.recap ?? "").isEmpty {
                nextStep(step)
            }
            if let c = chat, c.can_reply == false {
                HStack(spacing: 10) {
                    Image(systemName: "key").foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(c.reply_hint ?? "Sign in to Claude Code once to reply from Stack.").font(.system(size: 13, weight: .medium))
                        Text("Copy the command, run it in Terminal and sign in. Stack never sees your password.")
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let p = c.claude_path {
                        Button("Copy command") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString("\"\(p)\" auth login", forType: .string)
                            store.banner.show("Copied. Paste it in Terminal.")
                        }
                        .buttonStyle(PillButtonStyle())
                    }
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.05)))
            }
            if let r = reply {
                HStack(spacing: 8) {
                    if r.state == "sending" { ProgressView().controlSize(.small) } else {
                        Image(systemName: r.state == "error" ? "exclamationmark.circle" : "clock").font(.system(size: 12))
                    }
                    Text(r.state == "queued" ? "Sends when Claude finishes: \(r.message)" : r.state == "sending" ? "Sending: \(r.message)" : (r.error ?? "Couldn't send."))
                        .font(.system(size: 12.5)).lineLimit(2)
                    Spacer()
                    if r.state != "sending" {
                        Button(r.state == "error" ? "Dismiss" : "Cancel") { store.cancelReply(s.id) }.buttonStyle(.plain)
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                }
                .foregroundStyle(.secondary).padding(.horizontal, 4)
            }
            attachmentsRow
            HStack(alignment: .bottom, spacing: 10) {
                attachButton
                TextField(s.status == "working" ? "Claude gets this when it finishes its turn…"
                          : ["waiting", "needs_you", "idle"].contains(s.status) ? "Message Claude…"
                          : "Message Claude…", text: $draft, axis: .vertical)
                    .textFieldStyle(.plain).font(.system(size: 13.5)).lineLimit(1...6)
                    .focused($typing)
                    .onSubmit(send)
                    .onPasteCommand(of: [.image, .fileURL]) { providers in takeAttachments(providers) }
                    .padding(.vertical, 12)
                if !["working", "waiting", "needs_you", "idle"].contains(s.status) {     // only a background reply needs this
                Menu {
                    Picker("Permissions", selection: $mode) {
                        Text("Plan — reads and plans, changes nothing").tag("plan")
                        Text("Edits OK — may edit files").tag("acceptEdits")
                        Text("Ask first — anything that needs approval is skipped").tag("default")
                    }
                    .pickerStyle(.inline)
                } label: {
                    Text(["plan": "Plan", "acceptEdits": "Edits OK", "default": "Ask first"][mode] ?? "Plan")
                        .font(.system(size: 12, weight: .semibold)).padding(.horizontal, 10).frame(height: 24)
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.25)))
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .padding(.bottom, 10)
                .help("What Claude may do with this message. Nobody is there to approve, so it's decided now.")
                }
                Button(action: send) {
                    Image(systemName: ["waiting", "needs_you", "idle"].contains(s.status) ? "arrow.up.right" : "arrow.up")
                        .font(.system(size: 13, weight: .bold)).foregroundStyle(.black)
                        .frame(width: 30, height: 30).background(Circle().fill(Color.white.opacity(canSend(chat, reply) ? 1 : 0.3)))
                }
                .buttonStyle(.plain)
                .help(["waiting", "needs_you", "idle"].contains(s.status) ? "Sends it in the Claude app, in this same chat (Stack opens the chat and types it for you)" : "Send")
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!canSend(chat, reply))
                .padding(.bottom, 7)
                .accessibilityLabel("Send")
            }
            .padding(.leading, 8).padding(.trailing, 7)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color(white: 0.09)))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.white.opacity(typing ? 0.25 : 0.1)))
            .onDrop(of: [.image, .fileURL], isTargeted: nil) { providers in takeAttachments(providers); return true }
        }
        .padding(.top, 6)
    }

    /// Puts a quote at the top of your reply ("> …" lines, like quoting in a chat app) and moves you to the box.
    private func quote(_ t: String) {
        var lines = CLPlainLines.of(t)
        if lines.count > 12 { lines = Array(lines.prefix(12)) + ["…"] }
        let q = lines.map { "> " + $0 }.joined(separator: "\n")
        let rest = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        draft = q + "\n\n" + rest
        typing = true
    }

    // MARK: attachments (both kinds of chat)

    @ViewBuilder private var attachmentsRow: some View {
        if !attachments.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(attachments, id: \.self) { u in
                        ZStack(alignment: .topTrailing) {
                            Group {
                                if let img = NSImage(contentsOf: u) { Image(nsImage: img).resizable().scaledToFill() }
                                else { Image(nsImage: NSWorkspace.shared.icon(forFile: u.path)).resizable().scaledToFit().padding(10) }
                            }
                            .frame(width: 64, height: 64)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.15)))
                            .onTapGesture { QuickLook.shared.show(u) }
                            Button { attachments.removeAll { $0 == u } } label: {
                                Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(.black)
                                    .frame(width: 18, height: 18).background(Circle().fill(Color.white))
                            }
                            .buttonStyle(.plain).offset(x: 5, y: -5)
                            .accessibilityLabel("Remove \(u.lastPathComponent)")
                        }
                    }
                }
                .padding(.top, 6).padding(.horizontal, 4)
            }
        }
    }

    private var attachButton: some View {
    Button(action: pickFiles) {
        Image(systemName: "plus").font(.system(size: 13, weight: .semibold)).frame(width: 26, height: 26)
            .background(Circle().fill(Color.white.opacity(0.08)))
    }
    .buttonStyle(.plain).foregroundStyle(.secondary).padding(.bottom, 9)
    .help("Attach images or files (or paste / drop them here)")
    .accessibilityLabel("Attach files")
    }

    /// Your text plus the attached files' paths (Claude Code and Antigravity open them themselves).
    private func outgoing() -> String {
        var text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let files = Attachments.keep(attachments)
        if !files.isEmpty { text += (text.isEmpty ? "" : "\n\n") + files.map { "[Attached: \($0.path)]" }.joined(separator: "\n") }
        return text
    }

    private func canSend(_ chat: CLChat?, _ reply: CLReply?) -> Bool {
        (!draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty) && chat?.can_reply != false
            && reply?.state != "sending" && !store.busy
    }

    private func send() {
        guard let id = sid, canSend(store.chats[id], store.replies[id] ?? store.chats[id]?.reply) else { return }
        let text = outgoing()
        Task { if await store.reply(id, text, mode: mode) { draft = ""; attachments = [] } }
    }

    /// Sends one of Claude's suggested answers (the next-step buttons) as your reply.
    private func sendChoice(_ label: String) {
        draft = label
        send()
    }

    private func pickFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.image, .pdf, .item]
        if panel.runModal() == .OK { attachments += panel.urls.filter { !attachments.contains($0) } }
    }

    private func takeAttachments(_ providers: [NSItemProvider]) {
        for p in providers {
            if p.hasItemConformingToTypeIdentifier("public.file-url") {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    if let url { DispatchQueue.main.async { if !attachments.contains(url) { attachments.append(url) } } }
                }
            } else if p.canLoadObject(ofClass: NSImage.self) {
                _ = p.loadObject(ofClass: NSImage.self) { obj, _ in
                    guard let img = obj as? NSImage, let url = Attachments.save(img) else { return }
                    DispatchQueue.main.async { attachments.append(url) }
                }
            }
        }
    }

    /// The question and buttons Claude left at the end of its turn, as in the Claude app.
    private func nextStep(_ step: CLNextStep) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let r = step.recap, !r.isEmpty {
                Text(r).font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let a = step.ask, !a.isEmpty {
                Text(a).font(.system(size: 13.5, weight: .semibold))
            }
            if let acts = step.actions, !acts.isEmpty {
                HStack(spacing: 8) {
                    ForEach(Array(acts.enumerated()), id: \.offset) { i, label in
                        Button(label) { sendChoice(label) }.buttonStyle(PillButtonStyle(prominent: i == 0))
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.white.opacity(0.08)))
    }

    // MARK: Antigravity hand-off

    @ViewBuilder private func handoffPane(_ h: CLHandoff) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(h.title).font(.system(size: 20, weight: .bold)).lineLimit(2)
                Text((["Antigravity", CLLabels.handoff[h.status] ?? h.status, h.mode.map { "mode \($0)" }, h.model] as [String?]).compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 12.5)).foregroundStyle(.secondary)
                if let fs = h.files, !fs.isEmpty {
                    Text(fs.joined(separator: "  ")).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(.tertiary)
                        .lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer()
            if let from = h.from_session, let t = store.threads.first(where: { $0.parts.contains { $0.id == from } }) {
                Button { select(.thread(t.id)) } label: { Label("From \(t.title)", systemImage: "arrow.uturn.backward").lineLimit(1) }
                    .buttonStyle(PillButtonStyle())
                    .help("Open the Claude chat that asked for this")
            }
            if h.conv != nil {
                Button("Open chat") { Task { await store.handoffCall(["id": h.id, "op": "open"]) } }.buttonStyle(PillButtonStyle())
            }
        }
        Divider().padding(.top, 14)
        let first = CLChatMessage(who: "you", text: h.what ?? "", images: 0, time: nil)
        let rest = (h.messages ?? []).dropFirst().compactMap { m -> CLChatMessage? in
            guard let t = m.text, !t.isEmpty, t != "accepted" else { return nil }
            return CLChatMessage(who: m.who == h.to ? "claude" : "you", text: t, images: 0, time: nil)
        }
        messages([first] + rest, loading: false, activity: h.active ? "\(h.to) is working" : nil,
                 base: h.files?.first.map { ($0 as NSString).deletingLastPathComponent })
        switch h.status {
        case "proposed":
            HStack(spacing: 8) {
                PillToggle(selection: $agyMode, options: [("plan", "Plan"), ("accept-edits", "Accept edits"), ("auto", "Auto")])
                Spacer()
                Button("Not now") { Task { await store.handoffCall(["id": h.id, "op": "decline"]) } }.buttonStyle(PillButtonStyle())
                Button("Accept") { Task { await store.handoffCall(["id": h.id, "op": "accept", "mode": agyMode]) } }
                    .buttonStyle(PillButtonStyle(prominent: true))
            }
            .disabled(store.busy).padding(.top, 6)
            .onAppear { agyMode = h.mode ?? "plan" }
        case "question", "done":
            attachmentsRow
            HStack(alignment: .bottom, spacing: 10) {
                attachButton
                TextField("Reply to \(h.to)…", text: $draft, axis: .vertical)
                    .textFieldStyle(.plain).font(.system(size: 13.5)).lineLimit(1...6).padding(.vertical, 12)
                    .focused($typing)
                    .onSubmit { sendHandoff(h) }
                    .onPasteCommand(of: [.image, .fileURL]) { providers in takeAttachments(providers) }
                Button { sendHandoff(h) } label: {
                    Image(systemName: "arrow.up").font(.system(size: 13, weight: .bold)).foregroundStyle(.black)
                        .frame(width: 30, height: 30).background(Circle().fill(Color.white))
                }
                .buttonStyle(.plain).keyboardShortcut(.return, modifiers: .command).padding(.bottom, 7)
                .disabled((draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && attachments.isEmpty) || store.busy)
            }
            .padding(.leading, 8).padding(.trailing, 7)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color(white: 0.09)))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.white.opacity(typing ? 0.25 : 0.1)))
            .onDrop(of: [.image, .fileURL], isTargeted: nil) { providers in takeAttachments(providers); return true }
            .padding(.top, 6)
        case "declined":
            Text("Declined.").font(.system(size: 13)).foregroundStyle(.secondary).padding(.top, 6)
        default:
            Text("\(h.to) is on it. Its reply shows here.").font(.system(size: 13)).foregroundStyle(.secondary).padding(.top, 6)
        }
    }

    private func sendHandoff(_ h: CLHandoff) {
        let m = outgoing()
        guard !m.isEmpty else { return }
        Task { if await store.handoffCall(["id": h.id, "op": "continue", "message": m]) { draft = ""; attachments = [] } }
    }
}

// MARK: - Pieces

struct CLTabs: View {
    @Binding var tab: CLTab
    var code: Int; var agents: Int; var agentsAlert: Bool
    var body: some View {
        HStack(spacing: 6) {
            item(.code, "Claude Code", code, alert: false)
            item(.agents, "Antigravity", agents, alert: agentsAlert)
        }
    }
    private func item(_ t: CLTab, _ label: String, _ n: Int, alert: Bool) -> some View {
        let on = tab == t
        return Button { tab = t } label: {
            HStack(spacing: 6) {
                Text(label)
                if n > 0 { Text("\(n)").opacity(0.5) }
                if alert && !on { Circle().fill(Color.white).frame(width: 6, height: 6) }
            }
            .font(.system(size: 13, weight: .semibold)).padding(.horizontal, 16).frame(height: 32)
            .foregroundStyle(on ? Color.black : Color.white)
            .background(Capsule().fill(on ? Color.white : Color.white.opacity(0.1)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct CLSectionTitle: View {
    var title: String; var count: Int
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(.system(size: 17, weight: .semibold))
            Text("\(count)").font(.system(size: 15)).foregroundStyle(.tertiary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

struct CLEmpty: View {
    var title: String; var text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 15, weight: .semibold))
            Text(text).font(.system(size: 13)).foregroundStyle(.secondary)
        }
        .padding(.vertical, 8)
    }
}

/// A big card; with `deck` > 1 it sits on a small stack (its forks), and its edge shows what it's doing.
struct CLCard<Content: View>: View {
    var deck: Int
    var status: String
    @ViewBuilder var content: Content
    var body: some View {
        ZStack(alignment: .top) {
            if deck > 1 {
                RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color(white: 0.06)).padding(.horizontal, 22).offset(y: 12)
                RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color(white: 0.045)).padding(.horizontal, 11).offset(y: 6)
            }
            content
                .padding(20)
                .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color(white: 0.03)))
                .overlay(CLCardEdge(status: status, radius: 22))
        }
        .padding(.bottom, deck > 1 ? 12 : 0)
    }
}

struct CLBubble: View, Equatable {
    var mine: Bool; var text: String; var images: Int; var time: Double?
    var imagePaths: [String] = []; var via: String? = nil
    var pinned = false; var canPin = false
    var base: String? = nil
    var onPin: () -> Void = {}
    var onQuote: (String) -> Void = { _ in }
    static func == (a: CLBubble, b: CLBubble) -> Bool {
        a.mine == b.mine && a.text == b.text && a.images == b.images && a.time == b.time && a.pinned == b.pinned
            && a.canPin == b.canPin && a.base == b.base && a.imagePaths == b.imagePaths && a.via == b.via
    }
    @State private var hover = false

    /// Files you attached from Stack ("[Attached: /path]" lines), shown as thumbnails instead of text.
    private var attached: [String] {
        text.components(separatedBy: "\n").compactMap { l in
            guard l.hasPrefix("[Attached: "), l.hasSuffix("]") else { return nil }
            return String(l.dropFirst(11).dropLast())
        }
    }

    /// Your message as runs of quoted lines ("> …") and what you wrote, in order (you can quote several times).
    private var segments: [(quote: Bool, text: String)] {
        var out: [(Bool, String)] = [], cur: [String] = [], curQuote = false
        func flush() {
            let t = cur.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { out.append((curQuote, t)) }
            cur = []
        }
        for l in text.components(separatedBy: "\n") where !(l.hasPrefix("[Attached: ") && l.hasSuffix("]")) {
            let q = l.hasPrefix(">")
            if q != curQuote && !l.trimmingCharacters(in: .whitespaces).isEmpty { flush(); curQuote = q }
            cur.append(q ? String(l.dropFirst()).trimmingCharacters(in: .whitespaces) : l)
        }
        flush()
        return out.map { (quote: $0.0, text: $0.1) }
    }

    var body: some View {
        let files = mine ? [] : CLMarkdown.files(in: text, base: base)
        HStack(alignment: .center, spacing: 6) {
            if mine { Spacer(minLength: 80); actions }
            VStack(alignment: mine ? .trailing : .leading, spacing: 4) {
                VStack(alignment: .leading, spacing: 8) {
                    let pics = imagePaths + (mine ? attached : [])
                    if !pics.isEmpty {
                        CLFlow(spacing: 6) {
                            ForEach(pics, id: \.self) { p in CLThumb(path: p, all: pics) }
                        }
                    } else if images > 0 {
                        Label(images == 1 ? "Image" : "\(images) images", systemImage: "photo")
                            .font(.system(size: 12, weight: .medium)).opacity(0.7)
                    }
                    if !text.isEmpty {
                        if mine {
                            ForEach(Array(segments.enumerated()), id: \.offset) { _, seg in
                                if seg.quote {
                                    Text(seg.text).font(.system(size: 12.5)).lineSpacing(2).lineLimit(8)
                                        .foregroundStyle(Color.black.opacity(0.55))
                                        .padding(.leading, 10)
                                        .overlay(alignment: .leading) { Rectangle().fill(Color.black.opacity(0.25)).frame(width: 2) }
                                } else {
                                    Text(seg.text).font(.system(size: 14)).lineSpacing(3).textSelection(.enabled)
                                }
                            }
                        } else {
                            CLMarkdown(text: text, size: 14.5, reading: true, base: base)      // Claude: open text, no bubble
                        }
                    }
                    if !files.isEmpty {
                        CLFlow(spacing: 6) { ForEach(files, id: \.self) { CLFileChip(url: $0, all: files) } }
                            .padding(.top, 2)
                    }
                }
                .foregroundStyle(mine ? Color.black : Color.white.opacity(0.92))
                .padding(.horizontal, mine ? 14 : 2).padding(.vertical, mine ? 10 : 4)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(mine ? Color.white : Color.clear))
                .overlay(alignment: mine ? .topLeading : .topTrailing) {
                    if pinned { Image(systemName: "pin.fill").font(.system(size: 9)).foregroundStyle(mine ? Color.black : Color.white)
                        .padding(6).opacity(0.6) }
                }
                if let t = time {
                    Text(SMTime.clock(Date(timeIntervalSince1970: t)) + (via == "stack" ? " · sent from Stack" : ""))
                        .font(.system(size: 11)).foregroundStyle(.tertiary).padding(.horizontal, 6)
                }
            }
            .frame(maxWidth: mine ? 560 : 680, alignment: mine ? .trailing : .leading)
            if !mine { actions; Spacer(minLength: 40) }
        }
        .onHover { hover = $0 }
        .contextMenu {
            Button("Quote in Reply") { quoteSelectionOrAll() }
            if canPin { Button(pinned ? "Unpin" : "Pin") { onPin() } }
            Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string) }
            if !files.isEmpty {
                Divider()
                ForEach(files, id: \.self) { u in Menu(u.lastPathComponent) { CLFileMenu(url: u) } }
            }
        }
    }

    /// Quotes what you selected in this message; with nothing selected, the whole message.
    private func quoteSelectionOrAll() {
        let pb = NSPasteboard.general
        let before = pb.changeCount, saved = pb.string(forType: .string)
        NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil)      // copies the selection, if any
        var picked = text
        if pb.changeCount != before, let sel = pb.string(forType: .string), !sel.isEmpty, text.contains(sel) || sel.count < text.count {
            picked = sel
        }
        if pb.changeCount != before, let s = saved { pb.clearContents(); pb.setString(s, forType: .string) }   // your clipboard, as it was
        onQuote(picked)
    }

    @ViewBuilder private var actions: some View {
        VStack(spacing: 6) {
            Button { onQuote(text) } label: {
                Image(systemName: "arrowshape.turn.up.left").font(.system(size: 11.5)).frame(width: 26, height: 26)
                    .background(Circle().fill(Color.white.opacity(0.08)))
            }
            .buttonStyle(.plain).foregroundStyle(.secondary)
            .help("Reply to this (quotes it in the reply box)")
            .accessibilityLabel("Reply to this message")
            if canPin {
                Button(action: onPin) {
                    Image(systemName: pinned ? "pin.slash" : "pin").font(.system(size: 12)).frame(width: 26, height: 26)
                        .background(Circle().fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .help(pinned ? "Unpin" : "Pin to the catch-up card")
                .accessibilityLabel(pinned ? "Unpin message" : "Pin message")
            }
        }
        .opacity(hover ? 1 : 0)
    }
}

/// Files you attach to a reply. Files already on your Mac go by their own path; pasted images and
/// temporary files are saved in Stack's folder (pruned after 30 days) so the path Claude gets keeps working.
enum Attachments {
    static let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/downloads-sorter/attachments")
    static func save(_ img: NSImage) -> URL? {
        guard let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return nil }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("pasted-\(Int(Date().timeIntervalSince1970 * 1000)).png")
        return (try? png.write(to: url)) != nil ? url : nil
    }
    static func keep(_ urls: [URL]) -> [URL] {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return urls.map { u in
            // a file that already lives on your Mac is sent by its own path (no copy, no extra storage);
            // only temporary ones (screenshots in the clipboard, temp folders) are kept in Stack's folder
            let temp = u.path.hasPrefix("/private/var/") || u.path.hasPrefix("/var/folders/") || u.path.contains("/TemporaryItems/")
            if u.path.hasPrefix(dir.path) || !temp { return u }
            let dest = dir.appendingPathComponent("\(Int(Date().timeIntervalSince1970))-\(u.lastPathComponent)")
            return (try? FileManager.default.copyItem(at: u, to: dest)) != nil ? dest : u
        }
    }
}

/// Small thumbnails, made once per image by ImageIO (never decoding the full picture) and kept in memory.
@MainActor
enum Thumbs {
    private static let cache: NSCache<NSString, NSImage> = { let c = NSCache<NSString, NSImage>(); c.countLimit = 120; return c }()
    static func image(_ path: String, max: Int) -> NSImage? {
        let key = "\(max)|\(path)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                                    kCGImageSourceThumbnailMaxPixelSize: max * 2,
                                                                    kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary)
        else { return nil }
        let img = NSImage(cgImage: cg, size: .zero)
        cache.setObject(img, forKey: key)
        return img
    }
}

/// A pasted image in a message: a thumbnail; click for Quick Look (arrows go through the message's images).
struct CLThumb: View {
    let path: String
    var all: [String] = []
    var body: some View {
        Button { QuickLook.shared.show(all.map { URL(fileURLWithPath: $0) }, at: all.firstIndex(of: path) ?? 0) } label: {
            Group {
                if let img = Thumbs.image(path, max: 320) {
                    Image(nsImage: img).resizable().scaledToFill()
                } else { Color.white.opacity(0.08) }
            }
            .frame(width: 160, height: 104)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.12)))
        }
        .buttonStyle(.plain)
        .contextMenu { CLFileMenu(url: URL(fileURLWithPath: path)) }
        .accessibilityLabel("Image")
    }
}

/// "Claude is doing something": three dots and what it's doing. Still (no animation loop).
struct CLTyping: View {
    var text: String
    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 4) { ForEach(0..<3) { i in Circle().fill(Color.white.opacity(i == 0 ? 0.9 : 0.4)).frame(width: 6, height: 6) } }
                .padding(.horizontal, 14).frame(height: 32).background(Capsule().fill(Color(white: 0.11)))
            Text(text).font(.system(size: 12)).foregroundStyle(.tertiary).lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The same glass the main sidebar uses, so the chat list reads as the sidebar while a chat is open.
struct CLGlass: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.glassEffect(.regular, in: .rect(cornerRadius: 18))
        } else {
            content.background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }
}

struct CLSmallPill: ButtonStyle {
    var on: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 12, weight: .semibold)).padding(.horizontal, 12).frame(height: 26)
            .foregroundStyle(on ? Color.black : Color.white)
            .background(Capsule().fill(on ? Color.white : Color.white.opacity(0.08)))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Capsule())
    }
}

/// Wraps its children onto new lines (the Earlier pills).
struct CLFlow: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? 600
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > w { x = 0; y += row + spacing; row = 0 }
            x += s.width + spacing; row = max(row, s.height)
        }
        return CGSize(width: w, height: y + row)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX && x + s.width > bounds.maxX { x = bounds.minX; y += row + spacing; row = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing; row = max(row, s.height)
        }
    }
}

/// A quote's lines: Markdown marks dropped, blank lines removed.
enum CLPlainLines {
    static func of(_ md: String) -> [String] {
        md.components(separatedBy: "\n")
            .map { $0.replacingOccurrences(of: #"[`*_#]"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("|---") }
    }
}

/// Markdown to one line of plain text (card previews).
enum CLPlain {
    static func text(_ md: String) -> String {
        var t = md.replacingOccurrences(of: #"```[\s\S]*?```"#, with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: #"[`*_#>]"#, with: "", options: .regularExpression)
        return t.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }
}

struct CLCardEdge: View {
    let status: String
    var radius: CGFloat = 20
    @ObservedObject private var vis = WindowVisibility.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let moving = !reduceMotion && vis.visible
        ZStack {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(Color.white.opacity(status == "needs_you" && !moving ? 0.6 : 0.08), lineWidth: status == "needs_you" ? 1.5 : 1)
            if moving && status == "working" { CLRunningEdge(radius: radius - 0.75) }
            if moving && status == "needs_you" { CLRunningEdge(breathe: true, radius: radius - 0.75) }
        }
        .allowsHitTesting(false)
    }
}

/// A short light running round a rounded rectangle. Core Animation moves it in the window server,
/// so the app itself does no work per frame (SwiftUI's repeatForever redraws the view 60 times a second).
struct CLRunningEdge: NSViewRepresentable {
    var breathe = false                                  // false: a light runs round; true: the whole edge glows and dims
    var radius: CGFloat = 19.25
    func makeNSView(context: Context) -> EdgeView { EdgeView(radius: radius, breathe: breathe) }
    func updateNSView(_ v: EdgeView, context: Context) {}

    final class EdgeView: NSView {
        private let shape = CAShapeLayer()
        private let radius: CGFloat
        private let breathe: Bool
        init(radius: CGFloat, breathe: Bool) {
            self.radius = radius
            self.breathe = breathe
            super.init(frame: .zero)
            wantsLayer = true
            shape.fillColor = nil
            shape.strokeColor = NSColor.white.withAlphaComponent(0.85).cgColor
            shape.lineWidth = 1.5
            shape.lineCap = .round
            layer?.addSublayer(shape)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func layout() {
            super.layout()
            let r = bounds.insetBy(dx: 0.75, dy: 0.75)
            guard r.width > 0, r.height > 0 else { return }
            shape.frame = bounds
            shape.path = CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
            if breathe {
                shape.strokeColor = NSColor.white.cgColor
                shape.removeAnimation(forKey: "glow")
                let g = CABasicAnimation(keyPath: "opacity")
                g.fromValue = 0.3; g.toValue = 0.8
                g.duration = 1.2; g.autoreverses = true; g.repeatCount = .infinity
                g.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                shape.add(g, forKey: "glow")
                return
            }
            let len = 2 * (r.width + r.height)          // close enough for the dash; the light just loops
            shape.lineDashPattern = [NSNumber(value: Double(len * 0.14)), NSNumber(value: Double(len * 0.86))]
            shape.removeAnimation(forKey: "run")
            let a = CABasicAnimation(keyPath: "lineDashPhase")
            a.fromValue = 0; a.toValue = -len
            a.duration = 2.4; a.repeatCount = .infinity
            shape.add(a, forKey: "run")
        }
    }
}

/// Session state as a dot: filled while it works or waits on you, hollow when quiet.
struct CLStatusDot: View {
    let status: String
    var body: some View {
        let filled = ["needs_you", "working", "waiting"].contains(status)
        Circle()
            .fill(filled ? Color.white : Color.clear)
            .overlay(Circle().strokeBorder(Color.white.opacity(status == "ended" ? 0.25 : 0.55), lineWidth: filled ? 0 : 1.2))
            .frame(width: 8, height: 8)
            .frame(width: 16, height: 16)
            .accessibilityLabel(CLLabels.session[status] ?? status)
    }
}

struct CLStatusChip: View {
    let text: String
    var strong: Bool
    var body: some View {
        Text(text).font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 8).frame(height: 20)
            .foregroundStyle(strong ? Color.black : Color.white.opacity(0.8))
            .background(Capsule().fill(strong ? Color.white : Color.clear))
            .overlay(Capsule().strokeBorder(Color.white.opacity(strong ? 0 : 0.3)))
    }
}
