import Cocoa
import SwiftUI
import WebKit

// MARK: - Focus screen data (decoded from the engine's study get_state, focus state and music)

struct FocTarget: Codable, Equatable {
    var exam_id: String?; var unit_id: String?; var task_id: String?
    var dict: [String: Any] { ["exam_id": exam_id ?? NSNull(), "unit_id": unit_id ?? NSNull(), "task_id": task_id ?? NSNull()] }
}
struct FocTimer: Codable {
    var running: Bool; var mode: String; var remaining: Double?; var length: Double?
    var finished: Bool?; var countup: Bool?; var elapsed: Double?; var target: FocTarget?
}
struct FocUnit: Codable { var id: String; var title: String }
struct FocExam: Codable, Identifiable {
    var id: String; var subject: String; var code: String?; var date: String
    var countdown_seconds: Double?; var over: Bool?; var units_done: Int?; var units_total: Int?; var units: [FocUnit]?
}
struct FocSession: Codable { var exam_id: String?; var start: String?; var minutes: Double? }
struct FocTask: Codable, Identifiable { var id: String; var title: String; var status: String? }
struct FocState: Codable {
    var exams: [FocExam]; var tasks: [FocTask]?; var sessions: [FocSession]?
    var timer_view: FocTimer?; var settings: SMSettings?; var study_mode: String?
}
/// The focus log (stack_focus): the session that is open, if any.
struct FocOpenSpan: Codable { var kind: String }
struct FocActive: Codable { var id: String; var title: String; var task_id: String?; var open: FocOpenSpan? }
struct FocLog: Codable { var active: FocActive? }
struct FocTrack: Codable, Equatable { var state: String?; var name: String; var artist: String?; var art: String? }
struct FocMusic: Codable { var enabled: Bool?; var installed: Bool?; var running: Bool?; var track: FocTrack?; var message: String? }

/// What "Done" just logged; shown for two minutes, like the page.
struct FocSummary { var seconds: Double; var taskID: String?; var until: Date }

/// The Focus screen's state and every action it takes. The engine owns the data: each action is the
/// same study / focus call the page makes, followed by `StackAPI.shared.changed()`.
@MainActor
final class FocusModel: ObservableObject {
    static let shared = FocusModel()

    @Published var state: FocState?
    @Published var receivedAt = Date()
    @Published var log: FocLog?
    @Published var music: FocMusic?
    @Published var title = ""                 // "What are you working on?"
    @Published var summary: FocSummary?
    @Published var message: String?           // the engine's message, inline
    @Published var working = false

    // MARK: derived
    var timer: FocTimer? { state?.timer_view }
    var running: Bool { timer?.running ?? false }
    var onBreak: Bool { timer?.mode == "break" }
    var countup: Bool { timer?.countup ?? false }
    var paused: Bool {
        guard let t = timer, !t.running, t.finished != true, t.mode != "break" else { return false }
        return (t.countup ?? false) ? (t.elapsed ?? 0) > 0 : (t.remaining ?? 0) < (t.length ?? 0) && (t.remaining ?? 0) > 0
    }
    var busy: Bool { !onBreak && (running || paused) }
    var breakMin: Int { state?.settings?.break_min ?? 5 }
    var focusStyle: String { state?.settings?.focus_style ?? "countup" }
    var focusMin: Int { state?.settings?.focus_min ?? 25 }

    /// The title of what the timer is on: its task or unit, else the focus log's title, else what was typed.
    var busyTitle: String {
        if let g = timer?.target {
            if let k = g.task_id, let t = state?.tasks?.first(where: { $0.id == k }) { return t.title }
            if let u = g.unit_id { for e in state?.exams ?? [] { if let x = e.units?.first(where: { $0.id == u }) { return x.title } } }
        }
        if let a = log?.active?.title, !a.isEmpty { return a }
        let typed = title.trimmingCharacters(in: .whitespaces)
        return typed.isEmpty ? "Focus" : typed
    }
    var status: String? {
        if onBreak { return running ? "On a break" : "Break ready" }
        if running { return "Focusing" }
        if paused { return "Paused" }
        return nil
    }

