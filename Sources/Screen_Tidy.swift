import SwiftUI

/// Tidy Up: already-sorted files that a smarter rule would put somewhere better. Pick some and move them;
/// Undo puts them back. Same as the page's renderTidy + selection bar (api "state", "tidy", "reveal", "undo_last").
struct TidyScreen: View {
    static let isReady = true

    @State private var state: SorterState?
    @State private var error: String?
    @State private var picked: Set<String>
    @State private var notice: SorterNotice?
    @State private var moving = false

    init(preview: SorterState? = nil, picked: Set<String> = []) {
        _state = State(initialValue: preview); _picked = State(initialValue: picked)
    }

    private var list: [SorterTidyMove] { state?.tidy ?? [] }

    var body: some View {
        SorterPage(title: "Tidy Up") {
            EmptyView()
        } content: {
            if state != nil {
                if list.isEmpty { SorterEmpty(title: "Everything's in its place", text: "No better homes found for your existing files.") }
                else { card }
            } else if let e = error { SorterError(text: e) { Task { await load() } } }
            else { SorterLoading() }
        } bottom: {
            SorterBottomBar(notice: $notice, showSelection: !picked.isEmpty) {
                let n = picked.count
                Text("\(n) selected").font(.system(size: 13, weight: .semibold)).padding(.trailing, 6)
                Button("Clear") { picked = [] }.buttonStyle(PillButtonStyle())
                Button { move(Array(picked)) } label: { Label("Move \(Sorter.plural(n, "file"))", systemImage: "arrow.right") }
                    .buttonStyle(PillButtonStyle(prominent: true)).disabled(moving)
            }
        }
        .sorterPoll(every: 10) { await load() }
        .background {
            Button("") { picked = Set(list.map(\.id)) }.keyboardShortcut("a", modifiers: .command).opacity(0).accessibilityHidden(true)
            Button("") { picked = [] }.keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true).disabled(picked.isEmpty)
        }
    }

    private var card: some View {
        let ids = Set(list.map(\.id)), on = ids.intersection(picked).count
        return SMCard {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    SorterCheck(mark: on == 0 ? .off : on == ids.count ? .on : .mixed, label: "Select all suggested moves") {
                        if on == ids.count { picked.subtract(ids) } else { picked.formUnion(ids) }
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("Suggested moves").font(.system(size: 15, weight: .semibold))
                        Text("\(list.count)").font(.system(size: 13)).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(.bottom, 8)
                ForEach(list) { m in
                    Divider()
                    row(m)
                }
            }
        }
    }

    private func row(_ m: SorterTidyMove) -> some View {
        let on = picked.contains(m.id)
        return HStack(spacing: 12) {
            SorterCheck(mark: on ? .on : .off, label: "Select \(m.name)") { toggle(m.id) }
            SorterBadge(name: m.name)
            VStack(alignment: .leading, spacing: 2) {
                Text(m.name).font(.system(size: 13.5, weight: .medium)).lineLimit(1).truncationMode(.middle).help(m.name)
                Text("\(sorterRoute(m.from, m.to))\(Text("  ·  " + Sorter.shortWhy(m.why)).foregroundStyle(.secondary))")
                    .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).help(m.why)
            }
            Spacer(minLength: 8)
            SorterRowMore(label: "More for \(m.name)") { menu(m) }
        }
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(on ? 0.05 : 0)).padding(.horizontal, -6))
        .contentShape(Rectangle())
        .onTapGesture { toggle(m.id) }
        .contextMenu { menu(m) }
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder private func menu(_ m: SorterTidyMove) -> some View {
        Button(picked.contains(m.id) ? "Deselect" : "Select") { toggle(m.id) }
        Button("Move to \(Sorter.shortPath(m.to))") { move([m.id]) }
        Button("Show in Finder") { Task { let r = await Sorter.open("reveal", ["id": m.id]); if !r.isEmpty { notice = SorterNotice(text: r) } } }
    }

    private func toggle(_ id: String) { if picked.contains(id) { picked.remove(id) } else { picked.insert(id) } }

    private func load() async {
        do {
            let s = try await Sorter.state()
            state = s; error = nil
            picked.formIntersection(s.tidy.map(\.id))
        } catch { if state == nil { self.error = "Couldn't load the suggestions (\(error.localizedDescription))." } }
    }

    private func move(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        moving = true
        Task {
            let r = await Sorter.act("tidy", ["ids": ids])
            moving = false; picked.subtract(ids)
            // act_tidy says how many it moved only in its message ("Re-filed N file(s)…"); Undo puts back that many.
            let n = r.moved > 0 ? r.moved : Self.count(in: r.message)
            if n > 0 {
                notice = SorterNotice(text: r.message, undoLabel: "Undo") {
                    Task { let u = await Sorter.act("undo_last", ["count": n]); notice = SorterNotice(text: u.message); await load() }
                }
            } else {
                notice = SorterNotice(text: r.message)
            }
            await load()
        }
    }

    static func count(in message: String) -> Int {
        guard let r = message.range(of: "Re-filed (\\d+)", options: .regularExpression) else { return 0 }
        return Int(message[r].filter(\.isNumber)) ?? 0
    }
}
