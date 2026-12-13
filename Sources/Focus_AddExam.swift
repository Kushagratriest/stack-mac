import SwiftUI
import UniformTypeIdentifiers

// MARK: - Add exam: code -> scan (syllabus, notes, past papers) -> date -> exam + plan.
// The same steps and engine calls as the page's dialog (exam_setup scan / create).

struct AXSubject: Codable { var code: String?; var title: String? }
struct AXUnit: Codable { var title: String; var topics: [String]? }
struct AXFile: Codable { var path: String; var name: String; var kind: String?; var `where`: String? }
struct AXScan: Codable {
    var state: String?; var reading: [String]?; var subject: AXSubject?; var units: [AXUnit]?
    var source: String?; var candidates: [AXSubject]?; var searched: [String]?
    var folder: String?; var folder_h: String?; var files: [AXFile]?; var message: String?
}

enum AXStep { case code, scanning, review, date, saving }

struct AddExamSheet: View {
    var onAdded: () -> Void = {}
    @Environment(\.dismiss) private var dismiss

    @State private var step: AXStep
    @State private var query: String
    @State private var scan: AXScan?
    @State private var status = "Checking your syllabus…"
    @State private var err: String?
    @State private var paths: [String] = []
    @State private var offU: Set<Int> = []          // unticked units / files
    @State private var offF: Set<Int> = []
    @State private var useFolder = true
    @State private var when: Date
    @State private var importing = false
    @State private var token = 0
    @FocusState private var queryFocused: Bool

