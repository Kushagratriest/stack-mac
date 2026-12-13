import SwiftUI

// Data for the native To-do screen. The engine owns everything (stack_study.Study via the "study" action
// and the todo_* actions); this only reads it, sends the same actions the page sent, and reloads.

struct TDTask: Codable, Identifiable, Equatable {
    var id: String
    var title: String
    var status: String
    var due: String?
    var exam_id: String?
    var unit_id: String?
    var files: [String]?
    var project: String?
    var notes: String?
    var created: String?
    var done_at: String?
    var kind: String? = nil               // "task" (default) or "idea"
    var flag: Bool? = nil                 // priority
    var order: Double? = nil              // your own order (drag)
    var steps: [TDStep]? = nil            // subtasks
    var `repeat`: TDRepeat? = nil         // "every week" …
    var from_session: String? = nil       // the Claude chat that added it
    var isDone: Bool { status == "done" }
    var isIdea: Bool { kind == "idea" }
    var flagged: Bool { flag ?? false }
}
struct TDStep: Codable, Identifiable, Equatable { var id: String; var title: String; var done: Bool }
struct TDRepeat: Codable, Equatable {
    var every: String; var n: Int?
    var label: String {
        let k = max(1, n ?? 1)
        switch every {
        case "day": return k == 1 ? "Every day" : "Every \(k) days"
        case "weekday": return "Every weekday"
        case "week": return k == 1 ? "Every week" : "Every \(k) weeks"
        case "month": return k == 1 ? "Every month" : "Every \(k) months"
        default: return "Repeats"
        }
    }
}
struct TDProject: Codable, Identifiable, Equatable { var name: String; var open: Int?; var id: String { name } }
struct TDUnit: Codable, Identifiable, Equatable { var id: String; var title: String }
struct TDExam: Codable, Identifiable, Equatable { var id: String; var subject: String; var date: String; var over: Bool?; var units: [TDUnit] }
struct TDTarget: Codable, Equatable { var task_id: String?; var unit_id: String? }
struct TDTimer: Codable, Equatable {
    var running: Bool?; var mode: String?; var finished: Bool?; var elapsed: Double?
    var remaining: Double?; var length: Double?; var target: TDTarget?
}
struct TDState: Codable, Equatable {
    var tasks: [TDTask]
    var projects: [TDProject]?
    var exams: [TDExam]?
    var study_mode: String?
    var timer_view: TDTimer?
}
struct TDSource: Codable, Equatable { var label: String; var path: String? }
struct TDSuggestion: Codable, Identifiable, Equatable {
    var id: String; var title: String; var kind: String; var source: TDSource
    var project: String?; var status: String?; var due: String?
}
private struct TDSuggestReply: Codable { var items: [TDSuggestion]? }

/// Which tasks the screen shows: all, the study ones (no project), or one project.
enum TDFilter: Hashable {
    case all, study, project(String)
    func keeps(_ project: String?) -> Bool {
        switch self {
        case .all: return true
        case .study: return project == nil
        case .project(let p): return project == p
        }
    }
}

@MainActor
final class TodoStore: ObservableObject {
    @Published var state: TDState?
    @Published var suggestions: [TDSuggestion] = []
    @Published var loadError: String?
    @Published var finishing: Set<String> = []          // ticked, about to move to Done (the page's short pause)
    let banner = StackBanner()

    var tasks: [TDTask] { state?.tasks ?? [] }
    var projects: [TDProject] { state?.projects ?? [] }
    /// The exam the page links new tasks to: the one in study mode, else the next one.
    var exam: TDExam? {
        let xs = (state?.exams ?? []).filter { $0.over != true }
        if let id = state?.study_mode, let e = xs.first(where: { $0.id == id }) { return e }
        return xs.sorted { $0.date < $1.date }.first
    }
    func unit(_ id: String?) -> TDUnit? {
        guard let id else { return nil }
        for e in state?.exams ?? [] { if let u = e.units.first(where: { $0.id == id }) { return u } }
        return nil
    }

    // MARK: reading

    func load() async {
        do {
            let r = try await StackAPI.shared.call("study", ["op": "get_state"])
            apply(r, toast: false)
            loadError = nil
        } catch {
            if state == nil { loadError = error.localizedDescription }
        }
    }
    func loadSuggestions() async {
        if let r = try? await StackAPI.shared.call("todo_suggest", [:], as: TDSuggestReply.self) { suggestions = r.items ?? [] }
    }
    private func apply(_ r: [String: Any], toast: Bool) {
        if let raw = r["state"], let d = try? JSONSerialization.data(withJSONObject: raw),
           let s = try? JSONDecoder().decode(TDState.self, from: d) { state = s }
        if toast, let m = r["message"] as? String { banner.show(m) }
    }

    // MARK: changing (each goes through the engine, then the rest of the app reloads)

