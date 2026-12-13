import Cocoa
import UserNotifications

/// The app's own loop: what the web page used to do behind the screens. It reads the engine
/// (study state, sorter state, Claude sessions, music, past papers), feeds the sidebar counts and
/// footer, the island timer and banners, schedules reminders, finishes countdowns, keeps the focus
/// log in step with the timer, and runs Study mode's actions. Everything goes through StackAPI.
@MainActor
final class AppCore {
    static let shared = AppCore()

    // set by AppDelegate
    var study: StudyStore!
    var onTimer: (_ info: TimerInfo) -> Void = { _ in }
    var onCounts: (_ counts: [String: String], _ foot: String, _ footOn: Bool) -> Void = { _, _, _ in }
    var onStudyMode: (_ on: Bool, _ title: String, _ detail: String, _ announce: Bool) -> Void = { _, _, _, _ in }
    var onBanner: (_ title: String, _ body: String, _ kind: String) -> Void = { _, _, _ in }
    /// Claude chats working right now (the island's Claude activity) and Claude alerts (needs you / finished).
    var onClaude: (_ working: [(id: String, title: String, since: Date)]) -> Void = { _ in }
    var onClaudeAlert: (_ name: String, _ said: String, _ needsYou: Bool, _ chat: String) -> Void = { _, _, _, _ in }
    var onMusic: (_ name: String, _ artist: String, _ playing: Bool, _ art: String, _ position: Double, _ duration: Double) -> Void = { _, _, _, _, _, _ in }

    struct TimerInfo {
        var running: Bool, remaining: Double, length: Double, countUpStart: Date?
        var finished: Bool, mode: String, title: String, next: String, meta: String
    }

    private var state: [String: Any] = [:]           // last study state (engine JSON)
    private var fetchedAt = Date()
    private var counts: [String: String] = [:], foot = "…", footOn = true
    private var lastStudyMode: String?? = .none       // .none = not known yet (no announcement at launch)
    private var lastReminders = ""
    private var finishing = false
    private var lastTimerKey = ""
    private var agentsSeenNative: [String: CLSession]?
    private var intelFor: String?
    private var intelPending = false
    private var musicOn = false
    private var timers: [Timer] = []

    // MARK: start

    func start() {
        guard timers.isEmpty else { return }
        ClaudeStore.shared.onSessions = { [weak self] list in self?.sessionsChanged(list) }
        refreshNow()
        Task { await self.loadSorter(); await self.loadAgents(); await self.loadMusic() }
        // Battery: few, coalesced wake-ups. Stack's own changes refresh at once (refreshNow); these only catch outside
        // changes. Music needs no polling (Spotify posts a notification on every change); the countdown end is one
        // scheduled fire (scheduleFinish), not a 1-second tick.
        timers = [
            every(30) { Task { await self.loadStudy() } },
            every(120) { Task { await self.loadSorter() } },
            every(20) { Task { await self.loadAgents() } },
        ]
    }

    private func every(_ s: TimeInterval, _ f: @escaping () -> Void) -> Timer {
        let t = Timer(timeInterval: s, repeats: true) { _ in f() }
        t.tolerance = s * 0.3
        RunLoop.main.add(t, forMode: .common)
        return t
    }

    /// Something changed (a screen saved, a page switched): read everything again now.
    func refreshNow() {
        Task { await self.loadStudy(); await self.loadSorter(); await ClaudeStore.shared.loadAgents() }
    }

    // MARK: study state

    @MainActor private func applyStudy(_ r: [String: Any]) {
        guard let s = r["state"] as? [String: Any] else { return }
        state = s
        fetchedAt = Date()
        study.apply(["state": s])
        if let rem = r["reminders"] as? [[String: Any]] { schedule(rem) }
        pushTimer()
        pushCounts()
        studyModeChanged()
        loadIntelIfNeeded()
    }

    func loadStudy() async {
        guard let r = try? await StackAPI.shared.call("study", ["op": "get_state"]) else { return }
        await applyStudy(r)
        await MainActor.run { self.scheduleFinish() }
        await syncFocusLog()
    }

