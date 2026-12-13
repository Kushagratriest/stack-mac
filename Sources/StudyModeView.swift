import Cocoa
import SwiftUI
import PDFKit
import WebKit
import UserNotifications
import Carbon

// MARK: - Study mode, native (SwiftUI)
// The page (ui.html) stays the one controller: it owns the data, the timer, the focus watcher
// and saving. It sends its state over the "stack" bridge ("studyState"); this draws the screen and
// sends actions back through window.nativeStudy(op, args).

struct SMTarget: Codable { var exam_id: String?; var unit_id: String? }
struct SMTimer: Codable {
    var running: Bool; var mode: String; var remaining: Double?; var length: Double?
    var finished: Bool?; var countup: Bool?; var elapsed: Double?; var target: SMTarget?
}
struct SMUnit: Codable, Identifiable, Equatable {
    var id: String; var title: String; var topics: [String]?; var done: Bool
    var skip: Bool?; var priority: Double?; var weight: Double?; var target_min: Int?
}
struct SMExam: Codable, Identifiable {
    var id: String; var subject: String; var code: String?; var date: String
    var countdown_seconds: Double?; var over: Bool?; var units: [SMUnit]; var plan_mode: String?
}
struct SMBlock: Codable, Identifiable {
    var id: String; var unit_id: String?; var title: String; var start: String; var end: String
    var kind: String?; var past: Bool?; var focus: [String]?
}
struct SMSettings: Codable { var break_min: Int?; var focus_min: Int?; var focus_style: String? }
struct SMState: Codable {
    var exams: [SMExam]; var plan: [SMBlock]?; var timer_view: SMTimer?
    var study_mode: String?; var minutes_by_unit: [String: Double]?; var settings: SMSettings?
}
struct SMExample: Codable, Hashable { var text: String; var paper: String }
struct SMTopic: Codable, Identifiable { var name: String; var papers: [String]; var examples: [SMExample]?; var id: String { name } }
struct SMIntelUnit: Codable, Identifiable {
    var key: String; var unit_id: String?; var title: String; var questions: Int; var papers: Int
    var topics: [SMTopic]; var id: String { key }
}
struct SMPaper: Codable, Identifiable { var name: String; var path: String; var label: String; var kind: String; var year: Int?; var id: String { path } }
struct SMRepeat: Codable, Identifiable { var text: String; var papers: [String]; var id: String { text } }
struct SMPart: Codable, Hashable { var label: String?; var text: String }
struct SMQuestion: Codable, Identifiable { var n: Int; var marks: Int?; var parts: [SMPart]; var id: Int { n } }
struct SMPaperDoc: Codable { var title: String?; var code: String?; var time: String?; var max_marks: String?; var notes: [String]; var questions: [SMQuestion] }
struct SMIntel: Codable { var papers: [SMPaper]; var units: [SMIntelUnit]; var repeats: [SMRepeat]? }

final class StudyStore: ObservableObject {
    @Published var state: SMState?
    @Published var intel: SMIntel?
    @Published var receivedAt = Date()
    @Published var enterTick = 0          // bumps when Study mode opens: the screen settles in
    var send: (String, [String: Any]) -> Void = { _, _ in }

    var exam: SMExam? {
        guard let s = state, let id = s.study_mode else { return nil }
        return s.exams.first { $0.id == id && $0.over != true }
    }
    var papers: [SMPaper] { (intel?.papers ?? []).filter { $0.kind != "Assignment" } }
    func intelUnit(_ u: SMUnit) -> SMIntelUnit? { intel?.units.first { $0.unit_id == u.id } }

    func apply(_ body: [String: Any]) {
        let dec = JSONDecoder()
        if let raw = body["state"], let d = try? JSONSerialization.data(withJSONObject: raw),
           let s = try? dec.decode(SMState.self, from: d) { state = s; receivedAt = Date() }
        if let raw = body["intel"], !(raw is NSNull), let d = try? JSONSerialization.data(withJSONObject: raw) {
            intel = try? dec.decode(SMIntel.self, from: d)
        }
    }
}

enum SMTime {
    static let parser: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd'T'HH:mm"; return f }()
    static func date(_ s: String) -> Date { parser.date(from: String(s.prefix(16))) ?? .distantFuture }
    static func iso(_ d: Date) -> String { parser.string(from: d) }
    static func clock(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }
    static func day(_ d: Date) -> String {
        let c = Calendar.current
        if c.isDateInToday(d) { return "Today" }
        if c.isDateInTomorrow(d) { return "Tomorrow" }
        return d.formatted(.dateTime.weekday(.wide))
    }
    static func mins(_ m: Int) -> String { m >= 60 ? (m % 60 == 0 ? "\(m / 60)h" : "\(m / 60)h \(m % 60)m") : "\(m)m" }
}

/// One size for every pill button, so Resume / Done / Exit never drift apart.
struct PillButtonStyle: ButtonStyle {
    var prominent = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 16)
            .frame(height: 32)
            .foregroundStyle(prominent ? Color.black : Color.white)
            .background(Capsule().fill(prominent ? Color.white : Color.white.opacity(0.1)))
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(Capsule())
    }
}

