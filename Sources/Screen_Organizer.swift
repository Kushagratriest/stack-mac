import SwiftUI

// MARK: - Data (api "groups" and "inbox", sorter_app.py act_groups / build_inbox)

struct OrgAlt: Codable, Hashable { var dest_id: String; var dest_title: String?; var score: Double? }
struct OrgGroup: Codable, Identifiable, Hashable {
    var id: String; var label: String; var files: [String]; var keywords: [String]?
    var dest_id: String?; var dest_title: String?; var confidence: String?; var reason: String?; var alternatives: [OrgAlt]?
}
struct OrgFileMeta: Codable, Hashable { var id: String; var name: String; var when: String? }
struct OrgFolder: Codable, Identifiable, Hashable { var id: String; var title: String; var group: String; var path: String?; var count: Int? }
struct OrgGroups: Codable {
    var groups: [OrgGroup]; var unsure: [String]; var cleanup: OrgGroup?
    var files: [String: OrgFileMeta]; var folders: [OrgFolder]; var pending_text: Int?
}
struct OrgSuggestion: Codable, Hashable { var dest_id: String; var title: String; var score: Double?; var confidence: String; var reason: String }
struct OrgFile: Codable, Identifiable, Hashable { var id: String; var name: String; var mtime: Double; var when: String; var size_h: String; var suggestions: [OrgSuggestion] }
struct OrgViewInfo: Codable, Hashable { var id: String?; var title: String; var inbox: Bool; var path: String? }
struct OrgInbox: Codable { var view: OrgViewInfo; var files: [OrgFile]; var folders: [OrgFolder]; var inbox_count: Int; var pending_text: Int? }

/// Folders in the order the engine lists them, grouped (College, Projects, OffPay, Documents, Downloads).
func orgFolderGroups(_ folders: [OrgFolder]) -> [(String, [OrgFolder])] {
    var order: [String] = [], by: [String: [OrgFolder]] = [:]
    for f in folders { if by[f.group] == nil { order.append(f.group) }; by[f.group, default: []].append(f) }
    return order.map { ($0, by[$0] ?? []) }
}

/// A "Move to" menu: every destination, under its group's heading.
struct OrgFolderMenu: View {
    let folders: [OrgFolder]
    var except: String? = nil
    var pick: (OrgFolder) -> Void
    var body: some View {
        ForEach(orgFolderGroups(folders.filter { $0.id != except }), id: \.0) { g, items in
            Section(g) { ForEach(items) { f in Button(f.title) { pick(f) } } }
        }
    }
}

/// A Menu that looks like a pill button (for "Move to…" next to other pills).
struct OrgMenuPill<Items: View>: View {
    let title: String
    @ViewBuilder var items: Items
    var body: some View {
        Menu { items } label: {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                .padding(.horizontal, 16).frame(height: 32)
                .background(Capsule().fill(Color.white.opacity(0.1)))
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
    }
}

// MARK: - Organizer

/// Organizer: the Inbox's documents grouped by what they're about, each group with the folder it belongs in
/// (the page's loadGroups/renderGroups), and Folders: every destination with its files, drag files between them
/// (the page's board: loadBoard/renderOrg). Every move can be undone.
struct OrganizerScreen: View {
    @ObservedObject private var visibility = WindowVisibility.shared      // poll only while you can see it
    static let isReady = true

    enum Mode: Hashable { case groups, folders }

    @State private var mode: Mode
    @State private var data: OrgGroups?
    @State private var error: String?
    @State private var open: Set<String> = []
    @State private var excluded: [String: Set<String>] = [:]
    @State private var showUnsure = false
    @State private var busy = false
    @State private var notice: SorterNotice?
    @State private var confirm: SorterTrashConfirm?
    @State private var newFolder: OrgNewFolderDraft?
    @State private var foldersSubtitle = ""
    @State private var reloadTick = 0