    private var exams: [[String: Any]] { state["exams"] as? [[String: Any]] ?? [] }
    private var timer: [String: Any] { state["timer_view"] as? [String: Any] ?? [:] }
    private var smExam: [String: Any]? {
        guard let id = state["study_mode"] as? String else { return nil }
        return exams.first { ($0["id"] as? String) == id && ($0["over"] as? Bool) != true }
    }
    private var nextExam: [String: Any]? {
        exams.filter { ($0["over"] as? Bool) != true }.min { ($0["date"] as? String ?? "") < ($1["date"] as? String ?? "") }
    }

    private func unit(_ id: String?) -> [String: Any]? {
        guard let id else { return nil }
        for e in exams { for u in e["units"] as? [[String: Any]] ?? [] where (u["id"] as? String) == id { return u } }
        return nil
    }
    private func targetTitle() -> String {
        let g = timer["target"] as? [String: Any] ?? [:]
        if let tid = g["task_id"] as? String,
           let t = (state["tasks"] as? [[String: Any]] ?? []).first(where: { ($0["id"] as? String) == tid }) { return t["title"] as? String ?? "" }
        return unit(g["unit_id"] as? String)?["title"] as? String ?? ""
    }
    private func todayMinutes() -> Int {
        let today = SMTime.iso(Date()).prefix(10)
        return Int((state["sessions"] as? [[String: Any]] ?? []).filter { ($0["start"] as? String ?? "").hasPrefix(today) }
            .reduce(0.0) { $0 + (($1["minutes"] as? NSNumber)?.doubleValue ?? 0) })
    }
    private static func short(_ s: Double) -> String {
        let s = Int(max(0, s)), d = s / 86400, h = s % 86400 / 3600, m = s % 3600 / 60
        return d > 0 ? "\(d)d \(h)h" : h > 0 ? "\(h)h \(m)m" : "\(m)m"
    }

    @MainActor private func pushTimer() {
        let t = timer
        let running = t["running"] as? Bool ?? false, mode = t["mode"] as? String ?? "focus"
        let countup = (t["countup"] as? Bool ?? false) && mode != "break"
        let elapsed = (t["elapsed"] as? NSNumber)?.doubleValue ?? 0
        let remaining = (t["remaining"] as? NSNumber)?.doubleValue ?? 0
        let length = (t["length"] as? NSNumber)?.doubleValue ?? 0
        let now = Date()
        let next = (state["plan"] as? [[String: Any]] ?? []).first { b in
            (b["past"] as? Bool) != true && SMTime.date(b["start"] as? String ?? "") > now }
            .map { "\($0["title"] as? String ?? "") at \(SMTime.clock(SMTime.date($0["start"] as? String ?? "")))" } ?? ""
        var meta: [String] = []
        let tm = todayMinutes(); if tm > 0 { meta.append("\(SMTime.mins(tm)) today") }
        if let e = smExam ?? nextExam, let cd = (e["countdown_seconds"] as? NSNumber)?.doubleValue {
            meta.append(cd > 0 ? "exam in \(Self.short(cd))" : "exam today")
        }
        let title = targetTitle()
        // only tell the island when something it shows changed (each redraw re-lays out its window and glow)
        let anchor = countup ? now.timeIntervalSince1970 - elapsed : now.timeIntervalSince1970 + remaining
        let key = "\(running)|\(mode)|\(t["finished"] as? Bool ?? false)|\(title)|\(next)|\(meta.joined())|\(Int((anchor / 3).rounded()))|\(Int(length))"
        guard key != lastTimerKey else { return }
        lastTimerKey = key
        onTimer(TimerInfo(running: running, remaining: countup ? elapsed : remaining, length: countup ? elapsed + 1 : length,
                          countUpStart: countup && running ? now.addingTimeInterval(-elapsed) : nil,
                          finished: t["finished"] as? Bool ?? false, mode: mode,
                          title: title.isEmpty ? "Focus" : title, next: next, meta: meta.joined(separator: " · ")))
    }

    @MainActor private func pushCounts() {
        if let e = nextExam, let cd = (e["countdown_seconds"] as? NSNumber)?.doubleValue, cd > 0 { counts["study"] = Self.short(cd) } else { counts["study"] = "" }
        let open = (state["tasks"] as? [[String: Any]] ?? []).filter { ($0["status"] as? String) != "done" }.count
        counts["todo"] = open > 0 ? "\(open)" : ""
        onCounts(counts, foot, footOn)
    }

