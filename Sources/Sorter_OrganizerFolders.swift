import SwiftUI

/// Organizer › Folders: every destination on the left (with its file count), the current folder's files on the right.
/// Click / ⌘-click / ⇧-click to select, ↑↓ to move, Return accepts the suggestion, Space is Quick Look, ⌘A, Escape;
/// drag files onto a folder to move them there. Same as the page's board (renderOrg, api "inbox", "inbox_move",
/// "inbox_move_many", "inbox_open", "inbox_quicklook", "inbox_open_folder", "undo_last").
struct OrganizerFoldersView<Header: View>: View {
    @ObservedObject private var visibility = WindowVisibility.shared      // poll only while you can see it
    @Binding var notice: SorterNotice?
    @Binding var subtitle: String
    var reloadTick: Int
    @ViewBuilder var header: Header

    enum SortBy: String, CaseIterable { case date = "Newest first", name = "Name", kind = "Kind" }

    @State private var data: OrgInbox?
    @State private var error: String?
    @State private var view: String?
    @State private var sel: Set<String> = []
    @State private var anchor: String?
    @State private var query = ""
    @State private var sort: SortBy = .date
    @State private var collapsed: Set<String> = []
    @State private var dropOn: String?
    @FocusState private var listFocused: Bool
    @Environment(\.sorterFlat) private var flat

    init(notice: Binding<SorterNotice?>, subtitle: Binding<String>, reloadTick: Int, preview: OrgInbox? = nil,
         selected: Set<String> = [], @ViewBuilder header: () -> Header) {
        _notice = notice; _subtitle = subtitle; self.reloadTick = reloadTick; self.header = header()
        _data = State(initialValue: preview); _sel = State(initialValue: selected)
    }

