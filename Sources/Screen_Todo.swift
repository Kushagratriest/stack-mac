import SwiftUI

/// To-do. Shown natively when `isReady` is true (see Router.swift).
/// Same behaviour as the page's renderTodo / taskRow / taskMenu / renderSuggest; data lives in the engine.
struct TodoScreen: View {
    static let isReady = true
    @StateObject private var store = TodoStore()
    var body: some View { TodoView(store: store) }
}

struct TodoView: View {
    @ObservedObject private var visibility = WindowVisibility.shared      // poll only while you can see it
    @ObservedObject var store: TodoStore
    var live = true                                  // false in image checks: no polling

    @State private var filter: TDFilter = .all
    @State private var showDone = false
    @State private var showAllSugg = false
    @State private var newTitle = ""
    @State private var newDue: Date?
    @State private var newUnit: TDUnit?
    @State private var pickingNewDue = false
    @State private var dueFor: String?
    @State private var editing: TDTask?
    @State private var renaming: String?
    @State private var draft = ""
    @State private var deleting: TDTask?
    @State private var busyWith: String?
    @State private var showIdeas = false
    @State private var openSteps: Set<String> = []          // tasks whose steps are shown
    @State private var stepDraft: [String: String] = [:]    // the "Add a step" box, per task
    @State private var newIdea = ""
    @State private var noteFor: String?                      // the idea whose description you're writing
    @State private var noteDraft = ""
    @FocusState private var noteFocus: Bool
    @FocusState private var renameFocus: Bool
    @FocusState private var addFocus: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var anim: Animation { reduceMotion ? .linear(duration: 0.12) : .snappy }
    private var visible: [TDTask] { store.tasks.filter { !$0.isIdea && filter.keeps($0.project) } }
    private var ideas: [TDTask] { store.tasks.filter { $0.isIdea && !$0.isDone }.sorted { ($0.order ?? 0, $0.created ?? "") < ($1.order ?? 0, $1.created ?? "") } }
    private var suggestions: [TDSuggestion] { store.suggestions.filter { filter.keeps($0.project) } }
    private var examDate: Date? { store.exam.map { SMTime.date($0.date) } }

