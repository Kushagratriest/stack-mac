import SwiftUI

/// Needs Your OK: files that could go to the Trash (old installers, unzipped archives, exact duplicates).
/// Pick some, then Keep or Move to Trash (asks first). Same as the page's renderReview + selection bar
/// (api "state", "keep", "trash", "reveal").
struct ReviewScreen: View {
    static let isReady = true

    static let kinds: [(String, String, String)] = [
        ("installer", "Old installers", "Installers you haven't opened in a while"),
        ("extracted", "Already unzipped", "The folder is already extracted next to it"),
        ("identical", "Exact duplicates", "Byte-for-byte the same as a file you keep"),
    ]

    @State private var state: SorterState?
    @State private var error: String?
    @State private var picked: Set<String>
    @State private var notice: SorterNotice?
    @State private var confirm: SorterTrashConfirm?

    init(preview: SorterState? = nil, picked: Set<String> = []) {
        _state = State(initialValue: preview); _picked = State(initialValue: picked)
    }

    private var list: [SorterSuggestion] { state?.suggestions ?? [] }
    private var pickedItems: [SorterSuggestion] { list.filter { picked.contains($0.id) } }

    var body: some View {
        SorterPage(title: "Needs Your OK") {
            EmptyView()
        } content: {
            if state != nil {
                if list.isEmpty { SorterEmpty(title: "All clear", text: "Nothing to clean up right now.") }
                else { ForEach(Self.kinds, id: \.0) { k in group(k) } }
            } else if let e = error { SorterError(text: e) { Task { await load() } } }
            else { SorterLoading() }
        } bottom: {
            SorterBottomBar(notice: $notice, showSelection: !picked.isEmpty) {
                let items = pickedItems
                let bytes = items.reduce(Int64(0)) { $0 + $1.size }
                Text("\(items.count) selected").font(.system(size: 13, weight: .semibold))
                Text("· \(Sorter.size(bytes))").font(.system(size: 13)).foregroundStyle(.secondary).padding(.trailing, 6)
                Button("Clear") { picked = [] }.buttonStyle(PillButtonStyle())
                Button("Keep") { keep(items.map(\.id)) }.buttonStyle(PillButtonStyle())
                Button { askTrash(items) } label: { Label("Move to Trash…", systemImage: "trash") }
                    .buttonStyle(PillButtonStyle(prominent: true))
            }
        }
        .sorterTrashConfirm($confirm)
        .sorterPoll(every: 10) { await load() }
        .background {
            Button("") { picked = Set(list.map(\.id)) }.keyboardShortcut("a", modifiers: .command).opacity(0).accessibilityHidden(true)
            Button("") { picked = [] }.keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true).disabled(picked.isEmpty)
        }
    }

    @ViewBuilder private func group(_ k: (String, String, String)) -> some View {
        let items = list.filter { $0.kind == k.0 }
        if !items.isEmpty {
            let ids = Set(items.map(\.id))
            let on = ids.intersection(picked).count
            let total = items.reduce(Int64(0)) { $0 + $1.size }
            SMCard {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 12) {
                        SorterCheck(mark: on == 0 ? .off : on == ids.count ? .on : .mixed, label: "Select all \(k.1.lowercased())") {
                            if on == ids.count { picked.subtract(ids) } else { picked.formUnion(ids) }
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(k.1).font(.system(size: 15, weight: .semibold))
                                Text("\(items.count) · \(Sorter.size(total))").font(.system(size: 13)).foregroundStyle(.secondary)
                            }
                            Text(k.2).font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(.bottom, 8)
                    ForEach(items) { s in
                        Divider()
                        row(s)
                    }
                }
            }
        }
    }

    private func row(_ s: SorterSuggestion) -> some View {
        let on = picked.contains(s.id)
        return HStack(spacing: 12) {
            SorterCheck(mark: on ? .on : .off, label: "Select \(s.name)") { toggle(s.id) }
            SorterBadge(name: s.name)
            VStack(alignment: .leading, spacing: 2) {
                Text(s.name).font(.system(size: 13.5, weight: .medium)).lineLimit(1).truncationMode(.middle).help(s.name)
                Text("\(Sorter.shortPath(s.folder))  ·  \(s.reason)").font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).help(s.reason)
            }
            Spacer(minLength: 8)
            Text(s.size_h).font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit()
            SorterRowMore(label: "More for \(s.name)") { menu(s) }
        }
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(on ? 0.05 : 0)).padding(.horizontal, -6))
        .contentShape(Rectangle())
        .onTapGesture { toggle(s.id) }
        .contextMenu { menu(s) }
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder private func menu(_ s: SorterSuggestion) -> some View {
        Button(picked.contains(s.id) ? "Deselect" : "Select") { toggle(s.id) }
        Button("Show in Finder") { Task { let m = await Sorter.open("reveal", ["id": s.id]); if !m.isEmpty { notice = SorterNotice(text: m) } } }
        Divider()
        Button("Keep") { keep([s.id]) }
        Button("Move to Trash…") { askTrash([s]) }
    }

    private func toggle(_ id: String) { if picked.contains(id) { picked.remove(id) } else { picked.insert(id) } }

    private func load() async {
        do {
            let s = try await Sorter.state()
            state = s; error = nil
            picked.formIntersection(s.suggestions.map(\.id))
        } catch { if state == nil { self.error = "Couldn't load the suggestions (\(error.localizedDescription))." } }
    }

    private func keep(_ ids: [String]) {
        Task {
            let r = await Sorter.act("keep", ["ids": ids])
            picked.subtract(ids); notice = SorterNotice(text: r.message); await load()
        }
    }

    private func askTrash(_ items: [SorterSuggestion]) {
        let ids = items.map(\.id), bytes = items.reduce(Int64(0)) { $0 + $1.size }
        confirm = SorterTrashConfirm(
            title: "Move \(Sorter.plural(ids.count, "file")) to the Trash?",
            message: "That frees \(Sorter.size(bytes)) once you empty the Trash. Until then you can put any of them back.") {
            Task {
                let r = await Sorter.act("trash", ["ids": ids])
                picked.subtract(ids); notice = SorterNotice(text: r.message); await load()
            }
        }
    }
}
