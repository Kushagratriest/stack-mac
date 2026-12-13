import SwiftUI

/// Activity: every move and trash, newest first, grouped by day, with a filter; Undo per move.
/// Same as the page's renderActivity (api "state", "undo", "reveal").
struct ActivityScreen: View {
    static let isReady = true

    @State private var state: SorterState?
    @State private var error: String?
    @State private var query = ""
    @State private var notice: SorterNotice?
    @FocusState private var searchFocused: Bool

    init(preview: SorterState? = nil, query: String = "") { _state = State(initialValue: preview); _query = State(initialValue: query) }

    var body: some View {
        SorterPage(title: "Activity") {
            EmptyView()
        } content: {
            search
            if let s = state { list(s) }
            else if let e = error { SorterError(text: e) { Task { await load() } } }
            else { SorterLoading() }
        } bottom: {
            SorterBottomBar(notice: $notice, showSelection: false) { EmptyView() }
        }
        .sorterPoll(every: 10) { await load() }
        .background {   // ⌘F jumps to the filter, like a search field in Finder
            Button("") { searchFocused = true }.keyboardShortcut("f", modifiers: .command).opacity(0).accessibilityHidden(true)
        }
    }

    private var search: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search files or folders", text: $query)
                .textFieldStyle(.plain).focused($searchFocused)
                .onExitCommand { query = "" }
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Clear search")
            }
        }
        .font(.system(size: 13.5))
        .padding(.horizontal, 14).frame(height: 36)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.08)))
    }

    @ViewBuilder private func list(_ s: SorterState) -> some View {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let items = Array(s.activity.filter { a in q.isEmpty || (a.name + a.from + (a.to ?? "") + (a.why ?? "")).lowercased().contains(q) }.prefix(200))
        if items.isEmpty {
            if q.isEmpty { SorterEmpty(title: "No activity yet", text: "Moves will appear here.") }
            else { SorterEmpty(title: "No matches", text: "Try a different word.") }
        } else {
            let days = Self.byDay(items)
            ForEach(days, id: \.0) { day, rows in
                Text("\(Sorter.dayLabel(day)) · \(rows.count)").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.secondary)
                    .padding(.top, 6).accessibilityAddTraits(.isHeader)
                SMCard {
                    VStack(spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.element.id) { i, a in
                            if i > 0 { Divider() }
                            SorterActivityRow(a: a, undo: undo, reveal: reveal)
                        }
                    }
                }
            }
        }
    }

    static func byDay(_ items: [SorterActivity]) -> [(String, [SorterActivity])] {
        var order: [String] = [], by: [String: [SorterActivity]] = [:]
        for a in items {
            let d = String(a.t.prefix(10))
            if by[d] == nil { order.append(d) }
            by[d, default: []].append(a)
        }
        return order.map { ($0, by[$0] ?? []) }
    }

    private func load() async {
        do { state = try await Sorter.state(); error = nil }
        catch { if state == nil { self.error = "Couldn't load the history (\(error.localizedDescription))." } }
    }
    private func undo(_ a: SorterActivity) {
        Task { let r = await Sorter.act("undo", ["id": a.id]); notice = SorterNotice(text: r.message); await load() }
    }
    private func reveal(_ a: SorterActivity) {
        Task { let m = await Sorter.open("reveal", ["id": a.id]); if !m.isEmpty { notice = SorterNotice(text: m) } }
    }
}