    var body: some View {
        ZStack {
            if live { ScrollView { page } } else { page.frame(maxHeight: .infinity, alignment: .top) }   // image checks draw without the scroll view
            StackBannerView(banner: store.banner)
        }
        .animation(anim, value: store.tasks)
        .animation(anim, value: store.suggestions)
        .task(id: visibility.visible) {
            guard live, visibility.visible else { return }
            await store.load()
            await store.loadSuggestions()
            while !Task.isCancelled && visibility.visible {   // Claude and the island can change tasks while this is open
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                if Task.isCancelled { break }
                await store.load()
            }
        }
        .onChange(of: store.projects) { _, ps in
            if case .project(let p) = filter, !ps.contains(where: { $0.name == p }) { filter = .all }
        }
        .sheet(item: $editing) { t in TodoEditor(store: store, task: t, close: { editing = nil }) }
        .confirmationDialog("Delete “\(deleting?.title ?? "")”?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Delete task", role: .destructive) { if let t = deleting { store.delete(t) }; deleting = nil }
        } message: { Text("This can't be undone.") }
        .alert("You're focusing on \(busyWith ?? "something")", isPresented: Binding(get: { busyWith != nil }, set: { if !$0 { busyWith = nil } })) {
            Button("Go to Focus") { busyWith = nil; StackNav.go("study") }
            Button("Cancel", role: .cancel) { busyWith = nil }
        } message: { Text("Finish it first, then start this one.") }
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if let e = store.loadError, store.state == nil { errorCard(e) }
            if showIdeas {
                ideasCard
            } else {
                addRow
                if !suggestions.isEmpty { suggestCard }
                if store.state != nil { listCard }
            }
        }
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 28).padding(.top, 56).padding(.bottom, 40)
    }

    // MARK: header + filter

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                Text(showIdeas ? "Ideas" : "To-do").font(.system(size: 28, weight: .bold))
                Spacer()
                PillToggle(selection: $showIdeas, options: [(false, "Tasks"), (true, ideas.isEmpty ? "Ideas" : "Ideas  \(ideas.count)")])
            }
            .background(Button("") { showIdeas = false; addFocus = true }.keyboardShortcut("n", modifiers: .command).opacity(0))
            if !store.projects.isEmpty && !showIdeas {
                let hasStudy = store.tasks.contains { $0.project == nil }
                let opts: [(TDFilter, String)] = [(.all, "All")] + (hasStudy ? [(.study, "Study")] : [])
                    + store.projects.map { p in
                        let n = store.tasks.filter { $0.project == p.name && !$0.isDone && !$0.isIdea }.count   // open tasks, not ideas
                        return (.project(p.name), n > 0 ? "\(p.name)  \(n)" : p.name)
                    }
                ViewThatFits(in: .horizontal) {
                    PillToggle(selection: $filter, options: opts)
                    ScrollView(.horizontal, showsIndicators: false) { PillToggle(selection: $filter, options: opts) }
                }
            }
        }
    }

    private func errorCard(_ e: String) -> some View {
        SMCard {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Couldn't load your tasks").font(.system(size: 14, weight: .semibold))
                    Text(e).font(.system(size: 12.5)).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Try again") { Task { await store.load(); await store.loadSuggestions() } }.buttonStyle(PillButtonStyle())
            }
        }
    }

    // MARK: add a task

    private var parsed: (date: Date, rest: String)? { newDue == nil ? TodoDate.parse(newTitle) : nil }

    private var addRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "plus").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
            TextField("Add a task — try “Pitch deck tomorrow 6pm”", text: $newTitle)
                .textFieldStyle(.plain).font(.system(size: 14))
                .focused($addFocus)
                .onSubmit(add)
            Button {
                pickingNewDue = true
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "calendar").font(.system(size: 11))
                    Text(newDue.map { TodoDate.nice($0) } ?? parsed.map { TodoDate.nice($0.date) } ?? "Due").lineLimit(1)
                }
                .foregroundStyle(newDue != nil ? Color.white : parsed != nil ? Color.white.opacity(0.75) : Color.secondary)
            }
            .buttonStyle(PillButtonStyle())
            .help(parsed != nil && newDue == nil ? "Understood from what you typed" : "Due date")
            .popover(isPresented: $pickingNewDue, arrowEdge: .bottom) {
                TodoDuePicker(value: newDue ?? parsed?.date, examDate: examDate) { d in newDue = d; pickingNewDue = false }
            }
            if let e = store.exam, !e.units.isEmpty {
                Menu {
                    Button("No unit") { newUnit = nil }
                    Divider()
                    ForEach(e.units) { u in
                        Button { newUnit = u } label: { if newUnit?.id == u.id { Label(u.title, systemImage: "checkmark") } else { Text(u.title) } }
                    }
                } label: { Text(newUnit?.title ?? "No unit").lineLimit(1) }
                .menuStyle(.borderlessButton).fixedSize()
                .frame(maxWidth: 150)
                .help("Link to a unit (optional)")
            }
            Button("Add", action: add).buttonStyle(PillButtonStyle(prominent: true))
                .disabled(newTitle.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(white: 0.03)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.white.opacity(addFocus ? 0.22 : 0.08)))
    }

    private func add() {
        store.add(title: newTitle, due: newDue, unit: newUnit, filter: filter)
        newTitle = ""; newDue = nil
    }

    // MARK: Found on your Mac

    private var suggestCard: some View {
        let items = suggestions
        let shown = showAllSugg ? items : Array(items.prefix(4))
        let kinds = ["taskdoc": "task doc", "backlog": "backlog", "deadline": "PDF"]
        return SMCard {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Text("Found on your Mac").font(.system(size: 16, weight: .semibold))
                    Text("\(items.count)").font(.system(size: 14)).foregroundStyle(.secondary)
                    Spacer()
                    if items.count > 1 { Button("Add all \(items.count)") { store.acceptAll(items) }.buttonStyle(PillButtonStyle()) }
                }
                .padding(.bottom, 6)
                ForEach(shown) { s in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.title).font(.system(size: 14, weight: .medium)).lineLimit(2)
                            Text([s.project, "\(kinds[s.kind] ?? s.kind): \(s.source.label)", s.status.map { String($0.prefix(60)) },
                                  s.due.map { "due \(TodoDate.nice($0))" }].compactMap { $0 }.joined(separator: " · "))
                                .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                                .help(s.source.path ?? s.source.label)
                        }
                        Spacer()
                        Button("Add") { store.accept(s) }.buttonStyle(PillButtonStyle())
                        Button { store.dismiss(s) } label: { Image(systemName: "xmark").frame(width: 28, height: 28) }
                            .buttonStyle(.plain).foregroundStyle(.secondary)
                            .help("Not a task — don't suggest again").accessibilityLabel("Not a task: \(s.title)")
                    }
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                    .contextMenu {
                        Button("Add to To-do") { store.accept(s) }
                        Button("Not a task") { store.dismiss(s) }
                    }
                    .transition(.opacity)
                }
                if items.count > 4 {
                    Button(showAllSugg ? "Show fewer" : "Show \(items.count - 4) more") { withAnimation(anim) { showAllSugg.toggle() } }
                        .buttonStyle(.plain).font(.system(size: 12.5)).foregroundStyle(.secondary).padding(.top, 6)
                }
            }
        }
    }

    // MARK: the list

    private enum Bucket: String, CaseIterable { case doing, overdue, today, tomorrow, week, later, nodate
        var label: String {
            switch self {
            case .doing: return "In progress"; case .overdue: return "Overdue"; case .today: return "Today"
            case .tomorrow: return "Tomorrow"; case .week: return "Next 7 days"; case .later: return "Later"; case .nodate: return "No date"
            }
        }
    }
    private func bucket(_ t: TDTask, now: Date) -> Bucket {
        if t.status == "doing" { return .doing }
        guard let iso = t.due else { return .nodate }
        let d = SMTime.date(iso), c = Calendar.current
        if d < now { return .overdue }
        if c.isDateInToday(d) { return .today }
        if c.isDateInTomorrow(d) { return .tomorrow }
        if let wk = c.date(byAdding: .day, value: 7, to: c.startOfDay(for: now)), d < c.date(byAdding: .day, value: 1, to: wk)! { return .week }
        return .later
    }

    private var listCard: some View {
        let now = Date()
        let open = visible.filter { !$0.isDone }.sorted { a, b in
            if a.flagged != b.flagged { return a.flagged }                       // flagged first
            if (a.order ?? 0) != (b.order ?? 0) { return (a.order ?? 0) < (b.order ?? 0) }   // then your order
            return (a.due ?? "9") < (b.due ?? "9")
        }
        let done = visible.filter { $0.isDone }.sorted { ($0.done_at ?? "") > ($1.done_at ?? "") }
        let groups = Dictionary(grouping: open) { bucket($0, now: now) }
        return SMCard {
            VStack(alignment: .leading, spacing: 0) {
                if open.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(visible.isEmpty ? "Nothing here yet" : "All done").font(.system(size: 15, weight: .semibold))
                        Text(visible.isEmpty ? "Add a task above, accept a suggestion, or ask Claude to add a plan to Stack."
                                             : "Everything in this view is finished.")
                            .font(.system(size: 13)).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 6)
                }
                ForEach(Bucket.allCases, id: \.self) { b in
                    if let items = groups[b], !items.isEmpty {
                        HStack(spacing: 6) {
                            Text(b.label).font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(b == .overdue ? Color.white : Color.secondary)
                            Text("\(items.count)").font(.system(size: 12)).foregroundStyle(.tertiary)
                        }
                        .padding(.top, b == Bucket.allCases.first(where: { groups[$0]?.isEmpty == false }) ? 0 : 16)
                        .padding(.bottom, 4)
                        .accessibilityAddTraits(.isHeader)
                        ForEach(items) { t in
                            row(t, overdue: b == .overdue)
                                .dropDestination(for: String.self) { ids, _ in          // drop a task here: it goes above this one
                                    guard let moved = ids.first, moved != t.id, items.contains(where: { $0.id == moved }) else { return false }
                                    var order = items.map(\.id).filter { $0 != moved }
                                    order.insert(moved, at: order.firstIndex(of: t.id) ?? 0)
                                    store.reorder(order)
                                    return true
                                }
                        }
                    }
                }
                if !done.isEmpty {
                    if !open.isEmpty { Divider().padding(.top, 10) }
                    Button { withAnimation(anim) { showDone.toggle() } } label: {
                        HStack(spacing: 6) {
                            Text(showDone ? "Hide completed" : "Show completed")
                            Text("\(done.count)").foregroundStyle(.tertiary)
                            Image(systemName: showDone ? "chevron.up" : "chevron.down").font(.system(size: 10))
                        }
                        .font(.system(size: 12.5, weight: .medium)).foregroundStyle(.secondary)
                        .padding(.vertical, 10).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    if showDone { ForEach(done.prefix(30)) { t in row(t, overdue: false) } }
                }
            }
        }
    }

    @ViewBuilder private func row(_ t: TDTask, overdue: Bool) -> some View {
        let finishing = store.finishing.contains(t.id)
        let looksDone = t.isDone != finishing
        VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 12) {
            if !t.isDone {
                Image(systemName: "line.3.horizontal").font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary)
                    .frame(width: 14, height: 28).contentShape(Rectangle())
                    .draggable(t.id)
                    .help("Drag to reorder")
            }
            Button { store.toggleDone(t, reduceMotion: reduceMotion) } label: {
                Image(systemName: looksDone ? "checkmark.circle.fill" : "circle").font(.system(size: 17))
                    .foregroundStyle(looksDone ? Color.white : Color.white.opacity(0.45))
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(t.isDone ? "Mark \(t.title) not done" : "Mark \(t.title) done")
            VStack(alignment: .leading, spacing: 2) {
                if renaming == t.id {
                    TextField("Task", text: $draft).textFieldStyle(.plain).font(.system(size: 14, weight: .medium))
                        .focused($renameFocus)
                        .onSubmit { commitRename(t) }
                        .onExitCommand { renaming = nil }
                        .onChange(of: renameFocus) { _, f in if !f && renaming == t.id { commitRename(t) } }
                } else {
                    Text(t.title).font(.system(size: 14, weight: .medium)).lineLimit(1)
                        .foregroundStyle(looksDone ? Color.secondary : Color.primary)
                        .strikethrough(looksDone, color: .secondary)
                        .onTapGesture { startRename(t) }
                        .help("Click to rename")
                }
                meta(t)
            }
            Spacer(minLength: 8)
            if !t.isDone {
                Button { store.setFlag(t, !t.flagged) } label: {
                    Image(systemName: t.flagged ? "flag.fill" : "flag").font(.system(size: 11.5))
                        .foregroundStyle(t.flagged ? Color.white : Color.white.opacity(0.3))
                        .frame(width: 26, height: 26).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(t.flagged ? "Remove priority" : "Mark as priority")
                .accessibilityLabel(t.flagged ? "Remove priority from \(t.title)" : "Mark \(t.title) as priority")
                Button { dueFor = t.id } label: {
                    Text(t.due.map { TodoDate.nice($0) } ?? "+ date").lineLimit(1)
                        .font(.system(size: 12, weight: overdue ? .semibold : .medium))
                        .foregroundStyle(t.due == nil ? Color.white.opacity(0.4) : Color.white)
                        .padding(.horizontal, 10).frame(height: 24)
                        .background(Capsule().fill(Color.white.opacity(t.due == nil ? 0 : overdue ? 0.16 : 0.08)))
                        .overlay(Capsule().strokeBorder(Color.white.opacity(overdue ? 0.5 : 0)))
                }
                .buttonStyle(.plain)
                .help(overdue ? "Overdue · change the date" : t.due == nil ? "Add a due date" : "Change the date")
                .popover(isPresented: Binding(get: { dueFor == t.id }, set: { if !$0 { dueFor = nil } }), arrowEdge: .bottom) {
                    TodoDuePicker(value: t.due.map { SMTime.date($0) }, examDate: examDate) { d in store.setDue(t, d); dueFor = nil }
                }
                Button { store.focus(t) { busyWith = $0 } } label: {
                    Image(systemName: "play.fill").font(.system(size: 11)).frame(width: 28, height: 28)
                        .background(Circle().fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(.plain).help("Focus on this").accessibilityLabel("Focus on \(t.title)")
            }
            Menu { taskMenu(t) } label: { Image(systemName: "ellipsis").frame(width: 28, height: 28) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("More for \(t.title)")
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .contextMenu { taskMenu(t) }
        if openSteps.contains(t.id) { stepsList(t) }
        }
        .opacity(finishing && !t.isDone ? 0.55 : 1)
        .transition(.opacity)
    }

    @ViewBuilder private func meta(_ t: TDTask) -> some View {
        let files = t.files ?? []
        let parts = [filter == .all ? t.project : nil, store.unit(t.unit_id)?.title].compactMap { $0 }
        let steps = t.steps ?? []
        if !parts.isEmpty || !files.isEmpty || !steps.isEmpty || t.repeat != nil || t.from_session != nil {
            HStack(spacing: 4) {
                if !steps.isEmpty {
                    Button { withAnimation(anim) { if openSteps.contains(t.id) { openSteps.remove(t.id) } else { openSteps.insert(t.id) } } } label: {
                        HStack(spacing: 3) {
                            Image(systemName: openSteps.contains(t.id) ? "chevron.down" : "chevron.right").font(.system(size: 8, weight: .bold))
                            Text("\(steps.filter(\.done).count)/\(steps.count) steps")
                        }
                    }
                    .buttonStyle(.plain)
                    if !parts.isEmpty || t.repeat != nil { Text("·") }
                }
                if let r = t.repeat {
                    Label(r.label, systemImage: "repeat").labelStyle(.titleAndIcon)
                    if !parts.isEmpty { Text("·") }
                }
                if !parts.isEmpty { Text(parts.joined(separator: " · ")).lineLimit(1) }
                if let f = files.first {
                    if !parts.isEmpty { Text("·") }
                    Button { store.openSource(t) } label: {
                        Text((f as NSString).lastPathComponent + (files.count > 1 ? " +\(files.count - 1)" : "")).underline().lineLimit(1)
                    }
                    .buttonStyle(.plain).help(f)
                }
                if t.from_session != nil {
                    Text("·")
                    Button { store.openChat(t) } label: { Label("Claude chat", systemImage: "bubble.left").underline() }
                        .buttonStyle(.plain).help("Open the Claude chat that added this")
                }
            }
            .font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func taskMenu(_ t: TDTask) -> some View {
        if !t.isDone {
            Button("Focus on this") { store.focus(t) { busyWith = $0 } }
            Divider()
            if t.status == "doing" { Button("Move back to To do") { store.update(t, ["status": "todo"]) } }
            else { Button("Start (In progress)") { store.update(t, ["status": "doing"]) } }
        }
        Button(t.isDone ? "Mark not done" : "Mark done") { store.update(t, ["status": t.isDone ? "todo" : "done"]) }
        if !t.isDone {
            Button("Change date…") { dueFor = t.id }
            Button(t.flagged ? "Remove Priority" : "Mark as Priority") { store.setFlag(t, !t.flagged) }
            Button((t.steps ?? []).isEmpty ? "Add Steps" : (openSteps.contains(t.id) ? "Hide Steps" : "Show Steps")) {
                withAnimation(anim) { if openSteps.contains(t.id) { openSteps.remove(t.id) } else { openSteps.insert(t.id) } }
            }
            Menu("Repeat") {
                Button { store.setRepeat(t, nil) } label: { if t.repeat == nil { Label("Never", systemImage: "checkmark") } else { Text("Never") } }
                Divider()
                ForEach([("day", "Every day"), ("weekday", "Every weekday"), ("week", "Every week"), ("month", "Every month")], id: \.0) { e, name in
                    Button { store.setRepeat(t, TDRepeat(every: e, n: 1)) } label: {
                        if t.repeat?.every == e { Label(name, systemImage: "checkmark") } else { Text(name) }
                    }
                }
            }
        }
        Button("Rename…") { startRename(t) }
        if t.from_session != nil { Button("Open Claude Chat") { store.openChat(t) } }
        if !t.isDone { Button("Move to Ideas") { store.setKind(t, "idea") } }
        Button("Edit notes and files…") { editing = t }
        if let files = t.files, !files.isEmpty {
            Divider()
            Button("Open \((files[0] as NSString).lastPathComponent)") { store.openSource(t) }
            ForEach(files.dropFirst(), id: \.self) { f in Button("Open \((f as NSString).lastPathComponent)") { store.open(path: f) } }
        }
        if !store.projects.isEmpty {
            Divider()
            Menu("Project") {
                ForEach(store.projects) { p in
                    Button { store.setProject(t, t.project == p.name ? nil : p.name) } label: {
                        if t.project == p.name { Label(p.name, systemImage: "checkmark") } else { Text(p.name) }
                    }
                }
                if t.project != nil { Divider(); Button("No project") { store.setProject(t, nil) } }
            }
        }
        Divider()
        Button("Delete…", role: .destructive) { deleting = t }
    }

    /// A task's steps: tick them off, rename by clicking, add more at the bottom.
    private func stepsList(_ t: TDTask) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(t.steps ?? []) { st in
                HStack(spacing: 10) {
                    Button { store.setStep(t, st, done: !st.done) } label: {
                        Image(systemName: st.done ? "checkmark.square.fill" : "square").font(.system(size: 13))
                            .foregroundStyle(st.done ? Color.white : Color.white.opacity(0.45))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(st.done ? "Mark step \(st.title) not done" : "Mark step \(st.title) done")
                    Text(st.title).font(.system(size: 13)).foregroundStyle(st.done ? Color.secondary : Color.primary)
                        .strikethrough(st.done, color: .secondary)
                    Spacer()
                    Button { store.deleteStep(t, st) } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)) }
                        .buttonStyle(.plain).foregroundStyle(.tertiary).help("Remove step")
                }
                .padding(.vertical, 4)
            }
            HStack(spacing: 10) {
                Image(systemName: "plus").font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary).frame(width: 13)
                TextField("Add a step", text: Binding(get: { stepDraft[t.id] ?? "" }, set: { stepDraft[t.id] = $0 }))
                    .textFieldStyle(.plain).font(.system(size: 13))
                    .onSubmit { store.addStep(t, stepDraft[t.id] ?? ""); stepDraft[t.id] = "" }
            }
            .padding(.vertical, 4)
        }
        .padding(.leading, 60).padding(.bottom, 8)
        .transition(.opacity)
    }

    /// An idea's description: shown under it; click to write or change it (Return for a new line, ⌘Return or
    /// clicking away saves, Esc cancels).
    @ViewBuilder private func ideaNote(_ t: TDTask) -> some View {
        if noteFor == t.id {
            TextField("Describe the idea", text: $noteDraft, axis: .vertical)
                .textFieldStyle(.plain).font(.system(size: 13)).lineLimit(2...10)
                .focused($noteFocus)
                .onExitCommand { noteFor = nil }
                .onChange(of: noteFocus) { _, f in if !f && noteFor == t.id { saveNote(t) } }
                .background(Button("") { saveNote(t) }.keyboardShortcut(.return, modifiers: .command).opacity(0))
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.05)))
        } else if let n = t.notes, !n.isEmpty {
            Text(n).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(4).lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .onTapGesture { startNote(t) }
                .help("Click to edit")
        } else {
            Button("Add a description") { startNote(t) }
                .buttonStyle(.plain).font(.system(size: 12.5)).foregroundStyle(.tertiary)
        }
    }
    private func startNote(_ t: TDTask) {
        noteDraft = t.notes ?? ""; noteFor = t.id
        DispatchQueue.main.async { noteFocus = true }
    }
    private func saveNote(_ t: TDTask) {
        guard noteFor == t.id else { return }
        noteFor = nil
        let v = noteDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if v != (t.notes ?? "") { store.update(t, ["notes": v]) }
    }

    /// Ideas: no dates, no overdue. Write one down; make it a task when it's time.
    private var ideasCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "lightbulb").font(.system(size: 13)).foregroundStyle(.secondary)
                TextField("Write down an idea", text: $newIdea).textFieldStyle(.plain).font(.system(size: 14))
                    .onSubmit { store.addIdea(newIdea); newIdea = "" }
                Button("Add") { store.addIdea(newIdea); newIdea = "" }.buttonStyle(PillButtonStyle(prominent: true))
                    .disabled(newIdea.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(white: 0.03)))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.white.opacity(0.08)))
            SMCard {
                VStack(alignment: .leading, spacing: 0) {
                    if ideas.isEmpty {
                        Text("No ideas yet. Anything you might do someday goes here, away from your tasks.")
                            .font(.system(size: 13)).foregroundStyle(.secondary).padding(.vertical, 6)
                    }
                    ForEach(Array(ideas.enumerated()), id: \.element.id) { i, t in
                        if i > 0 { Divider() }
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: "lightbulb").font(.system(size: 12)).foregroundStyle(.tertiary).padding(.top, 2)
                            VStack(alignment: .leading, spacing: 4) {
                                if renaming == t.id {
                                    TextField("Idea", text: $draft).textFieldStyle(.plain).font(.system(size: 14, weight: .medium))
                                        .focused($renameFocus).onSubmit { commitRename(t) }.onExitCommand { renaming = nil }
                                } else {
                                    Text(t.title).font(.system(size: 14, weight: .medium)).lineLimit(2)
                                        .onTapGesture { startRename(t) }
                                }
                                ideaNote(t)
                            }
                            Spacer(minLength: 8)
                            Button("Make it a task") { store.setKind(t, "task") }.buttonStyle(PillButtonStyle())
                            Menu {
                                Button("Make It a Task") { store.setKind(t, "task") }
                                Button("Rename…") { startRename(t) }
                                if t.from_session != nil { Button("Open Claude Chat") { store.openChat(t) } }
                                Divider()
                                Button("Delete…", role: .destructive) { deleting = t }
                            } label: { Image(systemName: "ellipsis").frame(width: 28, height: 28) }
                                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        }
                        .padding(.vertical, 10)
                    }
                }
            }
        }
    }

    private func startRename(_ t: TDTask) {
        draft = t.title; renaming = t.id
        DispatchQueue.main.async { renameFocus = true }
    }
    private func commitRename(_ t: TDTask) {
        guard renaming == t.id else { return }
        let v = draft.trimmingCharacters(in: .whitespaces)
        renaming = nil
        if !v.isEmpty && v != t.title { store.update(t, ["title": v]) }
    }
}