    private static let dayKey: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f }()
    private func minutes(on day: Date) -> Int {
        let k = Self.dayKey.string(from: day)
        return Int((state?.sessions ?? []).filter { ($0.start ?? "").hasPrefix(k) }.reduce(0) { $0 + ($1.minutes ?? 0) })
    }
    var todayMinutes: Int { minutes(on: Date()) }
    var streak: Int {
        var n = 0
        for i in 0..<400 {
            let d = Calendar.current.date(byAdding: .day, value: -i, to: Date()) ?? Date()
            if minutes(on: d) > 0 { n += 1 } else if i == 0 { continue } else { break }
        }
        return n
    }
    var upcoming: FocExam? { (state?.exams ?? []).filter { $0.over != true }.sorted { $0.date < $1.date }.first }
    var lastExam: FocExam? { (state?.exams ?? []).filter { $0.over == true }.sorted { $0.date > $1.date }.first }
    func studied(_ e: FocExam) -> Int { Int((state?.sessions ?? []).filter { $0.exam_id == e.id }.reduce(0) { $0 + ($1.minutes ?? 0) }) }
    var summaryTask: FocTask? {
        guard let s = summary, let id = s.taskID else { return nil }
        return state?.tasks?.first { $0.id == id && $0.status != "done" }
    }

    func clock(at now: Date) -> String {
        guard let t = timer, !(t.mode == "break" && !t.running) else { return "00:00" }   // an offered break isn't a timer yet
        let delta = t.running ? now.timeIntervalSince(receivedAt) : 0
        let secs = Int(max(0, (t.countup ?? false) ? (t.elapsed ?? 0) + delta : (t.remaining ?? 0) - delta))
        let h = secs / 3600, m = secs % 3600 / 60, s = secs % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }

    // MARK: loading
    func apply(_ raw: [String: Any]) {
        if let s = raw["state"], let d = try? JSONSerialization.data(withJSONObject: s),
           let st = try? JSONDecoder().decode(FocState.self, from: d) { state = st; receivedAt = Date() }
    }
    func load() async {
        do {
            apply(try await StackAPI.shared.call("study", ["op": "get_state"]))
            log = try await StackAPI.shared.call("focus", ["op": "state"], as: FocLog.self)
        } catch { message = "Stack's engine didn't answer." }
    }
    func loadMusic(_ action: String? = nil) async {
        guard let m = try? await StackAPI.shared.call("music", action.map { ["action": $0] } ?? [:], as: FocMusic.self) else { return }
        music = m
        if let msg = m.message, !msg.isEmpty { message = msg }
    }
    /// Seconds until the next read: sooner when a countdown is about to end (the engine finishes it).
    var nextPoll: Double {
        if let t = timer, t.running, !(t.countup ?? false) {
            let left = (t.remaining ?? 0) - Date().timeIntervalSince(receivedAt)
            if left > 0 && left < 5 { return left + 1 }
        }
        return 5
    }

    // MARK: engine calls
    @discardableResult
    private func study(_ op: String, _ args: [String: Any] = [:]) async throws -> [String: Any] {
        let r = try await StackAPI.shared.call("study", ["op": op, "args": args])
        apply(r)
        if let m = r["message"] as? String, !m.isEmpty { message = m }
        return r
    }
    @discardableResult
    private func focus(_ op: String, _ args: [String: Any] = [:]) async throws -> [String: Any] {
        let r = try await StackAPI.shared.call("focus", ["op": op, "args": args])
        log = try? JSONDecoder().decode(FocLog.self, from: JSONSerialization.data(withJSONObject: r))
        return r
    }
    /// Runs one action, then tells everything else (AppCore, the island) to reload.
    private func act(_ body: @escaping () async throws -> Void) {
        guard !working else { return }
        working = true; message = nil
        Task {
            do { try await body() } catch { message = "Stack's engine didn't answer. Try again." }
            StackAPI.shared.changed()
            working = false
        }
    }

    /// The main pill: Start focus / Pause / Resume / End break (a break never traps you).
    /// Returns false when a title is needed first.
    @discardableResult
    func main() -> Bool {
        if onBreak && running { skipBreak(); return true }
        if running { pause(); return true }
        if paused { resume(); return true }
        let typed = title.trimmingCharacters(in: .whitespaces)
        if typed.isEmpty { return false }
        let wasBreak = onBreak
        act { [self] in
            if wasBreak { try await study("timer_complete", ["actual": true]) }   // skip the offered break
            try await focus("start", ["title": typed, "task_id": NSNull(), "unit_id": NSNull(), "exam_id": NSNull()])
            try await study("timer_start", ["target": NSNull(), "mode": "focus"])
            summary = nil
        }
        return true
    }
    func pause() {
        act { [self] in
            try await study("timer_pause")
            try await focus("event", ["kind": "break", "state": "start"])     // no-op without an open log
        }
    }
    func resume() {
        let tgt = timer?.target, t = busyTitle
        act { [self] in
            try await study("timer_start", ["target": tgt?.dict ?? NSNull(), "mode": "focus"])
            try await focus("state")                                           // fresh: the page may have started one
            if log?.active == nil {
                try await focus("start", ["title": t, "task_id": tgt?.task_id ?? NSNull(), "unit_id": tgt?.unit_id ?? NSNull(), "exam_id": tgt?.exam_id ?? NSNull()])
            } else {
                try await focus("event", ["kind": "break", "state": "end"])
            }
        }
    }
    func startBreak() { act { [self] in try await study("timer_start", ["mode": "break"]) } }
    /// Ends a break now. An offered break that never started is started and ended at once
    /// (the engine has no "dismiss the offer" op), so the timer is back to focus.
    func skipBreak() {
        let started = running || (timer?.elapsed ?? 0) > 0
        act { [self] in
            if !started { try await study("timer_start", ["mode": "break"]) }
            try await study("timer_complete", ["actual": true])
        }
    }
    /// Done / Finish session now: closes the focus log (its focused time is the summary) and logs the minutes.
    func done() {
        act { [self] in
            if let r = try? await focus("stop", ["away_as": "focus"]), let s = r["session"] as? [String: Any] {
                summary = FocSummary(seconds: (s["focused_sec"] as? Double) ?? Double(s["focused_sec"] as? Int ?? 0),
                                     taskID: s["task_id"] as? String, until: Date().addingTimeInterval(120))
            }
            try await study("timer_complete", ["actual": true, "minus_sec": 0])
        }
    }
    func reset() {
        let focusing = !onBreak
        act { [self] in
            try await study("timer_reset")
            if focusing {                                                      // reset throws the time away
                try await focus("state")
                if log?.active != nil { try await focus("discard") }
            }
        }
    }
    func settings(_ args: [String: Any]) { act { [self] in try await study("update_settings", args) } }
    func studyMode(_ e: FocExam) { act { [self] in try await study("set_study_mode", ["exam_id": e.id]) } }
    func markDone(_ t: FocTask) {
        summary = nil
        act { [self] in try await study("update_task", ["task_id": t.id, "status": "done"]) }
    }
    func musicAction(_ a: String) { Task { await loadMusic(a) } }
}

enum FocFormat {
    /// Short name for buttons: DBMS stays DBMS; long titles become initials (OOP) or the code.
    static func examShort(_ e: FocExam) -> String {
        if e.subject.count <= 14 { return e.subject }
        let skip: Set<String> = ["and", "the", "with", "for"]
        let ini = e.subject.split(whereSeparator: \.isWhitespace).map(String.init)
            .filter { $0.count >= 3 && $0.allSatisfy { $0.isASCII && $0.isLetter } && !skip.contains($0.lowercased()) }
            .map { String($0.prefix(1)).uppercased() }.joined()
        return ini.count >= 3 ? String(ini.prefix(5)) : (e.code ?? String(e.subject.prefix(14)))
    }
    static func inShort(_ s: Double) -> String {
        let s = max(0, Int(s)), d = s / 86400, h = s / 3600, m = s / 60
        return d > 0 ? "\(d)d" : h > 0 ? "\(h)h" : "\(m)m"
    }
    static func day(_ iso: String) -> String {
        SMTime.date(iso).formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }
}
