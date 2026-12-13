import SwiftUI

/// Sorter Summary: what the sorter filed this week, where it went, the latest moves; Open Downloads and Sort Now.
/// Same as the page's renderOverview (api "state", "open_downloads", "sort_now", "undo", "reveal").
struct SummaryScreen: View {
    static let isReady = true

    @State private var state: SorterState?
    @State private var error: String?
    @State private var sorting = false
    @State private var notice: SorterNotice?

    init(preview: SorterState? = nil) { _state = State(initialValue: preview) }

    var body: some View {
        SorterPage(title: "Sorter Summary") {
            Button("Open Downloads") { Task { await Sorter.open("open_downloads") } }.buttonStyle(PillButtonStyle())
            Button { Task { await sortNow() } } label: {
                HStack(spacing: 6) { if sorting { ProgressView().controlSize(.mini) }; Text("Sort Now") }
            }
            .buttonStyle(PillButtonStyle(prominent: true)).disabled(sorting)
        } content: {
            if let s = state { content(s) }
            else if let e = error { SorterError(text: e) { Task { await load() } } }
            else { SorterLoading() }
        } bottom: {
            SorterBottomBar(notice: $notice, showSelection: false) { EmptyView() }
        }
        .sorterPoll(every: 10) { await load() }
    }

    private func load() async {
        do { state = try await Sorter.state(); error = nil }
        catch { if state == nil { self.error = "Couldn't load the sorter (\(error.localizedDescription))." } }
    }

    private func sortNow() async {
        sorting = true
        let r = await Sorter.act("sort_now")
        sorting = false
        notice = SorterNotice(text: r.message)
        await load()
    }

    // MARK: content

    @ViewBuilder private func content(_ s: SorterState) -> some View {
        let now = Date()
        let moves = s.activity.filter { $0.action == "move" && $0.undone != true }
        let recent = moves.filter { a in Sorter.date(a.t).map { now.timeIntervalSince($0) < 7 * 86400 } ?? false }
        let todayKey = Self.dayKey.string(from: now)
        let today = moves.filter { $0.t.hasPrefix(todayKey) }.count
        let clg = recent.filter { ($0.to ?? "").hasPrefix("~/Clg") }.count
        let waiting = s.suggestions.count
        let bytes = s.suggestions.reduce(Int64(0)) { $0 + $1.size }

        // The hero: what got filed this week
        SMCard {
            HStack(alignment: .center, spacing: 24) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(recent.count)").font(.system(size: 52, weight: .semibold, design: .rounded)).monospacedDigit()
                        .contentTransition(.numericText())
                    Text("filed this week · \(today > 0 ? "\(today) today" : "none today yet")")
                        .font(.system(size: 13)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 12)
                VStack(alignment: .trailing, spacing: 12) {
                    stat("\(clg)", "into ~/Clg this week")
                    stat("\(waiting)", "waiting for your OK")
                }
            }
        }
        .accessibilityElement(children: .combine)

        if waiting > 0 {
            SMCard {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(Sorter.plural(waiting, "file")) could go to the Trash").font(.system(size: 14, weight: .semibold))
                        Text("Old installers, unzipped archives or exact duplicates · \(Sorter.size(bytes))")
                            .font(.system(size: 12.5)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Review") { SorterNav.go("review") }.buttonStyle(PillButtonStyle(prominent: true))
                }
            }
        }

        SorterSection(title: "Where things went") {
            Text("Last 7 days").font(.system(size: 12)).foregroundStyle(.secondary)
        }
        distribution(recent)

