import SwiftUI
import UniformTypeIdentifiers

/// Everything about one task in one place: title, notes, due, project, unit, status, files.
/// Opened from a row's ⋯ menu ("Edit…") or by double-clicking the row. Escape cancels.
struct TodoEditor: View {
    @ObservedObject var store: TodoStore
    let task: TDTask
    var close: () -> Void

    @State private var title: String
    @State private var notes: String
    @State private var due: Date?
    @State private var project: String?
    @State private var unitID: String?
    @State private var status: String
    @State private var files: [String]
    @State private var picking = false
    @State private var importing = false
    @State private var newProject = false
    @State private var projectName = ""
    @State private var confirmDelete = false

    init(store: TodoStore, task: TDTask, close: @escaping () -> Void) {
        self.store = store; self.task = task; self.close = close
        _title = State(initialValue: task.title)
        _notes = State(initialValue: task.notes ?? "")
        _due = State(initialValue: task.due.map { SMTime.date($0) })
        _project = State(initialValue: task.project)
        _unitID = State(initialValue: task.unit_id)
        _status = State(initialValue: task.status)
        _files = State(initialValue: task.files ?? [])
    }

    private var exam: TDExam? {
        if let id = task.exam_id, let e = store.state?.exams?.first(where: { $0.id == id }) { return e }
        return store.exam
    }
    private var projectNames: [String] {
        var n = store.projects.map(\.name)
        if let p = project, !n.contains(p) { n.append(p) }
        return n
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            TextField("Task", text: $title, axis: .vertical)
                .textFieldStyle(.plain).font(.system(size: 18, weight: .semibold)).lineLimit(1...3)

            PillToggle(selection: $status, options: [("todo", "To do"), ("doing", "In progress"), ("done", "Done")])

            field("Due") {
                Button(due.map { TodoDate.nice($0) } ?? "Add a date") { picking = true }
                    .buttonStyle(PillButtonStyle())
                    .popover(isPresented: $picking, arrowEdge: .bottom) {
                        TodoDuePicker(value: due, examDate: store.exam.map { SMTime.date($0.date) }) { d in due = d; picking = false }
                    }
            }
            field("Project") {
                Menu {
                    Button("None") { project = nil }
                    if !projectNames.isEmpty { Divider() }
                    ForEach(projectNames, id: \.self) { p in
                        Button { project = p } label: { if project == p { Label(p, systemImage: "checkmark") } else { Text(p) } }
                    }
                    Divider()
                    Button("New project…") { projectName = ""; newProject = true }
                } label: { Text(project ?? "None") }
                .menuStyle(.borderlessButton).fixedSize()
            }
            if let e = exam, !e.units.isEmpty {
                field("Unit") {
                    Menu {
                        Button("No unit") { unitID = nil }
                        Divider()
                        ForEach(e.units) { u in
                            Button { unitID = u.id } label: { if unitID == u.id { Label(u.title, systemImage: "checkmark") } else { Text(u.title) } }
                        }
                    } label: { Text(store.unit(unitID)?.title ?? "No unit").lineLimit(1) }
                    .menuStyle(.borderlessButton).fixedSize()
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Notes").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                TextEditor(text: $notes)
                    .font(.system(size: 13)).scrollContentBackground(.hidden)
                    .padding(8).frame(height: 96)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.05)))
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Files").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                    Spacer()
                    Button { importing = true } label: { Label("Attach", systemImage: "paperclip") }.buttonStyle(PillButtonStyle())
                }
                if files.isEmpty {
                    Text("None attached.").font(.system(size: 12.5)).foregroundStyle(.secondary)
                }
                ForEach(files, id: \.self) { f in
                    HStack(spacing: 10) {
                        Image(systemName: "doc").foregroundStyle(.secondary)
                        Button((f as NSString).lastPathComponent) { store.open(path: f) }
                            .buttonStyle(.plain).lineLimit(1).truncationMode(.middle).help(f)
                        Spacer()
                        Button { files.removeAll { $0 == f } } label: { Image(systemName: "xmark").frame(width: 22, height: 22) }
                            .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Remove \((f as NSString).lastPathComponent)")
                    }.font(.system(size: 13))
                }
            }

            HStack {
                Button("Delete…", role: .destructive) { confirmDelete = true }.buttonStyle(PillButtonStyle())
                Spacer()
                Button("Cancel", action: close).buttonStyle(PillButtonStyle()).keyboardShortcut(.cancelAction)
                Button("Save", action: save).buttonStyle(PillButtonStyle(prominent: true)).keyboardShortcut(.defaultAction)
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 460)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: true) { r in
            if case .success(let urls) = r { for u in urls where !files.contains(u.path) { files.append(u.path) } }
        }
        .alert("New project", isPresented: $newProject) {
            TextField("Name", text: $projectName)
            Button("Add") { let n = projectName.trimmingCharacters(in: .whitespaces); if !n.isEmpty { project = String(n.prefix(60)) } }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete “\(task.title)”?", isPresented: $confirmDelete) {
            Button("Delete task", role: .destructive) { store.delete(task); close() }
        } message: { Text("This can't be undone.") }
    }

    private func field<C: View>(_ label: String, @ViewBuilder _ c: () -> C) -> some View {
        HStack(spacing: 12) {
            Text(label).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).frame(width: 64, alignment: .leading)
            c()
            Spacer(minLength: 0)
        }
    }

    private func save() {
        var f: [String: Any] = ["task_id": task.id]
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if t != task.title { f["title"] = t }
        if notes.trimmingCharacters(in: .whitespacesAndNewlines) != (task.notes ?? "") { f["notes"] = notes }
        let newDue = due.map { SMTime.iso($0) }
        if newDue != task.due.map({ String($0.prefix(16)) }) { f["due"] = newDue ?? NSNull() }
        if project != task.project { f["project"] = project ?? NSNull() }
        if unitID != task.unit_id {
            f["unit_id"] = unitID ?? NSNull()
            if unitID != nil, task.exam_id == nil, let e = exam { f["exam_id"] = e.id }
        }
        if status != task.status { f["status"] = status }
        let added = files.filter { !(task.files ?? []).contains($0) }
        let removed = (task.files ?? []).filter { !files.contains($0) }
        Task {
            if f.count > 1 { await store.study("update_task", f) }
            for p in added { await store.study("attach_file", ["task_id": task.id, "path": p]) }
            for p in removed { await store.study("detach_file", ["task_id": task.id, "path": p]) }
        }
        close()
    }
}