/// Two-or-more choice toggle in the app's own style: the chosen one is the white pill.
struct PillToggle<T: Hashable>: View {
    @Binding var selection: T
    let options: [(T, String)]
    var body: some View {
        HStack(spacing: 6) {
            ForEach(options, id: \.0) { v, label in
                Button(label) { withAnimation(.snappy) { selection = v } }
                    .buttonStyle(PillButtonStyle(prominent: selection == v))
                    .accessibilityAddTraits(selection == v ? .isSelected : [])
            }
        }
    }
}

/// A PDF shown inside Stack (PDFKit), so a past paper opens in the app, not in Preview.
struct PDFReader: NSViewRepresentable {
    let url: URL
    func makeNSView(context: Context) -> PDFView {
        let v = PDFView()
        v.autoScales = true
        v.displayMode = .singlePageContinuous
        v.displaysPageBreaks = true
        v.backgroundColor = .black
        v.document = PDFDocument(url: url)
        return v
    }
    func updateNSView(_ v: PDFView, context: Context) {
        if v.document?.documentURL != url { v.document = PDFDocument(url: url) }
    }
}

private struct RowHeights: PreferenceKey {
    static var defaultValue: [String: CGFloat] = [:]
    static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) { value.merge(nextValue()) { $1 } }
}

/// A column you reorder by dragging a row's handle: the row follows the pointer and the rows
/// around it slide apart to make room; letting go saves the new order.
struct ReorderList<Row: View>: View {
    let ids: [String]
    var onMove: ([String]) -> Void
    @ViewBuilder var row: (String, AnyView) -> Row
    @State private var heights: [String: CGFloat] = [:]
    @State private var dragging: String?
    @State private var dragY: CGFloat = 0
    @State private var start = 0
    @State private var target = 0
    @State private var pending: [String]?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var spring: Animation { reduceMotion ? .linear(duration: 0.12) : .spring(response: 0.28, dampingFraction: 0.86) }
    private var order: [String] { if let p = pending, Set(p) == Set(ids) { return p }; return ids }

    var body: some View {
        let list = order
        VStack(spacing: 0) {
            ForEach(Array(list.enumerated()), id: \.element) { i, id in
                row(id, AnyView(handle(id, index: i, list: list)))
                    .background(GeometryReader { g in Color.clear.preference(key: RowHeights.self, value: [id: g.size.height]) })
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.white.opacity(dragging == id ? 0.07 : 0)))
                    .shadow(color: .black.opacity(dragging == id ? 0.5 : 0), radius: 12, y: 4)
                    .offset(y: offset(id, i))
                    .zIndex(dragging == id ? 1 : 0)
                    .animation(dragging == id ? nil : spring, value: target)
            }
        }
        .coordinateSpace(name: "reorder")
        .onPreferenceChange(RowHeights.self) { heights.merge($0) { $1 } }
        .onChange(of: ids) { _, _ in pending = nil }
    }

    private func handle(_ id: String, index i: Int, list: [String]) -> some View {
        Image(systemName: "line.3.horizontal").font(.system(size: 13)).foregroundStyle(.secondary)
            .frame(width: 18, height: 28).contentShape(Rectangle())
            .onHover { inside in if inside { NSCursor.openHand.push() } else { NSCursor.pop() } }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("reorder"))
                .onChanged { v in
                    if dragging == nil { dragging = id; start = i; target = i; NSCursor.closedHand.push() }
                    dragY = v.translation.height
                    let t = targetIndex(list)
                    if t != target { target = t }
                }
                .onEnded { _ in NSCursor.pop(); finish(list) })
            .help("Drag to change the order").accessibilityHidden(true)
    }

    private func offset(_ id: String, _ i: Int) -> CGFloat {
        guard let d = dragging else { return 0 }
        if id == d { return dragY }
        let h = heights[d] ?? 50
        if target > start && i > start && i <= target { return -h }
        if target < start && i >= target && i < start { return h }
        return 0
    }

    private func targetIndex(_ list: [String]) -> Int {
        var t = start, acc: CGFloat = 0
        if dragY > 0 {
            for j in (start + 1)..<max(start + 1, list.count) {
                let h = heights[list[j]] ?? 50
                if dragY > acc + h / 2 { t = j; acc += h } else { break }
            }
        } else if dragY < 0 && start > 0 {
            for j in stride(from: start - 1, through: 0, by: -1) {
                let h = heights[list[j]] ?? 50
                if -dragY > acc + h / 2 { t = j; acc += h } else { break }
            }
        }
        return t
    }

    private func finish(_ list: [String]) {
        guard dragging != nil else { return }
        if target != start {
            var n = list
            let m = n.remove(at: start)
            n.insert(m, at: target)
            withAnimation(spring) { pending = n; dragging = nil; dragY = 0 }
            onMove(n)
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { pending = nil }   // the saved order arrives by then
        } else {
            withAnimation(spring) { dragging = nil; dragY = 0 }
        }
    }
}