        SorterSection(title: "Latest") {
            Button("See all") { SorterNav.go("activity") }.buttonStyle(PillButtonStyle())
        }
        let latest = Array(s.activity.prefix(5))
        if latest.isEmpty {
            SorterEmpty(title: "No activity yet", text: "Download something and it'll show up here.")
        } else {
            SMCard {
                VStack(spacing: 0) {
                    ForEach(Array(latest.enumerated()), id: \.element.id) { i, a in
                        if i > 0 { Divider() }
                        SorterActivityRow(a: a, undo: undo, reveal: reveal)
                    }
                }
            }
        }
    }

    private func stat(_ v: String, _ label: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label).font(.system(size: 12.5)).foregroundStyle(.secondary)
            Text(v).font(.system(size: 20, weight: .semibold, design: .rounded)).monospacedDigit()
        }
    }

    @ViewBuilder private func distribution(_ recent: [SorterActivity]) -> some View {
        let (entries, groups) = Self.where(recent)
        let top = Double(entries.first?.value ?? 1)
        if entries.isEmpty {
            SMCard { Text("Nothing sorted in the last 7 days.").font(.system(size: 13)).foregroundStyle(.secondary) }
        } else {
            SMCard {
                VStack(spacing: 12) {
                    ForEach(entries, id: \.key) { k, v in
                        HStack(spacing: 14) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(k).font(.system(size: 13, weight: .medium)).lineLimit(1)
                                if let g = groups[k], !g.isEmpty { Text(g).font(.system(size: 11)).foregroundStyle(.secondary) }
                            }
                            .frame(width: 170, alignment: .leading)
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.white.opacity(0.08))
                                    Capsule().fill(Color.white.opacity(0.85)).frame(width: max(4, geo.size.width * Double(v) / top))
                                }
                            }
                            .frame(height: 6)
                            Text("\(v)").font(.system(size: 13, weight: .semibold)).monospacedDigit().frame(width: 32, alignment: .trailing)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(k): \(v)")
                    }
                }
            }
        }
    }

    /// Top 7 destinations of the week's moves, and each one's group (College, Downloads, Project).
    static func `where`(_ recent: [SorterActivity]) -> ([(key: String, value: Int)], [String: String]) {
        var counts: [String: Int] = [:], groups: [String: String] = [:]
        for a in recent { let (b, g) = bucket(a.to); counts[b, default: 0] += 1; groups[b] = g }
        return (Array(counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(7)), groups)
    }

    private func undo(_ a: SorterActivity) {
        Task { let r = await Sorter.act("undo", ["id": a.id]); notice = SorterNotice(text: r.message); await load() }
    }
    private func reveal(_ a: SorterActivity) {
        Task { let m = await Sorter.open("reveal", ["id": a.id]); if !m.isEmpty { notice = SorterNotice(text: m) } }
    }

    // MARK: the page's bucket(): a destination's friendly name and its group

    static let dayKey: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f }()
    private static let nice = ["Media/WhatsApp": "WhatsApp", "Media/Images": "Images", "Media/Videos": "Videos", "Media/Screenshots": "Screenshots",
                               "Documents/PDF": "PDFs", "Documents/Word": "Word docs", "Documents/Presentations": "Slides", "College": "College inbox",
                               "Installers": "Installers", "Archives": "Archives"]
    private static func pretty(_ n: String) -> String {
        let s = n.replacingOccurrences(of: "^XCS\\s*:\\s*", with: "", options: [.regularExpression, .caseInsensitive])
        var out = "", prevLetter = false
        for ch in s { out.append(!prevLetter && ch.isLowercase ? Character(ch.uppercased()) : ch); prevLetter = ch.isLetter || ch.isNumber || ch == "_" }
        return out
    }
    static func bucket(_ to: String?) -> (String, String) {
        guard let to, !to.isEmpty else { return ("Trash", "") }
        if to.hasPrefix("~/Clg/") { return (pretty(String(to.dropFirst(6)).components(separatedBy: "/")[0]), "College") }
        if to.hasPrefix("~/Downloads/") {
            let k = String(to.dropFirst(12)).components(separatedBy: "/").prefix(2).joined(separator: "/")
            return (nice[k] ?? nice[k.components(separatedBy: "/")[0]] ?? k.replacingOccurrences(of: "/", with: " › "), "Downloads")
        }
        var t = to; if t.hasPrefix("~/") { t.removeFirst(2) }
        let parts = t.components(separatedBy: "/")
        return (parts[0] == "Documents" && parts.count > 1 && !parts[1].isEmpty ? parts[1] : parts[0], "Project")
    }
}