    init(preview: OrgGroups? = nil, mode: Mode = .groups, open: Set<String> = [], showUnsure: Bool = false) {
        _data = State(initialValue: preview); _mode = State(initialValue: mode)
        _open = State(initialValue: open); _showUnsure = State(initialValue: showUnsure)
    }

    var body: some View {
        Group {
            if mode == .groups {
                SorterPage(title: "Organizer", subtitle: subtitle, maxWidth: 1040) {
                    headerButtons
                } content: {
                    groupsContent
                } bottom: {
                    SorterBottomBar(notice: $notice, showSelection: false) { EmptyView() }
                }
                .task(id: "\(reloadTick)|\(visibility.visible)") {
                    guard visibility.visible else { return }
                    while !Task.isCancelled && visibility.visible {
                        await load()
                        try? await Task.sleep(for: .seconds((data?.pending_text ?? 0) > 0 ? 8 : 10))
                    }
                }
            } else {
                OrganizerFoldersView(notice: $notice, subtitle: $foldersSubtitle, reloadTick: reloadTick) { headerButtons }
            }
        }
        .sorterTrashConfirm($confirm)
        .sheet(item: $newFolder) { d in
            OrgNewFolderSheet(draft: d, folders: data?.folders ?? []) { r in
                newFolder = nil
                if let r { report(r) }
                Task { await load() }
            }
        }
    }

    private var headerButtons: some View {
        HStack(spacing: 8) {
            PillToggle(selection: $mode, options: [(.groups, "Groups"), (.folders, "Folders")])
            Button("Refresh") { reloadTick += 1 }.buttonStyle(PillButtonStyle()).help("Look again")
                .keyboardShortcut("r", modifiers: .command)
        }
    }

    private var subtitle: String {
        if mode == .folders { return foldersSubtitle }
        guard let d = data else { return error == nil ? "Reading your Inbox…" : "" }
        let total = d.files.count
        guard total > 0 else { return "Inbox is empty" }
        var s = "\(Sorter.plural(total, "file")) in your Inbox · \(Sorter.plural(d.groups.count, "group"))"
        if !d.unsure.isEmpty { s += " · \(d.unsure.count) not sure" }
        if let p = d.pending_text, p > 0 { s += " · reading \(p) more…" }
        return s
    }

    // MARK: groups

    private func keep(_ g: OrgGroup) -> [String] { g.files.filter { !(excluded[g.id]?.contains($0) ?? false) } }
    private func file(_ id: String) -> OrgFileMeta { data?.files[id] ?? OrgFileMeta(id: id, name: "?", when: nil) }

    @ViewBuilder private var groupsContent: some View {
        if let d = data {
            if d.files.isEmpty {
                SorterEmpty(title: "Inbox zero", text: "Everything has a home. New downloads that need a decision land here.")
            } else {
                let confident = d.groups.filter { $0.dest_id != nil }
                if confident.count > 1 {
                    let n = confident.reduce(0) { $0 + keep($1).count }
                    SMCard {
                        HStack(spacing: 14) {
                            Text("\(Text(Sorter.plural(n, "file")).fontWeight(.semibold)) can go straight to where they belong.")
                                .font(.system(size: 14))
                            Spacer()
                            Button("Sort \(confident.count) groups") { sortAll(confident) }
                                .buttonStyle(PillButtonStyle(prominent: true)).disabled(busy || n == 0)
                        }
                    }
                }
                if !d.groups.isEmpty {
                    SMCard {
                        VStack(spacing: 0) {
                            ForEach(Array(d.groups.enumerated()), id: \.element.id) { i, g in
                                if i > 0 { Divider() }
                                groupRow(g, cleanup: false)
                            }
                        }
                    }
                }
                unsure(d)
                if let c = d.cleanup {
                    SorterSection("Clean up")
                    SMCard { groupRow(c, cleanup: true) }
                }
            }
        } else if let e = error {
            SorterError(text: e) { reloadTick += 1 }
        } else {
            SorterLoading(text: "Grouping your files…")
        }
    }