    @MainActor private func studyModeChanged() {
        let e = smExam, id = e?["id"] as? String
        if case .some(let prev) = lastStudyMode, prev == id { return }
        let announce: Bool = { if case .some = lastStudyMode { return true } else { return false } }()
        var title = "", detail = ""
        if let e {
            let subject = e["subject"] as? String ?? ""
            let words = subject.split(whereSeparator: { !$0.isLetter }).filter { $0.count >= 3 && !["and", "the", "with", "for"].contains($0.lowercased()) }
            let ini = String(words.compactMap(\.first)).uppercased()
            title = subject.count <= 14 ? subject : (ini.count >= 3 ? String(ini.prefix(5)) : (e["code"] as? String ?? String(subject.prefix(14))))
            let cd = (e["countdown_seconds"] as? NSNumber)?.doubleValue ?? 0
            detail = cd > 0 ? "Exam in \(Self.short(cd))" : "Exam today"
        } else if case .some(.some(let prevID)) = lastStudyMode {
            let over = exams.first { ($0["id"] as? String) == prevID }?["over"] as? Bool ?? false
            detail = over ? "Exam over. Back to Focus" : "Back to Focus"
        }
        if id != nil && announce { study.enterTick += 1 }
        lastStudyMode = .some(id)
        onStudyMode(id != nil, title, detail, announce)
    }

    // MARK: countdown end

