import Cocoa
import SwiftUI

// MARK: - The Stack card (460 × 270, the board's Stack section): Tasks · Ideas · Focus, on Stack's real data.
// Opens from a click on the resting notch. Loads only when opened (no polling).

struct IsleStackItem: Identifiable, Equatable { var id: String; var title: String; var done: Bool; var tag: String? }

@MainActor
final class IsleStackData: ObservableObject {
    static let shared = IsleStackData()
    @Published var tab = "tasks"
    @Published var tasks: [IsleStackItem] = []
    @Published var ideas: [IsleStackItem] = []
    @Published var focusMin = 25
    @Published var breakMin = 5
    @Published var countUp = true
    @Published var draft = ""

    func load() async {
        guard let r = try? await StackAPI.shared.call("study", ["op": "get_state"]) else { return }
        apply(r)
    }
    private func apply(_ r: [String: Any]) {
        let st = (r["state"] as? [String: Any]) ?? r
        let all = (st["tasks"] as? [[String: Any]]) ?? []
        func item(_ t: [String: Any]) -> IsleStackItem {
            IsleStackItem(id: t["id"] as? String ?? UUID().uuidString, title: t["title"] as? String ?? "", done: (t["status"] as? String) == "done",
                          tag: (t["project"] as? String).flatMap { $0.isEmpty || $0 == "No folder" ? nil : $0 })
        }
        let sorted = all.sorted { (($0["order"] as? Double) ?? 0) < (($1["order"] as? Double) ?? 0) }
        tasks = sorted.filter { ($0["kind"] as? String ?? "task") != "idea" && ($0["status"] as? String) != "done" }.map(item)
        ideas = sorted.filter { ($0["kind"] as? String) == "idea" && ($0["status"] as? String) != "done" }.map(item)
        let s = (st["settings"] as? [String: Any]) ?? [:]
        focusMin = s["focus_min"] as? Int ?? 25; breakMin = s["break_min"] as? Int ?? 5
        countUp = (s["focus_style"] as? String ?? "countup") == "countup"
    }
    private func op(_ name: String, _ args: [String: Any]) async {
        if let r = try? await StackAPI.shared.call("study", ["op": name, "args": args]) { apply(r) }
        StackAPI.shared.changed()
        await load()
    }
    func toggle(_ t: IsleStackItem) {
        if let i = tasks.firstIndex(of: t) { tasks[i].done.toggle() }                 // tick now, sync after
        Task { try? await Task.sleep(nanoseconds: 650_000_000); await op("update_task", ["task_id": t.id, "status": t.done ? "todo" : "done"]) }
    }
    func add() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        draft = ""
        Task { await op("add_task", ["title": text, "kind": tab == "ideas" ? "idea" : "task", "project": NSNull()]) }
    }
    func remove(_ idea: IsleStackItem) {
        ideas.removeAll { $0 == idea }
        Task { await op("delete_task", ["task_id": idea.id]) }
    }
    func start(_ mode: String, task: IsleStackItem? = nil) {
        let target: Any = task.map { ["task_id": $0.id, "exam_id": NSNull(), "unit_id": NSNull()] as [String: Any] } ?? NSNull()
        Task { await op("timer_start", ["target": target, "mode": mode]) }
    }
}