struct SMCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(22)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color(white: 0.03)))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.white.opacity(0.08)))
    }
}

struct StudyModeView: View {
    @ObservedObject var store: StudyStore
    @State private var showPapers = false
    @State private var scale: CGFloat = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if let e = store.exam {
                if showPapers {
                    PastPapersView(store: store, back: { withAnimation(.snappy) { showPapers = false } })
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                } else {
                    ScrollView {
                        VStack(spacing: 14) {
                            NowCard(store: store, exam: e)
                            QueueCard(store: store, exam: e, openPapers: { withAnimation(.snappy) { showPapers = true } })
                        }
                        .frame(maxWidth: 760)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 28).padding(.top, 56).padding(.bottom, 40)
                    }
                    .transition(.opacity)
                    .background {   // Escape leaves study mode (the Past papers screen uses Escape for Back)
                        Button("") { store.send("exit", [:]) }.keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true)
                    }
                }
            }
        }
        .scaleEffect(scale)
        .preferredColorScheme(.dark)
        .onChange(of: store.exam?.id) { _, _ in showPapers = false }
        .onChange(of: store.enterTick) { _, _ in       // "zoom through": settles in from just behind
            guard !reduceMotion else { return }
            scale = 0.96
            withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) { scale = 1 }
        }
    }
}

struct NowCard: View {
    @ObservedObject private var vis = WindowVisibility.shared
    @ObservedObject var store: StudyStore
    let exam: SMExam

    private var timer: SMTimer? { store.state?.timer_view }
    private var running: Bool { timer?.running ?? false }
    private var paused: Bool {
        guard let t = timer, !t.running, t.finished != true else { return false }
        return (t.countup ?? false) ? (t.elapsed ?? 0) > 0 : (t.remaining ?? 0) < (t.length ?? 0) && (t.remaining ?? 0) > 0
    }
    private var block: SMBlock? {
        let now = Date(), bl = (store.state?.plan ?? []).filter { $0.past != true && SMTime.date($0.end) > now }
        return bl.first
    }
    private var unitTitle: String {
        if let uid = timer?.target?.unit_id, let u = exam.units.first(where: { $0.id == uid }), running || paused { return u.title }
        return block?.title ?? exam.units.first(where: { !$0.done && $0.skip != true })?.title ?? "Pick a unit"
    }
    private var status: String {
        if timer?.mode == "break" { return running ? "On a break" : "Break ready" }
        if running { return "Focusing" }
        if paused { return "Paused" }
        guard let b = block else { return "Nothing left in the plan" }
        let s = SMTime.date(b.start)
        return s <= Date() ? "now, until \(SMTime.clock(SMTime.date(b.end)))" : "\(SMTime.day(s)) at \(SMTime.clock(s))"
    }
    private var onBreak: Bool { timer?.mode == "break" }
    private var breakMin: Int { store.state?.settings?.break_min ?? 5 }
    private var mainLabel: String {
        if onBreak { return running ? "End break" : "Start focus" }     // a break never traps you
        if running { return "Pause" }
        if paused { return "Resume" }
        return "Start focus"
    }
    private func main() {
        if onBreak { store.send(running ? "skip_break" : "focus_now", [:]) } else { store.send("toggle", [:]) }
    }
    private func clock(at now: Date) -> String {
        guard let t = timer, !(t.mode == "break" && !t.running) else { return "00:00" }   // an offered break isn't a timer yet
        let delta = t.running ? now.timeIntervalSince(store.receivedAt) : 0
        let secs = Int(max(0, (t.countup ?? false) ? (t.elapsed ?? 0) + delta : (t.remaining ?? 0) - delta))
        let h = secs / 3600, m = secs % 3600 / 60, s = secs % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }

    var body: some View {
        SMCard {
            HStack(alignment: .center, spacing: 24) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(exam.subject).font(.system(size: 21, weight: .semibold)).lineLimit(1)
                    (Text(unitTitle).fontWeight(.medium) + Text("  ·  \(status)").foregroundColor(.secondary))
                        .font(.system(size: 14)).lineLimit(1)
                    if !(running || paused), let f = block?.focus, !f.isEmpty {
                        Text(f.prefix(2).joined(separator: " · ")).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 12)
                VStack(alignment: .trailing, spacing: 12) {
                    TimelineView(.periodic(from: .now, by: vis.visible ? 1 : 3600)) { ctx in
                        Text(clock(at: ctx.date))
                            .font(.system(size: 44, weight: .medium, design: .rounded))
                            .monospacedDigit()
                            .accessibilityLabel("Timer \(clock(at: ctx.date))")
                    }
                    HStack(spacing: 8) {
                        Button(mainLabel, action: main).buttonStyle(PillButtonStyle(prominent: true))
                        if onBreak && !running {
                            Button("Break · \(breakMin) min") { store.send("toggle", [:]) }.buttonStyle(PillButtonStyle())
                        }
                        if (timer?.countup ?? false) && timer?.mode != "break" && (running || paused) {
                            Button("Done") { store.send("done", [:]) }.buttonStyle(PillButtonStyle())
                        }
                        Menu {
                            Button("Full-screen focus") { store.send("fullscreen", [:]) }
                            if onBreak { Button("Skip break") { store.send("skip_break", [:]) } }
                            Button("Reset timer") { store.send("timer_reset", [:]) }
                            Menu("Break length") {
                                ForEach([5, 10, 15, 20], id: \.self) { m in
                                    Button { store.send("update_settings", ["break_min": m]) } label: {
                                        if m == breakMin { Label("\(m) minutes", systemImage: "checkmark") } else { Text("\(m) minutes") }
                                    }
                                }
                            }
                            Divider()
                            Button("Count up (open-ended)") { store.send("update_settings", ["focus_style": "countup"]) }
                            ForEach([25, 45, 60], id: \.self) { m in
                                Button("\(m)-minute countdown") { store.send("update_settings", ["focus_style": "countdown", "focus_min": m]) }
                            }
                            Divider()
                            Button("Add to Calendar") { store.send("calendar", [:]) }
                            Divider()
                            Button("Exit study mode") { store.send("exit", [:]) }
                        } label: { Image(systemName: "ellipsis").frame(width: 32, height: 32) }
                            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                            .accessibilityLabel("More")
                    }
                }
            }
        }
    }
}

struct QueueCard: View {
    @ObservedObject var store: StudyStore
    let exam: SMExam
    var openPapers: () -> Void
    @State private var open: Set<String> = []
    @State private var renaming: String?
    @State private var draft = ""
    @State private var adding = false
    @State private var newUnit = ""
    @State private var deleting: SMUnit?
    @State private var showSchedule = false
    @State private var editing: BlockDraft?
    @State private var timeFor: String?
    @FocusState private var renameFocus: Bool