    private var visible: [OrgFile] {
        guard let d = data else { return [] }
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        var list = d.files.filter { q.isEmpty || $0.name.lowercased().contains(q) || ($0.suggestions.first?.title ?? "").lowercased().contains(q) }
        switch sort {
        case .name: list.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .kind: list.sort { (Sorter.ext($0.name), $0.name) < (Sorter.ext($1.name), $1.name) }
        case .date: list.sort { $0.mtime > $1.mtime }
        }
        return list
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Organizer").font(.system(size: 26, weight: .bold)).accessibilityAddTraits(.isHeader)
                    if !subtitle.isEmpty { Text(subtitle).font(.system(size: 13)).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 12)
                header
            }
            if let d = data {
                HStack(alignment: .top, spacing: 20) {
                    sidebar(d).frame(width: 240)
                    main(d)
                }
            } else if let e = error {
                SorterError(text: e) { Task { await load() } }
                Spacer()
            } else {
                SorterLoading(); Spacer()
            }
        }
        .padding(.horizontal, 28).padding(.top, 56).padding(.bottom, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            SorterBottomBar(notice: $notice, showSelection: sel.count > 1) { selectionBar }
        }
        .task(id: "\(view ?? "")|\(reloadTick)|\(visibility.visible)") {
            guard visibility.visible else { return }
            while !Task.isCancelled && visibility.visible {
                await load()
                try? await Task.sleep(for: .seconds((data?.pending_text ?? 0) > 0 ? 8 : 10))
            }
        }
    }

    // MARK: destinations

    private func sidebar(_ d: OrgInbox) -> some View {
        scroller {
            VStack(alignment: .leading, spacing: 2) {
                destRow(id: nil, title: "Inbox", symbol: "tray", count: d.inbox_count, current: d.view.inbox, help: "Documents the rules could only sort by type")
                ForEach(orgFolderGroups(d.folders), id: \.0) { g, items in
                    Button { if collapsed.contains(g) { collapsed.remove(g) } else { collapsed.insert(g) } } label: {
                        HStack {
                            Text(g).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
                            Spacer()
                            Image(systemName: collapsed.contains(g) ? "chevron.right" : "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 10).padding(.top, 12).padding(.bottom, 4).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(g), \(collapsed.contains(g) ? "collapsed" : "expanded")")
                    if !collapsed.contains(g) {
                        ForEach(items) { f in
                            destRow(id: f.id, title: f.title, symbol: "folder", count: f.count ?? 0, current: d.view.id == f.id, help: f.path ?? f.title)
                        }
                    }
                }
            }
            .padding(8)
        }
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(white: 0.03)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.white.opacity(0.08)))
    }

    private func destRow(id: String?, title: String, symbol: String, count: Int, current: Bool, help: String) -> some View {
        let key = id ?? "__inbox__"
        let over = dropOn == key
        return Button { go(id) } label: {
            HStack(spacing: 9) {
                Image(systemName: symbol).font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 16)
                Text(title).font(.system(size: 13, weight: current ? .semibold : .regular)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                Text("\(count)").font(.system(size: 11.5)).foregroundStyle(.secondary).monospacedDigit()
            }
            .padding(.horizontal, 10).frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.white.opacity(over ? 0.2 : current ? 0.1 : 0)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(over ? 0.6 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityAddTraits(current ? .isSelected : [])
        .dropDestination(for: String.self) { items, _ in
            let ids = items.flatMap { Self.ids(from: $0) }
            guard !ids.isEmpty else { return false }
            move(ids, to: key); return true
        } isTargeted: { t in
            if t { dropOn = key } else if dropOn == key { dropOn = nil }
        }
        .contextMenu {
            Button("Show files") { go(id) }
            if !sel.isEmpty && !(current) { Button("Move \(Sorter.plural(sel.count, "selected file")) here") { move(Array(sel), to: key) } }
        }
    }

    // MARK: files

    private func main(_ d: OrgInbox) -> some View {
        let list = visible
        let confident = d.files.filter { $0.suggestions.first?.confidence == "high" }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                if !d.view.inbox {
                    Button { go(nil) } label: { Label("Inbox", systemImage: "chevron.left") }.buttonStyle(PillButtonStyle())
                }
                Text(d.view.title).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 8)
                searchField.frame(maxWidth: 220)
                OrgMenuPill(title: sort.rawValue) {
                    ForEach(SortBy.allCases, id: \.self) { s in
                        Button { sort = s } label: { if s == sort { Label(s.rawValue, systemImage: "checkmark") } else { Text(s.rawValue) } }
                    }
                }
                if d.view.inbox && !confident.isEmpty {
                    Button("Accept \(confident.count) confident") { accept(confident.map(\.id)) }
                        .buttonStyle(PillButtonStyle()).help("Move every file whose suggestion Stack is sure about")
                }
                if !d.view.inbox {
                    Button("Open in Finder") { Task { await Sorter.open("inbox_open_folder", ["view": view ?? ""]) } }.buttonStyle(PillButtonStyle())
                }
            }
            ScrollViewReader { proxy in
                scroller {
                    VStack(spacing: 0) {
                        if list.isEmpty {
                            emptyList(d)
                        } else {
                            ForEach(Array(list.enumerated()), id: \.element.id) { i, f in
                                if i > 0 { Divider().opacity(sel.contains(f.id) ? 0 : 1) }
                                row(f, in: d).id(f.id)
                            }
                        }
                    }
                    .padding(8)
                }
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(white: 0.03)))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.white.opacity(listFocused ? 0.16 : 0.08)))
                .focusable()
                .focused($listFocused)
                .focusEffectDisabled()
                .onKeyPress(keys: [.upArrow, .downArrow]) { k in
                    step(k.key == .downArrow ? 1 : -1, extend: k.modifiers.contains(.shift), proxy: proxy); return .handled
                }
                .onKeyPress(.return) { guard !sel.isEmpty else { return .ignored }; accept(Array(sel)); return .handled }
                .onKeyPress(.space) {
                    guard let id = anchor ?? sel.first else { return .ignored }
                    Task { await Sorter.open("inbox_quicklook", ["id": id]) }; return .handled
                }
                .onKeyPress(.escape) { guard !sel.isEmpty else { return .ignored }; sel = []; return .handled }
                .onKeyPress(characters: ["a"]) { k in
                    guard k.modifiers.contains(.command) else { return .ignored }
                    sel = Set(list.map(\.id)); return .handled
                }
            }
        }
    }

    @ViewBuilder private func scroller<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        if flat { c().frame(maxWidth: .infinity, alignment: .topLeading) } else { ScrollView { c() } }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search", text: $query).textFieldStyle(.plain).onExitCommand { query = "" }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 12).frame(height: 32)
        .background(Capsule().fill(Color.white.opacity(0.06)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.08)))
    }

    @ViewBuilder private func emptyList(_ d: OrgInbox) -> some View {
        VStack(spacing: 6) {
            if !d.files.isEmpty {
                Text("No files match “\(query)”.").foregroundStyle(.secondary)
            } else {
                Text(d.view.inbox ? "Inbox zero" : "This folder is empty").font(.system(size: 15, weight: .semibold))
                Text(d.view.inbox ? "Everything has a home. New downloads that need a decision land here." : "Drag files here from the Inbox.")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 13)).frame(maxWidth: .infinity).padding(.vertical, 50)
    }

    private func row(_ f: OrgFile, in d: OrgInbox) -> some View {
        let on = sel.contains(f.id), s = f.suggestions.first
        var meta = [f.when, f.size_h]
        if on, let s { meta.append(s.reason) }
        return HStack(spacing: 12) {
            SorterThumb(id: f.id, name: f.name, size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(Sorter.midTrunc(f.name)).font(.system(size: 13.5, weight: .medium)).lineLimit(1).help(f.name)
                Text(meta.joined(separator: " · ")).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            if let s, s.confidence != "low" {
                Button { accept([f.id]) } label: {
                    HStack(spacing: 5) { Image(systemName: "arrow.right").font(.system(size: 10, weight: .semibold)); Text(s.title).lineLimit(1) }
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 10).frame(height: 26)
                        .background(Capsule().fill(Color.white.opacity(s.confidence == "high" ? 0.14 : 0.06)))
                        .overlay(Capsule().strokeBorder(Color.white.opacity(s.confidence == "high" ? 0.3 : 0.1)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("\(s.reason). Click or press Return to move.")
                .accessibilityLabel("Move to \(s.title)")
            }
            SorterRowMore(label: "Move \(f.name) to…") { fileMenu(f, in: d) }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(on ? 0.09 : 0)))
        .contentShape(Rectangle())
        .onTapGesture { click(f.id) }
        .simultaneousGesture(TapGesture(count: 2).onEnded { Task { await Sorter.open("inbox_open", ["id": f.id]) } })
        .contextMenu { fileMenu(f, in: d) }
        .draggable(Self.payload(on ? Array(sel) : [f.id])) {
            Text(on && sel.count > 1 ? Sorter.plural(sel.count, "file") : f.name)
                .font(.system(size: 12.5, weight: .medium)).padding(.horizontal, 12).frame(height: 28)
                .background(Capsule().fill(Color(white: 0.16)))
        }
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder private func fileMenu(_ f: OrgFile, in d: OrgInbox) -> some View {
        let ids = sel.contains(f.id) ? Array(sel) : [f.id]
        if let s = f.suggestions.first { Button("Move to \(s.title)") { accept(ids) } }
        if !d.view.inbox { Button("Back to Inbox") { move(ids, to: "__inbox__") } }
        Menu(ids.count > 1 ? "Move \(ids.count) files to" : "Move to") {
            OrgFolderMenu(folders: d.folders, except: d.view.id) { dest in move(ids, to: dest.id) }
        }
        Divider()
        Button("Quick Look") { Task { await Sorter.open("inbox_quicklook", ["id": f.id]) } }
        Button("Open") { Task { await Sorter.open("inbox_open", ["id": f.id]) } }
    }

    @ViewBuilder private var selectionBar: some View {
        let ids = Array(sel)
        let withSugg = (data?.files ?? []).filter { sel.contains($0.id) && !$0.suggestions.isEmpty }.count
        Text("\(sel.count) selected").font(.system(size: 13, weight: .semibold))
        Text("· drag onto a folder").font(.system(size: 13)).foregroundStyle(.secondary).padding(.trailing, 6)
        Button("Clear") { sel = [] }.buttonStyle(PillButtonStyle())
        if withSugg > 0 {
            Button("Accept \(Sorter.plural(withSugg, "suggestion"))") { accept(ids) }.buttonStyle(PillButtonStyle())
        }
        OrgMenuPill(title: "Move to…") {
            if data?.view.inbox == false { Button("Back to Inbox") { move(ids, to: "__inbox__") }; Divider() }
            OrgFolderMenu(folders: data?.folders ?? [], except: data?.view.id) { dest in move(ids, to: dest.id) }
        }
    }

    // MARK: selection

    private func click(_ id: String) {
        let flags = NSEvent.modifierFlags
        let list = visible.map(\.id)
        if flags.contains(.shift), let a = anchor, let i = list.firstIndex(of: a), let j = list.firstIndex(of: id) {
            sel = Set(list[min(i, j)...max(i, j)])
        } else if flags.contains(.command) {
            if sel.contains(id) { sel.remove(id) } else { sel.insert(id) }
            anchor = id
        } else {
            sel = [id]; anchor = id
        }
        listFocused = true
    }

    private func step(_ d: Int, extend: Bool, proxy: ScrollViewProxy) {
        let list = visible.map(\.id)
        guard !list.isEmpty else { return }
        let cur = anchor.flatMap { list.firstIndex(of: $0) } ?? -1
        let next = list[max(0, min(list.count - 1, cur + d))]
        if extend { sel.insert(next) } else { sel = [next] }
        anchor = next
        proxy.scrollTo(next)
    }

    // MARK: engine

    static func payload(_ ids: [String]) -> String { "stack-files:" + ids.joined(separator: ",") }
    static func ids(from s: String) -> [String] {
        guard s.hasPrefix("stack-files:") else { return [] }
        return s.dropFirst("stack-files:".count).split(separator: ",").map(String.init)
    }

    private func go(_ id: String?) {
        view = id; sel = []; anchor = nil; query = ""
        Task { await load() }
    }

    private func load() async {
        do {
            var body: [String: Any] = [:]
            if let view { body["view"] = view }
            let raw = try await StackAPI.shared.call("inbox", body)
            guard raw["files"] != nil else {
                if data == nil { error = raw["message"] as? String ?? "Couldn't read your folders." }
                return
            }
            let d = try JSONDecoder().decode(OrgInbox.self, from: JSONSerialization.data(withJSONObject: raw))
            data = d; error = nil
            sel.formIntersection(d.files.map(\.id))
            let confident = d.files.filter { $0.suggestions.first?.confidence == "high" }.count
            var s = d.files.isEmpty ? "" : Sorter.plural(d.files.count, "file")
            if d.view.inbox && confident > 0 { s += " · \(confident) with a confident suggestion" }
            if let p = d.pending_text, p > 0 { s += " · reading \(p) more…" }
            subtitle = s
        } catch {
            if data == nil { self.error = "Couldn't read your folders (\(error.localizedDescription))." }
        }
    }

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
        Task {
            let r = await Sorter.move("inbox_move", ["files": ids, "dest": dest]) { await load() }
            sel = []; await load(); report(r)
        }
    }

    /// Each file to its first suggestion, in one go (the page's acceptSuggestions).
    private func accept(_ ids: [String]) {
        var byDest: [String: [String]] = [:], order: [String] = []
        for id in ids {
            guard let s = data?.files.first(where: { $0.id == id })?.suggestions.first else { continue }
            if byDest[s.dest_id] == nil { order.append(s.dest_id) }
            byDest[s.dest_id, default: []].append(id)
        }
        guard !order.isEmpty else { return }
        let moves: [[String: Any]] = order.map { ["dest": $0, "files": byDest[$0] ?? []] }
        Task {
            let r = await Sorter.move("inbox_move_many", ["moves": moves]) { await load() }
            sel = []; await load(); report(r)
        }
    }
}