struct IsleStackCard: View {
    @ObservedObject var d = IsleStackData.shared
    var k: CGFloat, h: CGFloat
    var close: () -> Void = {}
    @Environment(\.isleStatic) private var still
    @FocusState private var typing: Bool
    var body: some View {
        VStack(spacing: 0) {
            // tabs
            HStack(spacing: 4 * k) {
                tabButton("tasks", "Tasks", d.tasks.count)
                tabButton("ideas", "Ideas", d.ideas.count)
                tabButton("focus", "Focus", nil)
            }
            .padding(3 * k).background(Capsule().fill(Color.white.opacity(0.07))).fx()
            Group {
                switch d.tab {
                case "ideas": ideas
                case "focus": modes
                default: tasks
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.top, 10 * k)
            .id(d.tab).fx()
            if d.tab != "focus" { field.padding(.top, 10 * k).fx() }
        }
        .padding(.top, 14 * k).padding(.horizontal, 18 * k).padding(.bottom, 16 * k)
        .frame(height: h)
        .task { await d.load() }
    }
    private func tabButton(_ id: String, _ label: String, _ n: Int?) -> some View {
        let on = d.tab == id
        return Button { withAnimation(.easeOut(duration: 0.25)) { d.tab = id } } label: {
            HStack(spacing: 6 * k) {
                Text(label)
                if let n { Text("\(n)").font(.system(size: 10.5 * k, weight: .bold)).monospacedDigit().opacity(0.7) }
            }
            .font(.system(size: 12.5 * k, weight: .semibold)).foregroundStyle(on ? Color.white : IsleTint.secondary)
            .padding(.horizontal, 14 * k).padding(.vertical, 5 * k)
            .background(Capsule().fill(Color.white.opacity(on ? 0.16 : 0)))
            .contentShape(Capsule())
        }.buttonStyle(.plain)
    }
    private var tasks: some View {
        VStack(spacing: 2 * k) {
            ForEach(d.tasks.prefix(5)) { t in
                HStack(spacing: 10 * k) {
                    Button { d.toggle(t) } label: {
                        ZStack {
                            Circle().strokeBorder(Color.white.opacity(t.done ? 0 : 0.35), lineWidth: 1.5)
                            if t.done { Circle().fill(IsleTint.indigo); Glyph(name: "check", size: 11 * k, color: .black) }
                        }
                        .frame(width: 18 * k, height: 18 * k).scaleEffect(t.done ? 1.06 : 1).animation(IsleMotion.css, value: t.done)
                    }.buttonStyle(.plain)
                    Text(t.title).font(.system(size: 13 * k)).lineLimit(1).truncationMode(.tail)
                        .foregroundStyle(t.done ? IsleTint.label(0.4) : .white).strikethrough(t.done).frame(maxWidth: .infinity, alignment: .leading)
                    if let tag = t.tag {
                        Text(tag).font(.system(size: 10.5 * k, weight: .semibold)).foregroundStyle(IsleTint.hex(0xb3b1ff))
                            .padding(.horizontal, 7 * k).padding(.vertical, 1 * k).background(RoundedRectangle(cornerRadius: 6 * k).fill(IsleTint.indigo.opacity(0.18)))
                    }
                }
                .padding(.horizontal, 6 * k).frame(height: 30 * k)
            }
            if d.tasks.isEmpty { Text("Nothing open. Add one below.").font(.system(size: 12.5 * k)).foregroundStyle(IsleTint.label(0.45)).padding(.top, 20 * k).frame(maxWidth: .infinity) }
        }
    }
    private var ideas: some View {
        IsleFlow(spacing: 6 * k) {
            ForEach(Array(d.ideas.prefix(8).enumerated()), id: \.element.id) { i, idea in
                IsleIdeaChip(idea: idea, k: k) { d.remove(idea) }.modifier(IsleFx(delay: Double(i) * 0.04))
            }
        }
    }
    private var modes: some View {
        HStack(spacing: 8 * k) {
            mode(d.countUp ? "∞" : "\(d.focusMin)", d.countUp ? "open-ended" : "min", "Focus", "Notifications held, agents get through", IsleTint.indigo) { d.start("focus"); close() }
            mode("\(d.breakMin)", "min", "Break", "Everything comes through", IsleTint.green) { d.start("break"); close() }
            if let t = d.tasks.first(where: { !$0.done }) {
                mode("→", "next task", "Focus on it", t.title, IsleTint.study) { d.start("focus", task: t); close() }
            }
        }
    }
    private func mode(_ big: String, _ unit: String, _ label: String, _ note: String, _ c: Color, _ go: @escaping () -> Void) -> some View {
        Button(action: go) {
            VStack(spacing: 1 * k) {
                Text(big).font(.system(size: 30 * k, weight: .medium)).foregroundStyle(c).monospacedDigit()
                Text(unit).font(.system(size: 11 * k)).foregroundStyle(IsleTint.label(0.55))
                Text(label).font(.system(size: 13 * k, weight: .bold)).padding(.top, 6 * k)
                Text(note).font(.system(size: 10 * k)).foregroundStyle(IsleTint.label(0.55)).multilineTextAlignment(.center).lineLimit(2)
            }
            .padding(.vertical, 10 * k).padding(.horizontal, 8 * k)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 16 * k).fill(LinearGradient(colors: [c.opacity(0.24), c.opacity(0.08)], startPoint: .top, endPoint: .bottom)))
            .overlay(RoundedRectangle(cornerRadius: 16 * k).strokeBorder(c.opacity(0.45), lineWidth: 0.5))
            .contentShape(RoundedRectangle(cornerRadius: 16 * k))
        }.buttonStyle(IsleHoverChip(color: c))
    }
    private var field: some View {
        HStack(spacing: 8 * k) {
            if still {
                Text(d.tab == "ideas" ? "Catch an idea" : "Add a task").font(.system(size: 13 * k)).foregroundStyle(IsleTint.label(0.45)).frame(maxWidth: .infinity, alignment: .leading)
            } else {
                TextField("", text: $d.draft, prompt: Text(d.tab == "ideas" ? "Catch an idea" : "Add a task").foregroundStyle(IsleTint.label(0.45)))
                    .textFieldStyle(.plain).font(.system(size: 13 * k)).focused($typing).onSubmit { d.add() }
            }
            Button { d.add() } label: {
                Glyph(name: "send", size: 15 * k, color: .white).frame(width: 30 * k, height: 30 * k).background(Circle().fill(IsleTint.indigo))
            }.buttonStyle(.plain).opacity(d.draft.trimmingCharacters(in: .whitespaces).isEmpty ? 0.35 : 1)
        }
        .padding(.leading, 14 * k).padding(.trailing, 4 * k).frame(height: 38 * k)
        .background(RoundedRectangle(cornerRadius: 19 * k).fill(Color.white.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 19 * k).strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5))
    }
}