    private var finishTimerFire: Timer?
    /// One wake-up when the running countdown reaches zero (instead of checking every second).
    private func scheduleFinish() {
        finishTimerFire?.invalidate(); finishTimerFire = nil
        let t = timer
        guard t["running"] as? Bool == true, !(t["countup"] as? Bool ?? false) || t["mode"] as? String == "break" else { return }
        let rem = ((t["remaining"] as? NSNumber)?.doubleValue ?? 0) - Date().timeIntervalSince(fetchedAt)
        let f = Timer(timeInterval: max(0.2, rem), repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.finishTimer() } }
        f.tolerance = 0.3
        RunLoop.main.add(f, forMode: .common)
        finishTimerFire = f
    }

    /// A countdown reached zero (the island can ask too): chime, tell, and let the engine finish it.
    func finishTimer() {
        guard !finishing else { return }
        finishing = true
        let mode = timer["mode"] as? String ?? "focus"
        NSSound(named: "Glass")?.play()
        notify(mode == "break" ? "Break's over" : "Focus session done",
               mode == "break" ? "Back to it — your next session is ready." : "Nice work. Take a short break.")
        Task {
            await self.loadStudy()                       // the engine completes an expired countdown on read
            self.finishing = false
        }
    }

    // MARK: focus log (minutes focused) in step with the timer

    private func syncFocusLog() async {
        let t = timer, mode = t["mode"] as? String ?? "focus"
        let running = t["running"] as? Bool ?? false
        let paused = mode == "focus" && !running && !(t["finished"] as? Bool ?? false) && ((t["elapsed"] as? NSNumber)?.doubleValue ?? 0) > 0
        let on = mode == "focus" && running
        guard on || paused else { return }
        guard let log = try? await StackAPI.shared.call("focus", ["op": "state"]) else { return }
        let active = log["active"] as? [String: Any]
        let onBreak = ((active?["open"] as? [String: Any])?["kind"] as? String) == "break"
        let g = t["target"] as? [String: Any] ?? [:]
        if on && active == nil {
            let title = targetTitle()
            _ = try? await StackAPI.shared.call("focus", ["op": "start", "args": [
                "title": title.isEmpty ? "Focus" : title, "task_id": g["task_id"] ?? NSNull(),
                "unit_id": g["unit_id"] ?? NSNull(), "exam_id": g["exam_id"] ?? NSNull()]])
        } else if on && onBreak {
            _ = try? await StackAPI.shared.call("focus", ["op": "event", "args": ["kind": "break", "state": "end"]])
        } else if paused && active != nil && !onBreak {
            _ = try? await StackAPI.shared.call("focus", ["op": "event", "args": ["kind": "break", "state": "start"]])
        }
    }

    // MARK: sorter, Claude, music, past papers

    func loadSorter() async {
        guard let s = try? await StackAPI.shared.call("state") else { return }
        let st = s["status"] as? [String: Any] ?? [:]
        let agent = st["agent"] as? Bool ?? false, paused = st["paused"] as? Bool ?? false
        let review = (s["suggestions"] as? [Any] ?? []).count, tidy = (s["tidy"] as? [Any] ?? []).count
        await MainActor.run {
            self.foot = paused ? "Sorting paused" : (agent ? "Sorting is on" : "Sorter not running")
            self.footOn = agent && !paused
            self.counts["review"] = review > 0 ? "\(review)" : ""
            self.counts["tidy"] = tidy > 0 ? "\(tidy)" : ""
            self.onCounts(self.counts, self.foot, self.footOn)
        }
    }

    /// Claude chats come from the one shared ClaudeStore. When the Claude page is open it already reloads
    /// every 5 s, so this only asks the engine if the store's copy is older than 12 s.
    func loadAgents() async {
        let store = ClaudeStore.shared
        if Date().timeIntervalSince(store.loadedAt) > 12 { await store.loadAgents() }
    }

    /// After each load of Claude chats: alerts for the island ("needs you", "finished") and the sidebar count.
    private func sessionsChanged(_ list: [CLSession]) {
        var now: [String: CLSession] = [:]
        for s in list { now[s.id] = s }
        if let seen = agentsSeenNative {
            for (id, s) in now {
                guard let was = seen[id] else { continue }
                let name = (s.title ?? "").isEmpty ? "A Claude session" : s.title!
                let said = (s.note ?? "").isEmpty ? (s.said ?? "") : s.note!
                let upd = s.updated ?? 0, since = s.working_since ?? upd
                if s.status == "needs_you" && was.status != "needs_you" { agentAlert(true, name, said, id) }
                else if s.status == "waiting" && was.status == "working" && upd - since >= 60 { agentAlert(false, name, s.said ?? "", id) }
            }
        }
        agentsSeenNative = now
        let needs = list.contains { $0.status == "needs_you" }
        let working = list.filter { $0.status == "working" }.count
        onClaude(list.filter { $0.status == "working" }.map {
            (id: $0.id, title: CLThread.base(($0.title ?? "").isEmpty ? "Claude" : $0.title!), since: Date(timeIntervalSince1970: $0.working_since ?? $0.updated ?? Date().timeIntervalSince1970))
        })
        counts["claude"] = needs ? "!" : (working > 0 ? "\(working)" : "")
        onCounts(counts, foot, footOn)
    }

    @MainActor private func agentAlert(_ needsYou: Bool, _ name: String, _ said: String, _ id: String) {
        onClaudeAlert(name, said, needsYou, id)
        let focusing = (timer["running"] as? Bool ?? false) && (timer["mode"] as? String) != "break"
        if !focusing { notify("\(needsYou ? "Claude needs you" : "Claude finished"): \(name)", said) }   // while focusing, only the island
    }

    func loadMusic(_ action: String? = nil) async {
        guard let m = try? await StackAPI.shared.call("music", action.map { ["action": $0] } ?? [:]) else { return }
        let t = m["track"] as? [String: Any]
        await MainActor.run {
            self.musicOn = m["enabled"] as? Bool ?? false
            guard self.musicOn else { return }
            self.onMusic(t?["name"] as? String ?? "", t?["artist"] as? String ?? "", (t?["state"] as? String) == "playing",
                         t?["art"] as? String ?? "", (t?["position"] as? NSNumber)?.doubleValue ?? 0, (t?["duration"] as? NSNumber)?.doubleValue ?? 0)
        }
    }

    @MainActor private func loadIntelIfNeeded() {
        let e = smExam ?? nextExam
        let id = e?["id"] as? String
        guard id != nil, id != intelFor || intelPending else { return }
        intelFor = id
        Task {
            guard let r = try? await StackAPI.shared.call("intel") else { return }
            await MainActor.run {
                self.intelPending = ((r["pending"] as? NSNumber)?.intValue ?? 0) > 0
                if r["papers"] != nil { self.study.apply(["intel": r]) }
            }
        }
    }

    // MARK: Study mode's actions (what the page's nativeStudy did)

    func studyAction(_ op: String, _ args: [String: Any]) {
        Task { await self.runStudyAction(op, args) }
    }

    private func call(_ op: String, _ args: [String: Any] = [:]) async -> [String: Any]? {
        let r = try? await StackAPI.shared.call("study", ["op": op, "args": args])
        if let r { await applyStudy(r) }
        if let m = r?["message"] as? String, !m.isEmpty { await MainActor.run { self.onBanner(m, "", "info") } }
        return r
    }

    private func startTarget(_ e: [String: Any]) -> [String: Any] {
        let t = timer
        let paused = !(t["running"] as? Bool ?? false) && !(t["finished"] as? Bool ?? false) && ((t["elapsed"] as? NSNumber)?.doubleValue ?? 0) > 0
        if paused, let g = t["target"] as? [String: Any] { return g }
        let now = Date()
        let blk = (state["plan"] as? [[String: Any]] ?? []).first { ($0["past"] as? Bool) != true && SMTime.date($0["end"] as? String ?? "") > now }
        let firstUnit = (e["units"] as? [[String: Any]] ?? []).first { ($0["done"] as? Bool) != true && ($0["skip"] as? Bool) != true }
        return ["exam_id": e["id"] ?? NSNull(), "unit_id": blk?["unit_id"] ?? firstUnit?["id"] ?? NSNull(), "task_id": NSNull()]
    }

    private func toggle(_ e: [String: Any]) async {
        let t = timer
        if t["running"] as? Bool == true { _ = await call("timer_pause"); return }
        let mode = t["mode"] as? String ?? "focus"
        _ = await call("timer_start", ["target": startTarget(e), "mode": mode == "break" && (t["finished"] as? Bool ?? false) ? "break" : mode])
    }

    private func runStudyAction(_ op: String, _ args: [String: Any]) async {
        guard let e = smExam, let eid = e["id"] as? String else { return }
        switch op {
        case "toggle": await toggle(e)
        case "done":
            _ = try? await StackAPI.shared.call("focus", ["op": "stop", "args": ["away_as": "focus"]])
            _ = await call("timer_complete", ["actual": true])
        case "skip_break": _ = await call("timer_complete", ["actual": true])
        case "focus_now":
            if (timer["mode"] as? String) == "break" { _ = await call("timer_complete", ["actual": true]) }
            await toggle(e)
        case "exit": _ = await call("set_study_mode", ["exam_id": NSNull()])
        case "open":
            let r = try? await StackAPI.shared.call("study_open", ["path": args["path"] ?? ""])
            if let m = r?["message"] as? String, !m.isEmpty { await MainActor.run { self.onBanner(m, "", "info") } }
        case "focusUnit": _ = await call("timer_start", ["target": ["exam_id": eid, "unit_id": args["unit_id"] ?? NSNull(), "task_id": NSNull()], "mode": "focus"])
        case "calendar":
            let r = try? await StackAPI.shared.call("study_ics")
            if let m = r?["message"] as? String, !m.isEmpty { await MainActor.run { self.onBanner(m, "", "info") } }
        case "rank":
            let r = try? await StackAPI.shared.call("exam_setup", ["op": "rank", "exam_id": eid])
            if let m = r?["message"] as? String { await MainActor.run { self.onBanner(m, "", "info") } }
        case "timer_reset", "timer_complete", "timer_pause", "update_settings": _ = await call(op, args)
        case "edit_auto_block":           // an auto block becomes part of your own schedule first
            _ = await call("copy_auto_to_custom", ["exam_id": eid])
            let start = args["old_start"] as? String ?? "", uid = args["old_unit_id"] as? String ?? ""
            if let b = (state["plan"] as? [[String: Any]] ?? []).first(where: { ($0["start"] as? String) == start && (($0["unit_id"] as? String) ?? "") == uid }) {
                _ = await call("update_block", ["exam_id": eid, "block_id": b["id"] ?? "", "start": args["start"] ?? "", "end": args["end"] ?? "",
                                                "unit_id": args["unit_id"] ?? NSNull(), "title": args["title"] ?? NSNull()])
            }
        case "add_block", "update_block", "delete_block":
            if (e["plan_mode"] as? String) != "custom" { _ = await call("copy_auto_to_custom", ["exam_id": eid]) }
            _ = await call(op, args.merging(["exam_id": eid]) { a, _ in a })
        default:
            _ = await call(op, args.merging(["exam_id": eid]) { a, _ in a })
        }
        StackAPI.shared.changed()
    }

    // MARK: Dock, menus, island

    /// Start or pause the timer (island click, Dock menu).
    func toggleTimer() {
        Task {
            let t = self.timer
            if t["running"] as? Bool == true { _ = await self.call("timer_pause") }
            else { _ = await self.call("timer_start", ["target": t["target"] ?? NSNull(), "mode": t["mode"] ?? "focus"]) }
            StackAPI.shared.changed()
        }
    }

    /// Dock "Start Focus…": start the timer if it isn't running.
    func startFocus() {
        Task {
            guard self.timer["running"] as? Bool != true else { return }
            if let e = self.smExam ?? self.nextExam {
                await self.toggle(e)
            } else {
                _ = await self.call("timer_start", ["target": self.timer["target"] ?? NSNull(), "mode": "focus"])
            }
            StackAPI.shared.changed()
        }
    }

    /// Dock "Focus on next unit": start on the first unit not done of the current exam.
    func focusNextUnit() {
        Task {
            guard let e = self.smExam ?? self.nextExam,
                  let u = (e["units"] as? [[String: Any]] ?? []).first(where: { ($0["done"] as? Bool) != true }) else { return }
            _ = await self.call("timer_start", ["target": ["exam_id": e["id"] ?? NSNull(), "unit_id": u["id"] ?? NSNull(), "task_id": NSNull()], "mode": "focus"])
            StackAPI.shared.changed()
        }
    }

    func sortNow() {
        Task {
            let r = try? await StackAPI.shared.call("sort_now")
            if let m = r?["message"] as? String, !m.isEmpty { await MainActor.run { self.onBanner(m, "", "info") } }
            StackAPI.shared.changed()
        }
    }

    /// Island quick capture: what Stack reads from the text (a time, a unit) and adding it as a task.
    private func captureUnit(_ text: String) -> (exam: [String: Any], unit: [String: Any])? {
        let v = text.lowercased()
        for e in exams { for u in e["units"] as? [[String: Any]] ?? [] {
            let words = (u["title"] as? String ?? "").lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).filter { $0.count > 3 }
            if words.contains(where: { v.contains($0) }) { return (e, u) }
        } }
        return nil
    }
    func captureChips(_ text: String) -> [String] {
        var chips: [String] = []
        if let p = TodoDate.parse(text) { chips.append(p.date.formatted(.dateTime.weekday(.abbreviated).hour().minute())) }
        if let m = captureUnit(text) { chips.append(m.unit["title"] as? String ?? "") }
        return chips
    }
    func captureAdd(_ text: String) -> Bool {
        var title = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return false }
        let m = captureUnit(title)
        var due: Any = NSNull()
        if let p = TodoDate.parse(title) { due = SMTime.iso(p.date); if !p.rest.isEmpty { title = p.rest } }
        Task {
            _ = await self.call("add_task", ["title": title, "due": due, "unit_id": m?.unit["id"] ?? NSNull(),
                                             "exam_id": m?.exam["id"] ?? NSNull(), "project": NSNull()])
            StackAPI.shared.changed()
        }
        return true
    }

    // MARK: notifications

    func notify(_ title: String, _ body: String) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let c = UNMutableNotificationContent()
            c.title = title; c.body = body; c.sound = .default
            center.add(UNNotificationRequest(identifier: "stack-now-\(UUID().uuidString)", content: c, trigger: nil))
        }
    }

    /// Replace every scheduled Stack reminder with the engine's current list (only when it changed).
    private func schedule(_ reminders: [[String: Any]]) {
        let key = (try? JSONSerialization.data(withJSONObject: reminders)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        guard key != lastReminders else { return }
        lastReminders = key
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            center.getPendingNotificationRequests { pending in
                center.removePendingNotificationRequests(withIdentifiers: pending.map(\.identifier).filter { $0.hasPrefix("stack-") && !$0.hasPrefix("stack-now-") })
                for r in reminders.prefix(60) {
                    guard let id = r["id"] as? String, let at = r["at"] as? String else { continue }
                    let date = SMTime.date(at)
                    guard date > Date(), date != .distantFuture else { continue }
                    let c = UNMutableNotificationContent()
                    c.title = r["title"] as? String ?? "Stack"; c.body = r["body"] as? String ?? ""; c.sound = .default
                    let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
                    center.add(UNNotificationRequest(identifier: "stack-\(id)", content: c,
                                                     trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)))
                }
            }
        }
    }
}