    @ViewBuilder private func unsure(_ d: OrgGroups) -> some View {
        if !d.unsure.isEmpty {
            if !showUnsure {
                Button { showUnsure = true } label: {
                    HStack(spacing: 6) {
                        Text("\(Sorter.plural(d.unsure.count, "file")) stay in Downloads › PDF. Stack wasn't sure where they go.")
                            .foregroundStyle(.secondary)
                        Text("Show").fontWeight(.semibold)
                    }
                    .font(.system(size: 13)).contentShape(Rectangle())
                }
                .buttonStyle(.plain).padding(.horizontal, 4)
            } else {
                SorterSection(title: "Staying in Downloads") {
                    Button("Hide") { showUnsure = false }.buttonStyle(PillButtonStyle())
                }
                SMCard {
                    VStack(spacing: 0) {
                        ForEach(Array(d.unsure.enumerated()), id: \.element) { i, id in
                            if i > 0 { Divider() }
                            fileRow(id, group: nil)
                        }
                    }
                }
            }
        }
    }

    private func groupRow(_ g: OrgGroup, cleanup: Bool) -> some View {
        let ids = keep(g), n = ids.count, isOpen = open.contains(g.id)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                thumbStack(g.files)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(g.label).font(.system(size: 14.5, weight: .semibold)).lineLimit(1)
                        Text(Sorter.plural(g.files.count, "file")).font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    Text(g.reason ?? (g.keywords ?? []).joined(separator: ", ")).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 10)
                if cleanup {
                    Button("Move \(n) to Trash…") { askTrash(ids) }.buttonStyle(PillButtonStyle()).disabled(n == 0 || busy)
                } else if let dest = g.dest_id {
                    Button("Move \(n) → \(g.dest_title ?? "folder")") { move(ids, to: dest) }
                        .buttonStyle(PillButtonStyle()).disabled(n == 0 || busy).lineLimit(1)
                } else {
                    Button("New folder…") { newFolder = OrgNewFolderDraft(files: ids, name: g.label) }
                        .buttonStyle(PillButtonStyle()).disabled(n == 0).help("Make a new folder for these files")
                }
                SorterRowMore(label: "More for \(g.label)") { groupMenu(g, cleanup: cleanup) }
                Image(systemName: isOpen ? "chevron.up" : "chevron.down").font(.system(size: 11)).foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 10)
            .contentShape(Rectangle())
            .onTapGesture { toggleOpen(g.id) }
            .contextMenu { groupMenu(g, cleanup: cleanup) }
            .accessibilityAction(named: isOpen ? "Hide files" : "Show files") { toggleOpen(g.id) }
            if isOpen {
                VStack(spacing: 0) { ForEach(g.files, id: \.self) { id in fileRow(id, group: g) } }
                    .padding(.leading, 68).padding(.bottom, 8)
            }
        }
    }

    @ViewBuilder private func groupMenu(_ g: OrgGroup, cleanup: Bool) -> some View {
        let ids = keep(g)
        if cleanup {
            Button("Move \(ids.count) to Trash…") { askTrash(ids) }.disabled(ids.isEmpty)
        } else if let dest = g.dest_id {
            Button("Move \(ids.count) to \(g.dest_title ?? "folder")") { move(ids, to: dest) }.disabled(ids.isEmpty)
        }
        ForEach(g.alternatives ?? [], id: \.dest_id) { a in
            Button("Move \(ids.count) to \(a.dest_title ?? "folder")") { move(ids, to: a.dest_id) }.disabled(ids.isEmpty)
        }
        Menu(g.dest_id != nil || cleanup ? "Other folder" : "Choose folder") {
            OrgFolderMenu(folders: data?.folders ?? []) { f in move(ids, to: f.id) }
        }
        .disabled(ids.isEmpty)
        if !cleanup { Button("New folder…") { newFolder = OrgNewFolderDraft(files: ids, name: g.label) }.disabled(ids.isEmpty) }
        Divider()
        Button(open.contains(g.id) ? "Hide files" : "Show files") { toggleOpen(g.id) }
    }

    /// One file under a group (tick = include it in the group's move) or in "Staying in Downloads".
    private func fileRow(_ id: String, group g: OrgGroup?) -> some View {
        let f = file(id)
        let off = g.map { excluded[$0.id]?.contains(id) ?? false } ?? false
        return HStack(spacing: 10) {
            if let g {
                SorterCheck(mark: off ? .off : .on, label: off ? "Include \(f.name)" : "Leave out \(f.name)") { toggleExclude(g.id, id) }
            }
            SorterThumb(id: id, name: f.name, size: g == nil ? 34 : 28)
            Text(Sorter.midTrunc(f.name, 80)).font(.system(size: 13)).lineLimit(1).help(f.name)
                .foregroundStyle(off ? Color.secondary : Color.primary)
            Spacer(minLength: 8)
            Text(f.when ?? "").font(.system(size: 12)).foregroundStyle(.secondary)
            Button { quickLook(id) } label: { Image(systemName: "eye").frame(width: 24, height: 24).contentShape(Rectangle()) }
                .buttonStyle(.plain).foregroundStyle(.secondary).help("Quick Look").accessibilityLabel("Quick Look \(f.name)")
            SorterRowMore(label: g == nil ? "Move \(f.name) to…" : "More for \(f.name)") { fileMenu(id, group: g) }
        }
        .padding(.vertical, g == nil ? 8 : 4)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { openFile(id) }
        .contextMenu { fileMenu(id, group: g) }
    }

    @ViewBuilder private func fileMenu(_ id: String, group g: OrgGroup?) -> some View {
        Menu(g == nil ? "Move to" : "Move this file to") { OrgFolderMenu(folders: data?.folders ?? []) { d in move([id], to: d.id) } }
        Button("Quick Look") { quickLook(id) }
        Button("Open") { openFile(id) }
        if let g {
            Divider()
            Button(excluded[g.id]?.contains(id) ?? false ? "Include in this group" : "Leave out of this group") { toggleExclude(g.id, id) }
        }
    }

    private func thumbStack(_ ids: [String]) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(ids.prefix(3).enumerated().reversed()), id: \.element) { i, id in
                SorterThumb(id: id, name: file(id).name, size: 36)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.black))
                    .offset(x: CGFloat(i) * 7, y: CGFloat(i) * 3)
            }
        }
        .frame(width: 54, height: 44, alignment: .topLeading)
        .accessibilityHidden(true)
    }

    private func toggleOpen(_ id: String) { if open.contains(id) { open.remove(id) } else { open.insert(id) } }
    private func toggleExclude(_ gid: String, _ fid: String) {
        var s = excluded[gid] ?? []
        if s.contains(fid) { s.remove(fid) } else { s.insert(fid) }
        excluded[gid] = s
    }

    // MARK: actions

    private func load() async {
        do {
            let raw = try await StackAPI.shared.call("groups", [:])
            if raw["groups"] == nil {
                if data == nil { error = raw["message"] as? String ?? "Couldn't read your Inbox." }
                return
            }
            data = try JSONDecoder().decode(OrgGroups.self, from: JSONSerialization.data(withJSONObject: raw)); error = nil
        } catch {
            if data == nil { self.error = "Couldn't read your Inbox (\(error.localizedDescription))." }
        }
    }

    /// The page's toastAction: the engine's message, with Undo when files moved.
    private func report(_ r: SorterResult) {
        if r.moved > 0 {
            let n = r.moved
            notice = SorterNotice(text: r.message, undoLabel: "Undo") {
                Task { let u = await Sorter.act("undo_last", ["count": n]); notice = SorterNotice(text: u.message); await load() }
            }
        } else {
            notice = SorterNotice(text: r.message)
        }
    }

    private func move(_ ids: [String], to dest: String) {
        guard !ids.isEmpty else { return }
        busy = true
        Task {
            let r = await Sorter.move("inbox_move", ["files": ids, "dest": dest]) { await load() }
            await load(); busy = false; report(r)
        }
    }

    private func sortAll(_ confident: [OrgGroup]) {
        let moves: [[String: Any]] = confident.compactMap { g in
            let ids = keep(g); guard let d = g.dest_id, !ids.isEmpty else { return nil }
            return ["dest": d, "files": ids]
        }
        busy = true
        Task {
            let r = await Sorter.move("inbox_move_many", ["moves": moves]) { await load() }
            await load(); busy = false; report(r)
        }
    }

    private func askTrash(_ ids: [String]) {
        confirm = SorterTrashConfirm(title: "Move \(Sorter.plural(ids.count, "file")) to the Trash?",
                                     message: "You can put them back from the Trash until you empty it.") {
            Task {
                let r = await Sorter.act("groups_trash", ["files": ids])
                notice = SorterNotice(text: r.message); await load()
            }
        }
    }

    private func quickLook(_ id: String) { Task { await Sorter.open("inbox_quicklook", ["id": id]) } }
    private func openFile(_ id: String) { Task { await Sorter.open("inbox_open", ["id": id]) } }
}