    private func plannedMin(_ u: SMUnit) -> Int {
        (store.state?.plan ?? []).filter { $0.unit_id == u.id && $0.past != true }
            .reduce(0) { $0 + Int(SMTime.date($1.end).timeIntervalSince(SMTime.date($1.start)) / 60) }
    }
    private func sub(_ u: SMUnit) -> String {
        if u.skip == true { return "Skipped" }
        let done = Int(store.state?.minutes_by_unit?[u.id] ?? 0)
        if u.done { return done > 0 ? "Done · \(SMTime.mins(done))" : "Done" }
        var parts: [String] = []
        if done > 0 { parts.append("\(SMTime.mins(done)) studied") }
        if let b = (store.state?.plan ?? []).first(where: { $0.unit_id == u.id && $0.past != true && SMTime.date($0.end) > Date() }) {
            let s = SMTime.date(b.start); parts.append("\(SMTime.day(s)) \(SMTime.clock(s))")
        }
        if let iu = store.intelUnit(u), iu.papers > 0, !store.papers.isEmpty { parts.append("in \(iu.papers) of \(store.papers.count) papers") }
        return parts.joined(separator: " · ")
    }
    private func move(_ u: SMUnit, by d: Int) {
        var ids = exam.units.map(\.id)
        guard let i = ids.firstIndex(of: u.id), i + d >= 0, i + d < ids.count else { return }
        ids.remove(at: i); ids.insert(u.id, at: i + d)
        store.send("reorder_units", ["unit_ids": ids])
    }
    var body: some View {
        SMCard {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Text("Queue").font(.system(size: 16, weight: .semibold))
                    Spacer()
                    Button { adding = true } label: { Label("Add unit", systemImage: "plus") }.buttonStyle(PillButtonStyle())
                }
                .padding(.bottom, 8)
                ReorderList(ids: exam.units.map(\.id), onMove: { store.send("reorder_units", ["unit_ids": $0]) }) { id, handle in
                    if let u = exam.units.first(where: { $0.id == id }) { row(u, handle: handle) }
                }
                Divider().padding(.top, 8)
                Button(action: openPapers) {
                    HStack {
                        Text("Past papers").foregroundStyle(.primary)
                        if !store.papers.isEmpty { Text("\(store.papers.count)").foregroundStyle(.secondary) }
                        Spacer(); Image(systemName: "chevron.right").foregroundStyle(.secondary)
                    }.contentShape(Rectangle()).padding(.vertical, 12)
                }.buttonStyle(.plain)
                Divider()
                DisclosureGroup(isExpanded: $showSchedule) { schedule } label: {
                    Text("Schedule").foregroundStyle(.primary)
                }
                .padding(.vertical, 12)
            }
        }
        .alert("Add a unit", isPresented: $adding) {
            TextField("Unit name", text: $newUnit)
            Button("Add") { let t = newUnit.trimmingCharacters(in: .whitespaces); if !t.isEmpty { store.send("add_unit", ["title": t]) }; newUnit = "" }
            Button("Cancel", role: .cancel) { newUnit = "" }
        }
        .confirmationDialog("Delete “\(deleting?.title ?? "")”?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Delete unit", role: .destructive) { if let u = deleting { store.send("delete_unit", ["unit_id": u.id]) }; deleting = nil }
        } message: { Text("Its topics and time go with it.") }
        .sheet(item: $editing) { d in BlockEditor(store: store, exam: exam, draft: d, close: { editing = nil }) }
    }

    @ViewBuilder private func row(_ u: SMUnit, handle: AnyView) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                handle
                Button { store.send("update_unit", ["unit_id": u.id, "done": !u.done]) } label: {
                    Image(systemName: u.done ? "checkmark.circle.fill" : "circle").font(.system(size: 17))
                        .foregroundStyle(u.done ? Color.white : Color.white.opacity(0.45))
                }.buttonStyle(.plain).accessibilityLabel(u.done ? "Mark \(u.title) not done" : "Mark \(u.title) done")
                VStack(alignment: .leading, spacing: 2) {
                    if renaming == u.id {
                        TextField("Unit name", text: $draft).textFieldStyle(.plain).font(.system(size: 14, weight: .medium))
                            .focused($renameFocus)
                            .onSubmit { commitRename(u) }
                            .onExitCommand { renaming = nil }
                    } else {
                        Text(u.title).font(.system(size: 14, weight: .medium))
                            .foregroundStyle(u.skip == true ? Color.secondary : Color.primary).strikethrough(u.done, color: .secondary)
                    }
                    Text(sub(u)).font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer()
                if !u.done && u.skip != true {
                    let m = u.target_min ?? plannedMin(u)
                    Button { timeFor = u.id } label: {
                        HStack(spacing: 4) {
                            Image(systemName: u.target_min != nil ? "clock.fill" : "clock").font(.system(size: 10))
                            Text(m > 0 ? SMTime.mins(m) : "Set time").monospacedDigit()
                        }
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 10).frame(height: 24)
                        .background(Capsule().fill(Color.white.opacity(0.08)))
                    }
                    .buttonStyle(.plain)
                    .help(u.target_min != nil ? "You set this time. Click to change." : "Planned automatically. Click to set it yourself.")
                    .popover(isPresented: Binding(get: { timeFor == u.id }, set: { if !$0 { timeFor = nil } }), arrowEdge: .bottom) {
                        UnitTimeEditor(title: u.title, minutes: m > 0 ? m : 90, custom: u.target_min != nil) { v in
                            store.send("update_unit", ["unit_id": u.id, "target_min": v]); timeFor = nil
                        }
                    }
                }
                Menu { unitMenu(u) } label: { Image(systemName: "ellipsis").frame(width: 28, height: 28) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel("More for \(u.title)")
                Image(systemName: open.contains(u.id) ? "chevron.up" : "chevron.down").font(.system(size: 11)).foregroundStyle(.tertiary)
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
            .onTapGesture { if renaming != u.id { if open.contains(u.id) { open.remove(u.id) } else { open.insert(u.id) } } }
            .contextMenu { unitMenu(u) }
            if open.contains(u.id) { topics(u).padding(.leading, 30).padding(.bottom, 8) }
        }
    }

    @ViewBuilder private func unitMenu(_ u: SMUnit) -> some View {
        Button("Focus on this unit") { store.send("focusUnit", ["unit_id": u.id]) }
        Button("Rename…") { draft = u.title; renaming = u.id; DispatchQueue.main.async { renameFocus = true } }
        Divider()
        Button("Move up") { move(u, by: -1) }.disabled(exam.units.first?.id == u.id)
        Button("Move down") { move(u, by: 1) }.disabled(exam.units.last?.id == u.id)
        Divider()
        Menu("Time") {
            ForEach([(0.5, "½× time"), (1.0, "Normal time"), (1.5, "1½× time"), (2.0, "2× time")], id: \.0) { w, l in
                Button(l) { store.send("update_unit", ["unit_id": u.id, "weight": w]) }
            }
        }
        Button(u.skip == true ? "Include in plan" : "Skip this unit") { store.send("update_unit", ["unit_id": u.id, "skip": !(u.skip ?? false)]) }
        Divider()
        Button("Delete unit…", role: .destructive) { deleting = u }
    }

    private func commitRename(_ u: SMUnit) {
        let t = draft.trimmingCharacters(in: .whitespaces)
        if !t.isEmpty && t != u.title { store.send("update_unit", ["unit_id": u.id, "title": t]) }
        renaming = nil
    }

    @ViewBuilder private func topics(_ u: SMUnit) -> some View {
        let n = store.papers.count
        let asked = Dictionary((store.intelUnit(u)?.topics ?? []).map { ($0.name, $0.papers.count) }, uniquingKeysWith: { a, _ in a })
        var seen = Set<String>()
        let names = (u.topics ?? []).filter { seen.insert($0).inserted }
        if names.isEmpty {
            Text("No topics listed.").font(.system(size: 12.5)).foregroundStyle(.secondary)
        } else {
            ReorderList(ids: names, onMove: { store.send("update_unit", ["unit_id": u.id, "topics": $0]) }) { name, handle in
                HStack(spacing: 10) {
                    handle
                    Text(name).font(.system(size: 13))
                    Spacer()
                    if let k = asked[name], k > 0 { Text("\(k) of \(n)").font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit() }
                }
                .padding(.vertical, 1)
            }
        }
    }

    @ViewBuilder private var schedule: some View {
        let blocks = (store.state?.plan ?? []).filter { $0.past != true }
        let days = Dictionary(grouping: blocks) { Calendar.current.startOfDay(for: SMTime.date($0.start)) }
        VStack(alignment: .leading, spacing: 6) {
            ForEach(days.keys.sorted(), id: \.self) { day in
                Text(SMTime.day(day)).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).padding(.top, 8)
                ForEach(days[day] ?? []) { b in
                    Button { editing = BlockDraft(block: b, units: exam.units) } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 14) {
                            Text("\(SMTime.clock(SMTime.date(b.start)))–\(SMTime.clock(SMTime.date(b.end)))")
                                .font(.system(size: 12.5)).foregroundStyle(.secondary).monospacedDigit().frame(width: 130, alignment: .leading)
                            Text(b.title).font(.system(size: 13.5))
                            Spacer()
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
            HStack {
                Text(exam.plan_mode == "custom" ? "Your own schedule" : "Follows your queue · click a block to change it")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer()
                if exam.plan_mode == "custom" { Button("Follow the queue again") { store.send("reset_to_auto", [:]) }.buttonStyle(PillButtonStyle()) }
                Button { editing = BlockDraft(block: nil, units: exam.units) } label: { Label("Block", systemImage: "plus") }.buttonStyle(PillButtonStyle())
            }.padding(.top, 10)
        }
        .padding(.top, 6)
    }
}