    init(step: AXStep = .code, query: String = "", scan: AXScan? = nil, onAdded: @escaping () -> Void = {}) {
        _step = State(initialValue: step); _query = State(initialValue: query); _scan = State(initialValue: scan)
        self.onAdded = onAdded
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Date()) ?? Date()
        _when = State(initialValue: Calendar.current.date(bySettingHour: 10, minute: 0, second: 0, of: tomorrow) ?? tomorrow)
    }

    private var subjectName: String {
        let s = scan?.subject
        let t = (s?.title ?? "").isEmpty ? (s?.code ?? "") : (s?.title ?? "")
        return t.isEmpty ? query : t
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            content
            if let e = err {
                Text(e).font(.system(size: 13)).foregroundStyle(.primary)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.25)))
                    .accessibilityAddTraits(.isStaticText)
            }
            footer
        }
        .padding(24)
        .frame(width: 500)
        .tint(.white)
        .preferredColorScheme(.dark)
        .background { Button("", action: close).keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true) }   // Escape
        .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf], allowsMultipleSelection: true) { r in
            if case .success(let urls) = r, !urls.isEmpty { runScan(query, add: urls.map(\.path)) }
        }
        .onAppear { if step == .code { DispatchQueue.main.async { queryFocused = true } } }
        .onDisappear { token += 1 }
    }

    // MARK: steps
    @ViewBuilder private var content: some View {
        switch step {
        case .code:
            heading("Add exam")
            TextField("Exam code or subject", text: $query, prompt: Text("Exam code or subject, e.g. TCS307 or DBMS"))
                .textFieldStyle(.plain).font(.system(size: 15))
                .padding(.horizontal, 12).frame(height: 36)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.07)))
                .focused($queryFocused)
                .onSubmit(next)
                .accessibilityLabel("Exam code or subject")
        case .scanning:
            heading("Looking for \(query)")
            if err == nil {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(status).font(.system(size: 13)).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        case .review:
            review
        case .date:
            heading("When is the exam?")
            Text(subjectName).font(.system(size: 13)).foregroundStyle(.secondary).padding(.top, -10)
            HStack(spacing: 14) {
                DatePicker("Date", selection: $when, in: Calendar.current.startOfDay(for: Date())..., displayedComponents: .date)
                DatePicker("Starts at", selection: $when, displayedComponents: .hourAndMinute)
            }
            .datePickerStyle(.field)
            .onChange(of: when) { _, _ in err = nil }
        case .saving:
            heading(err == nil ? "Adding \(subjectName)" : "Couldn't add the exam")
            if err == nil {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Building your plan…").font(.system(size: 13)).foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder private var review: some View {
        let r = scan ?? AXScan()
        let sj = r.subject
        let dym = (r.candidates ?? []).filter { sj == nil || $0.code != sj?.code }
        let hasLists = !(r.units ?? []).isEmpty || !(r.files ?? []).isEmpty || r.folder != nil
        VStack(alignment: .leading, spacing: 4) {
            heading(sj.map { ($0.title ?? "").isEmpty ? ($0.code ?? query) : $0.title! } ?? "Couldn't find “\(query)”")
            Text(sj != nil
                 ? [sj?.code, r.source.map { "from \($0)" }].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                 : "Not in \((r.searched ?? []).isEmpty ? "any syllabus on this Mac" : (r.searched ?? []).joined(separator: ", "))")
                .font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(2)
        }
        if !dym.isEmpty {
            AXFlow(spacing: 6) {
                Text(sj == nil ? "Did you mean" : "Not this one?").font(.system(size: 13)).foregroundStyle(.secondary).frame(height: 32)
                ForEach(Array(dym.enumerated()), id: \.offset) { _, c in
                    Button([c.title, c.code].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")) {
                        runScan((c.code ?? "").isEmpty ? (c.title ?? query) : c.code!)
                    }
                    .buttonStyle(PillButtonStyle())
                }
            }
        }
        if hasLists {
            if (r.units ?? []).count + (r.files ?? []).count + (r.folder == nil ? 0 : 1) > 7 {   // scrolls only when long
                ScrollView { checklists(r) }.frame(height: 340)
            } else {
                checklists(r)
            }
        } else if sj != nil {
            Text("No units found. You can add them after.").font(.system(size: 13)).foregroundStyle(.secondary)
        }
    }

    private func checklists(_ r: AXScan) -> some View {
        let units = r.units ?? [], files = r.files ?? []
        return VStack(alignment: .leading, spacing: 0) {
            if !units.isEmpty {
                section("Units", units.count)
                ForEach(Array(units.enumerated()), id: \.offset) { i, u in
                    checkRow(on: !offU.contains(i), title: u.title, detail: (u.topics ?? []).prefix(6).joined(separator: " · ")) { toggle(&offU, i) }
                }
            }
            if !files.isEmpty || r.folder != nil {
                section("Found on your Mac", files.count).padding(.top, units.isEmpty ? 0 : 14)
                if r.folder != nil {
                    checkRow(on: useFolder, title: r.folder_h ?? r.folder ?? "", detail: "Subject folder") { useFolder.toggle() }
                }
                ForEach(Array(files.enumerated()), id: \.offset) { i, f in
                    checkRow(on: !offF.contains(i), title: f.name, detail: [f.kind, f.where].compactMap { $0 }.joined(separator: " · ")) { toggle(&offF, i) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var footer: some View {
        HStack(spacing: 8) {
            if step == .review { Button("Add files…") { importing = true }.buttonStyle(PillButtonStyle()) }
            Spacer()
            switch step {
            case .code:
                Button("Cancel", action: close).buttonStyle(PillButtonStyle())
                Button("Continue", action: next).buttonStyle(PillButtonStyle(prominent: true)).keyboardShortcut(.defaultAction)
            case .scanning:
                if err != nil {
                    Button("Back", action: back).buttonStyle(PillButtonStyle())
                    Button("Try again") { runScan(query) }.buttonStyle(PillButtonStyle(prominent: true)).keyboardShortcut(.defaultAction)
                }
                Button("Cancel", action: close).buttonStyle(PillButtonStyle())
            case .review:
                Button("Back", action: back).buttonStyle(PillButtonStyle())
                Button(scan?.subject == nil ? "Continue without units" : "Continue", action: next)
                    .buttonStyle(PillButtonStyle(prominent: true)).keyboardShortcut(.defaultAction)
            case .date:
                Button("Back", action: back).buttonStyle(PillButtonStyle())
                Button("Add exam", action: next).buttonStyle(PillButtonStyle(prominent: true)).keyboardShortcut(.defaultAction)
            case .saving:
                if err != nil { Button("Back", action: back).buttonStyle(PillButtonStyle()) }
                Button(err == nil ? "Cancel" : "Close", action: close).buttonStyle(PillButtonStyle())
            }
        }
    }

    // MARK: pieces
    private func heading(_ s: String) -> some View {
        Text(s).font(.system(size: 20, weight: .semibold)).lineLimit(2).accessibilityAddTraits(.isHeader)
    }
    private func section(_ title: String, _ n: Int) -> some View {
        Text(n > 0 ? "\(title) · \(n)" : title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).padding(.bottom, 4)
    }
    private func checkRow(on: Bool, title: String, detail: String, toggle: @escaping () -> Void) -> some View {
        Button(action: toggle) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: on ? "checkmark.square.fill" : "square").font(.system(size: 14))
                    .foregroundStyle(on ? Color.white : Color.white.opacity(0.4))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13.5)).foregroundStyle(on ? .primary : .secondary).lineLimit(1)
                    if !detail.isEmpty { Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 6).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
    private func toggle(_ s: inout Set<Int>, _ i: Int) { if s.contains(i) { s.remove(i) } else { s.insert(i) } }

    // MARK: flow
    private func close() { token += 1; dismiss() }

    private func next() {
        switch step {
        case .code:
            let q = query.trimmingCharacters(in: .whitespaces)
            if q.isEmpty { err = "Type the exam code (like TCS307) or the subject."; queryFocused = true; return }
            runScan(q)
        case .review:
            err = nil; step = .date
        case .date:
            if when < Date() { err = "That's already past. Pick when the exam starts."; return }
            save()
        default: break
        }
    }
    private func back() {
        token += 1; err = nil
        switch step {
        case .date: step = .review
        case .saving: step = .date
        default: step = .code; DispatchQueue.main.async { queryFocused = true }
        }
    }

    private func call(_ body: [String: Any]) async -> AXScan {
        do {
            let raw = try await StackAPI.shared.call("exam_setup", body)
            return (try? JSONDecoder().decode(AXScan.self, from: JSONSerialization.data(withJSONObject: raw))) ?? AXScan(message: raw["message"] as? String ?? "Stack couldn't read the answer.")
        } catch {
            return AXScan(message: "Stack's helper didn't answer. Check that Stack is running and try again.")
        }
    }

    /// Scan for the subject; asks again every 2.5 s while a syllabus is still being read.
    private func runScan(_ q: String, add: [String] = []) {
        token += 1
        let tok = token
        query = q; scan = nil; err = nil; status = "Checking your syllabus…"
        for p in add where !paths.contains(p) { paths.append(p) }
        offU = []; offF = []; useFolder = true
        step = .scanning
        let ps = paths
        Task {
            while true {
                let r = await call(["op": "scan", "query": q, "paths": ps])
                guard tok == token else { return }                  // cancelled or restarted
                if let m = r.message, !m.isEmpty { err = m; return }
                if r.state == "reading" {
                    status = "Reading \((r.reading ?? []).joined(separator: ", ")). Scanned pages take a minute or two."
                    try? await Task.sleep(for: .seconds(2.5))
                    guard tok == token else { return }
                    continue
                }
                scan = r; step = .review
                return
            }
        }
    }

    private func save() {
        let r = scan ?? AXScan()
        let units = (r.units ?? []).enumerated().filter { !offU.contains($0.offset) }
            .map { ["title": $0.element.title, "topics": $0.element.topics ?? []] as [String: Any] }
        let sources = (r.files ?? []).enumerated().filter { !offF.contains($0.offset) }.map(\.element.path)
        let body: [String: Any] = ["op": "create", "subject": subjectName, "code": r.subject?.code ?? "",
                                   "date": SMTime.iso(when), "units": units, "sources": sources,
                                   "folder": (r.folder != nil && useFolder) ? r.folder! : ""]
        token += 1
        let tok = token
        err = nil; step = .saving
        Task {
            do {
                let res = try await StackAPI.shared.call("exam_setup", body)
                guard tok == token else { return }
                if res["exam_id"] == nil { err = res["message"] as? String ?? "Couldn't add the exam."; return }
                onAdded(); dismiss()
            } catch {
                guard tok == token else { return }
                err = "Stack's helper didn't answer. Check that Stack is running and try again."
            }
        }
    }
}

/// Lays pills out in rows, wrapping when a row is full.
struct AXFlow: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? 480
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, maxX: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > 0 && x + sz.width > w { x = 0; y += row + spacing; row = 0 }
            x += sz.width + spacing; row = max(row, sz.height); maxX = max(maxX, x - spacing)
        }
        return CGSize(width: min(w, maxX), height: y + row)
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = b.minX, y = b.minY, row: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > b.minX && x + sz.width > b.maxX { x = b.minX; y += row + spacing; row = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing; row = max(row, sz.height)
        }
    }
}