    @discardableResult
    func study(_ op: String, _ args: [String: Any]) async -> Bool {
        do {
            let r = try await StackAPI.shared.call("study", ["op": op, "args": args])
            apply(r, toast: true)
            StackAPI.shared.changed()
            return (r["message"] as? String ?? "").isEmpty
        } catch {
            banner.show(error.localizedDescription)
            return false
        }
    }
    func update(_ t: TDTask, _ fields: [String: Any]) {
        var a = fields; a["task_id"] = t.id
        Task { await study("update_task", a) }
    }
    func setFlag(_ t: TDTask, _ on: Bool) { update(t, ["flag": on]) }
    func setKind(_ t: TDTask, _ kind: String) { update(t, ["kind": kind]) }
    func setRepeat(_ t: TDTask, _ r: TDRepeat?) {
        update(t, ["repeat": r.map { ["every": $0.every, "n": $0.n ?? 1] as [String: Any] } ?? NSNull()])
    }
    func addStep(_ t: TDTask, _ title: String) {
        let v = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !v.isEmpty else { return }
        Task { await study("add_step", ["task_id": t.id, "title": v]) }
    }
    func setStep(_ t: TDTask, _ s: TDStep, done: Bool? = nil, title: String? = nil) {
        var a: [String: Any] = ["task_id": t.id, "step_id": s.id]
        if let done { a["done"] = done }
        if let title { a["title"] = title }
        Task { await study("update_step", a) }
    }
    func deleteStep(_ t: TDTask, _ s: TDStep) { Task { await study("delete_step", ["task_id": t.id, "step_id": s.id]) } }
    /// Your order: these ids, top to bottom.
    func reorder(_ ids: [String]) { Task { await study("reorder_tasks", ["ids": ids]) } }
    func addIdea(_ title: String) {
        let v = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !v.isEmpty else { return }
        Task { await study("add_task", ["title": v, "kind": "idea", "project": NSNull()]) }
    }
    /// Opens the Claude chat that added this task.
    func openChat(_ t: TDTask) {
        guard let sid = t.from_session else { return }
        StackNav.go("claude")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            DistributedNotificationCenter.default().postNotificationName(Notification.Name("com.user.stack.chat"), object: "id:\(sid)",
                                                                         userInfo: nil, deliverImmediately: true)
        }
    }

    func setDue(_ t: TDTask, _ d: Date?) { update(t, ["due": d.map { SMTime.iso($0) } ?? NSNull()]) }
    func setProject(_ t: TDTask, _ p: String?) { update(t, ["project": p ?? NSNull()]) }
    func delete(_ t: TDTask) { Task { await study("delete_task", ["task_id": t.id]) } }

    func add(title raw: String, due: Date?, unit: TDUnit?, filter: TDFilter) {
        var title = raw.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return }
        var when = due
        if when == nil, let p = TodoDate.parse(title) { when = p.date; if !p.rest.isEmpty { title = p.rest } }
        var project: Any = NSNull()
        if case .project(let p) = filter { project = p }
        let args: [String: Any] = ["title": title, "due": when.map { SMTime.iso($0) } ?? NSNull(),
                                   "unit_id": unit?.id ?? NSNull(), "exam_id": unit == nil ? NSNull() : (exam?.id ?? NSNull()),
                                   "project": project]
        Task { await study("add_task", args) }
    }

    /// Tick: a short pause so the row visibly finishes, then Done (with Undo); unticking is quicker.
    func toggleDone(_ t: TDTask, reduceMotion: Bool) {
        let finishingNow = !t.isDone
        finishing.insert(t.id)
        let wait = finishingNow ? (reduceMotion ? 0.25 : 0.65) : 0.22
        Task {
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            let ok = await study("update_task", ["task_id": t.id, "status": finishingNow ? "done" : "todo"])
            finishing.remove(t.id)
            if ok && finishingNow {
                let left = tasks.filter { !$0.isDone }.count
                banner.show(left > 0 ? "Done · \(left) left" : "All done", action: "Undo") {
                    Task { await self.study("update_task", ["task_id": t.id, "status": "todo"]) }
                }
            }
        }
    }

    func openSource(_ t: TDTask) {
        Task {
            if let r = try? await StackAPI.shared.call("todo_open_source", ["task_id": t.id]), let m = r["message"] as? String { banner.show(m) }
        }
    }
    /// Files after the first one: the engine only opens a task's first file, so these open directly.
    func open(path: String) {
        if FileManager.default.fileExists(atPath: path) { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
        else { banner.show("That file isn't there any more.") }
    }

    /// Focus on a task: one Study timer for everything. If a focus session is already going, say so instead.
    func focus(_ t: TDTask, busy: @escaping (String) -> Void) {
        Task {
            await load()
            if let tv = state?.timer_view, tv.mode == "focus", (tv.running ?? false) || (tv.elapsed ?? 0) > 0, tv.finished != true {
                let g = tv.target
                let name = tasks.first(where: { $0.id == g?.task_id })?.title ?? unit(g?.unit_id)?.title ?? "something"
                if g?.task_id == t.id { StackNav.go("study"); return }
                busy(name); return
            }
            if await study("timer_start", ["target": ["task_id": t.id, "exam_id": NSNull(), "unit_id": NSNull()], "mode": "focus"]) {
                StackNav.go("study")
            }
        }
    }

    // MARK: suggestions ("Found on your Mac")

    func accept(_ s: TDSuggestion) { suggestionCall("todo_accept", ["id": s.id], leaving: [s.id], reloadTasks: true) }
    func dismiss(_ s: TDSuggestion) { suggestionCall("todo_dismiss", ["id": s.id], leaving: [s.id], reloadTasks: false) }
    func acceptAll(_ items: [TDSuggestion]) { suggestionCall("todo_accept_many", ["ids": items.map(\.id)], leaving: Set(items.map(\.id)), reloadTasks: true) }
    private func suggestionCall(_ name: String, _ body: [String: Any], leaving: Set<String>, reloadTasks: Bool) {
        suggestions.removeAll { leaving.contains($0.id) }
        Task {
            do {
                let r = try await StackAPI.shared.call(name, body)
                if let m = r["message"] as? String { banner.show(m) }
                StackAPI.shared.changed()
            } catch { banner.show(error.localizedDescription) }
            await loadSuggestions()
            if reloadTasks { await load() }
        }
    }
}