/// How long a unit gets: set it yourself (15-minute steps) or leave it to the planner.
struct UnitTimeEditor: View {
    let title: String
    @State var minutes: Int
    let custom: Bool
    var done: (Int) -> Void
    init(title: String, minutes: Int, custom: Bool, done: @escaping (Int) -> Void) {
        self.title = title; _minutes = State(initialValue: max(15, minutes / 15 * 15)); self.custom = custom; self.done = done
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Time for \(title)").font(.system(size: 13, weight: .semibold)).lineLimit(2)
            Stepper(value: $minutes, in: 15...1200, step: 15) {
                Text(SMTime.mins(minutes)).font(.system(size: 26, weight: .semibold, design: .rounded)).monospacedDigit()
                    .contentTransition(.numericText()).animation(.snappy, value: minutes)
            }
            HStack {
                if custom { Button("Automatic") { done(0) }.buttonStyle(PillButtonStyle()) }
                Spacer()
                Button("Set") { done(minutes) }.buttonStyle(PillButtonStyle(prominent: true)).keyboardShortcut(.defaultAction)
            }
        }
        .padding(18).frame(width: 260)
    }
}

struct BlockDraft: Identifiable {
    let id = UUID()
    var block: SMBlock?
    var start: Date
    var end: Date
    var unitID: String
    var title: String
    init(block: SMBlock?, units: [SMUnit]) {
        self.block = block
        let s = block.map { SMTime.date($0.start) } ?? Calendar.current.nextDate(after: Date(), matching: DateComponents(minute: 0), matchingPolicy: .nextTime) ?? Date()
        start = s
        end = block.map { SMTime.date($0.end) } ?? s.addingTimeInterval(90 * 60)
        unitID = block?.unit_id ?? units.first(where: { !$0.done })?.id ?? ""
        title = block?.unit_id == nil ? (block?.title ?? "") : ""
    }
}

struct BlockEditor: View {
    @ObservedObject var store: StudyStore
    let exam: SMExam
    @State var draft: BlockDraft
    var close: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(draft.block == nil ? "New block" : "Change block").font(.headline)
            Form {
                DatePicker("Starts", selection: $draft.start, displayedComponents: [.date, .hourAndMinute])
                DatePicker("Ends", selection: $draft.end, in: draft.start..., displayedComponents: [.hourAndMinute])
                Picker("Unit", selection: $draft.unitID) {
                    ForEach(exam.units) { Text($0.title).tag($0.id) }
                    Text("Something else").tag("")
                }
                if draft.unitID.isEmpty { TextField("Title", text: $draft.title, prompt: Text("e.g. Past papers")) }
            }
            HStack {
                if let b = draft.block {
                    Button("Delete", role: .destructive) {
                        if exam.plan_mode == "custom" { store.send("delete_block", ["block_id": b.id]) }
                        else { store.send("edit_auto_block", ["old_start": b.start, "old_unit_id": b.unit_id ?? "", "start": b.start, "end": b.start]) }
                        close()
                    }
                }
                Spacer()
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Button(draft.block == nil ? "Add block" : "Save", action: save).keyboardShortcut(.defaultAction)
                    .disabled(draft.end <= draft.start || (draft.unitID.isEmpty && draft.title.trimmingCharacters(in: .whitespaces).isEmpty))
            }
        }
        .padding(22).frame(width: 380)
    }
    private func save() {
        var args: [String: Any] = ["start": SMTime.iso(draft.start), "end": SMTime.iso(draft.end),
                                   "unit_id": draft.unitID.isEmpty ? NSNull() : draft.unitID,
                                   "title": draft.unitID.isEmpty ? draft.title : NSNull()]
        if let b = draft.block {
            if exam.plan_mode == "custom" { args["block_id"] = b.id; store.send("update_block", args) }
            else { args["old_start"] = b.start; args["old_unit_id"] = b.unit_id ?? ""; store.send("edit_auto_block", args) }
        } else {
            store.send("add_block", args)
        }
        close()
    }
}