struct IsleIdeaChip: View {
    var idea: IsleStackItem, k: CGFloat, remove: () -> Void
    @State private var hover = false
    var body: some View {
        HStack(spacing: 8 * k) {
            Text(idea.title).font(.system(size: 12 * k)).lineLimit(1)
            Button(action: remove) { Glyph(name: "xmark", size: 7 * k, color: .white).frame(width: 16 * k, height: 16 * k).background(Circle().fill(Color.black.opacity(0.35))) }
                .buttonStyle(.plain).opacity(hover ? 1 : 0)
        }
        .padding(.leading, 12 * k).padding(.trailing, 6 * k).padding(.vertical, 6 * k)
        .background(RoundedRectangle(cornerRadius: 12 * k).fill(LinearGradient(colors: [IsleTint.hex(0xffd60a, 0.16), IsleTint.hex(0xffd60a, 0.07)], startPoint: .top, endPoint: .bottom)))
        .overlay(RoundedRectangle(cornerRadius: 12 * k).strokeBorder(IsleTint.hex(0xffd60a, 0.3), lineWidth: 0.5))
        .onHover { hover = $0 }
    }
}

/// Wrapping row (flex-wrap) for idea chips.
struct IsleFlow: Layout {
    var spacing: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? 400
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for s in subviews { let z = s.sizeThatFits(.unspecified); if x + z.width > w, x > 0 { x = 0; y += row + spacing; row = 0 }; x += z.width + spacing; row = max(row, z.height) }
        return CGSize(width: w, height: y + row)
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = b.minX, y = b.minY, row: CGFloat = 0
        for s in subviews {
            let z = s.sizeThatFits(.unspecified)
            if x + z.width > b.maxX, x > b.minX { x = b.minX; y += row + spacing; row = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(z))
            x += z.width + spacing; row = max(row, z.height)
        }
    }
}