// MARK: - New folder (a group with no home): name it, pick where it goes

struct OrgNewFolderDraft: Identifiable {
    let id = UUID()
    var files: [String]
    var name: String
}

struct OrgNewFolderSheet: View {
    let draft: OrgNewFolderDraft
    let folders: [OrgFolder]
    var done: (SorterResult?) -> Void
    @State private var name: String
    @State private var parent = ""
    @State private var error: String?
    @State private var working = false
    @FocusState private var focused: Bool

    init(draft: OrgNewFolderDraft, folders: [OrgFolder], done: @escaping (SorterResult?) -> Void) {
        self.draft = draft; self.folders = folders; self.done = done
        _name = State(initialValue: draft.name)
    }

    private var parents: [OrgFolder] {
        [OrgFolder(id: "", title: "Documents", group: "Home")] + folders.filter { $0.group != "Downloads" }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("New folder for \(Sorter.plural(draft.files.count, "file"))").font(.system(size: 16, weight: .semibold))
            VStack(alignment: .leading, spacing: 6) {
                Text("Name").font(.system(size: 12)).foregroundStyle(.secondary)
                TextField("Folder name", text: $name).textFieldStyle(.plain).focused($focused)
                    .onSubmit(create)
                    .padding(.horizontal, 12).frame(height: 34)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.06)))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.white.opacity(0.12)))
            }
            HStack(spacing: 8) {
                Text("Inside").font(.system(size: 12)).foregroundStyle(.secondary)
                OrgMenuPill(title: parents.first { $0.id == parent }?.title ?? "Documents") {
                    ForEach(orgFolderGroups(parents), id: \.0) { g, items in
                        Section(g) { ForEach(items) { f in Button(f.title) { parent = f.id } } }
                    }
                }
            }
            if let error { Text(error).font(.system(size: 12.5)).foregroundStyle(.secondary) }
            HStack {
                Spacer()
                Button("Cancel") { done(nil) }.buttonStyle(PillButtonStyle()).keyboardShortcut(.cancelAction)
                Button("Create and move", action: create).buttonStyle(PillButtonStyle(prominent: true)).keyboardShortcut(.defaultAction)
                    .disabled(working || name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(22).frame(width: 400)
        .onAppear { focused = true }
    }

    private func create() {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { error = "Give the folder a name."; focused = true; return }
        working = true
        Task {
            let r = await Sorter.act("groups_newfolder", ["files": draft.files, "name": n, "parent": parent.isEmpty ? NSNull() : parent])
            working = false
            if r.moved > 0 { done(r) } else { error = r.message.isEmpty ? "Nothing was moved." : r.message }
        }
    }
}