/// A past paper shown as a paper: a light sheet, serif type, the exam's header, notes, and each
/// question numbered with its marks and its parts hanging under it.
struct PaperSheet: View {
    let label: String
    let doc: SMPaperDoc
    private let ink = Color(white: 0.08), soft = Color(white: 0.38), rule = Color(white: 0.82)
    private func isCode(_ t: String) -> Bool {
        t.filter { ";{}".contains($0) }.count >= 3 || t.contains("#include") || t.contains("cout")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 6) {
                Text((doc.title ?? label).uppercased())
                    .font(.system(size: 15, weight: .bold, design: .serif)).tracking(0.4).multilineTextAlignment(.center)
                let facts = [doc.code.map { "Paper code: \($0)" }, doc.time.map { "Time: \($0)" }, doc.max_marks.map { "Maximum marks: \($0)" }].compactMap { $0 }
                if !facts.isEmpty { Text(facts.joined(separator: "     ")).font(.system(size: 12.5, design: .serif)).foregroundStyle(soft) }
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom, 18)
            Rectangle().fill(ink).frame(height: 1.5)
            if !doc.notes.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Note:").font(.system(size: 13, weight: .bold, design: .serif))
                    ForEach(Array(doc.notes.enumerated()), id: \.offset) { i, n in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(["(i)", "(ii)", "(iii)", "(iv)", "(v)", "(vi)", "(vii)"][min(i, 6)]).frame(width: 30, alignment: .leading)
                            Text(n)
                        }.font(.system(size: 13, design: .serif)).foregroundStyle(soft)
                    }
                }
                .padding(.vertical, 14)
                Rectangle().fill(rule).frame(height: 1)
            }
            ForEach(Array(doc.questions.enumerated()), id: \.offset) { qi, q in
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Q\(q.n)").font(.system(size: 18, weight: .bold, design: .serif))
                        Spacer()
                        if let m = q.marks { Text("[\(m) marks]").font(.system(size: 12.5, design: .serif)).italic().foregroundStyle(soft) }
                    }
                    ForEach(Array(q.parts.enumerated()), id: \.offset) { _, part in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(part.label.map { "(\($0))" } ?? "").font(.system(size: 14.5, weight: .semibold, design: .serif))
                                .frame(width: 30, alignment: .leading)
                            Text(part.text)
                                .font(isCode(part.text) ? .system(size: 12.5, design: .monospaced) : .system(size: 15, design: .serif))
                                .lineSpacing(4).textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(.vertical, 20)
                if qi < doc.questions.count - 1 { Rectangle().fill(rule).frame(height: 1) }
            }
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 52).padding(.vertical, 44)
        .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color(white: 0.975)))
        .shadow(color: .black.opacity(0.45), radius: 18, y: 6)
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity)
    }
}

/// Past papers, its own screen: the papers by year, or what each unit's questions are about.
struct PastPapersView: View {
    @ObservedObject var store: StudyStore
    var back: () -> Void
    @State private var byTopic = false
    @State private var reading: SMPaper?
    @State private var doc: SMPaperDoc?
    @State private var docError: String?
    @State private var original = false
    @State private var refining = false

    var body: some View {
        if let p = reading { reader(p) } else { list }
    }

    /// One paper, read into Stack's own type: its questions, parts and marks. "Original" shows the scan.
    private func reader(_ p: SMPaper) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Button { withAnimation(.snappy) { reading = nil; doc = nil; docError = nil; original = false } } label: { Label("Past papers", systemImage: "chevron.left") }
                    .buttonStyle(PillButtonStyle()).keyboardShortcut(.cancelAction)
                Spacer()
                PillToggle(selection: $original, options: [(false, "Questions"), (true, "Original")])
            }
            if original {
                if FileManager.default.fileExists(atPath: p.path) {
                    PDFReader(url: URL(fileURLWithPath: p.path))
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.08)))
                } else {
                    SMCard { Text("This paper isn't on the Mac any more.").foregroundStyle(.secondary) }
                    Spacer()
                }
            } else {
                ScrollView { questions(p).frame(maxWidth: 760, alignment: .leading).frame(maxWidth: .infinity) }
            }
        }
        .padding(.horizontal, 28).padding(.top, 56).padding(.bottom, 20)
        .task(id: p.path) { await load(p) }
    }

    @ViewBuilder private func questions(_ p: SMPaper) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let d = doc {
                PaperSheet(label: p.label, doc: d)
                Text("Read from the scan, so a word can be off. Original shows the paper itself.")
                    .font(.system(size: 11.5)).foregroundStyle(.tertiary).frame(maxWidth: .infinity)
            } else if let e = docError {
                SMCard {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) { if refining { ProgressView().controlSize(.small) }; Text(e).foregroundStyle(.secondary) }
                        Button("Show the original") { original = true }.buttonStyle(PillButtonStyle())
                    }
                }
            } else {
                ProgressView().controlSize(.small).padding(.top, 8)
            }
        }
        .padding(.bottom, 20)
    }

    private func load(_ p: SMPaper) async {
        doc = nil; docError = nil; refining = false
        while !Task.isCancelled {
            do {
                let raw = try await StackAPI.shared.call("paper", ["path": p.path])
                refining = raw["refining"] as? Bool ?? false
                if let m = raw["message"] as? String, raw["questions"] == nil {
                    docError = m
                } else {
                    let d = try JSONDecoder().decode(SMPaperDoc.self, from: JSONSerialization.data(withJSONObject: raw))
                    if d.questions.isEmpty && !refining { docError = "Stack couldn't find the questions in this scan."; original = true }
                    else if !d.questions.isEmpty { doc = d; docError = nil }
                }
            } catch {
                docError = "Couldn't read this paper (\(error.localizedDescription))."
                return
            }
            if !refining { return }
            try? await Task.sleep(for: .seconds(8))       // the on-device model is still working on it
        }
    }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Button(action: back) { Label("Study mode", systemImage: "chevron.left") }.buttonStyle(PillButtonStyle())
                        .keyboardShortcut(.cancelAction)
                    Spacer()
                    PillToggle(selection: $byTopic, options: [(false, "By year"), (true, "By topic")])
                }
                Text("Past papers").font(.system(size: 26, weight: .bold))
                if store.papers.isEmpty {
                    SMCard { Text("No past papers found yet. Add them from Add exam → Add files…").foregroundStyle(.secondary) }
                } else if byTopic { topicView } else { yearView }
            }
            .frame(maxWidth: 760).frame(maxWidth: .infinity)
            .padding(.horizontal, 28).padding(.top, 52).padding(.bottom, 40)
        }
    }

    private var yearView: some View {
        let groups = Dictionary(grouping: store.papers) { $0.year ?? 0 }
        return VStack(alignment: .leading, spacing: 14) {
            ForEach(groups.keys.sorted(by: >), id: \.self) { y in
                SMCard {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(y == 0 ? "Year unknown" : String(y)).font(.system(size: 16, weight: .semibold)).padding(.bottom, 6)
                        ForEach(groups[y] ?? []) { p in
                            Button { withAnimation(.snappy) { reading = p } } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "doc.text").foregroundStyle(.secondary)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(p.label).font(.system(size: 14, weight: .medium))
                                        Text(p.name).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.system(size: 11)).foregroundStyle(.tertiary)
                                }.padding(.vertical, 8).contentShape(Rectangle())
                            }.buttonStyle(.plain).help("Read \(p.name)")
                        }
                    }
                }
            }
        }
    }

    private var topicView: some View {
        let n = store.papers.count
        return VStack(alignment: .leading, spacing: 14) {
            if let reps = store.intel?.repeats, !reps.isEmpty {
                SMCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Asked again and again").font(.system(size: 16, weight: .semibold))
                        ForEach(reps.prefix(8)) { r in
                            HStack(alignment: .firstTextBaseline) {
                                Text("\(r.papers.count)×").font(.system(size: 13, weight: .semibold)).monospacedDigit().frame(width: 28, alignment: .leading)
                                Text(r.text).font(.system(size: 13))
                            }
                        }
                    }
                }
            }
            ForEach((store.intel?.units ?? []).filter { !$0.topics.isEmpty }) { u in
                SMCard {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(u.title).font(.system(size: 16, weight: .semibold))
                            Spacer()
                            Text("in \(u.papers) of \(n) papers").font(.system(size: 12)).foregroundStyle(.secondary)
                        }.padding(.bottom, 6)
                        ForEach(u.topics) { t in
                            DisclosureGroup {
                                VStack(alignment: .leading, spacing: 8) {
                                    ForEach(t.examples ?? [], id: \.self) { ex in
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(ex.text).font(.system(size: 13))
                                            Text(ex.paper).font(.system(size: 11.5)).foregroundStyle(.secondary)
                                        }
                                    }
                                }.padding(.vertical, 6)
                            } label: {
                                HStack {
                                    Text(t.name).font(.system(size: 13.5))
                                    Spacer()
                                    Text("\(t.papers.count) of \(n)").font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit()
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
        }
    }
}
