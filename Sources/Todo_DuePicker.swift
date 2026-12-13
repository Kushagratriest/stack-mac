import SwiftUI

/// Pick a due date and time: quick choices, a month, a few times or an exact one, Clear and Done.
/// The page's picker, in black and white (the system calendar would draw its selection in blue).
struct TodoDuePicker: View {
    let examDate: Date?
    var allowClear = true
    var done: (Date?) -> Void
    @State private var sel: Date?
    @State private var month: Date
    @State private var exact = ""
    @FocusState private var exactFocus: Bool

    init(value: Date?, examDate: Date?, allowClear: Bool = true, done: @escaping (Date?) -> Void) {
        self.examDate = examDate; self.allowClear = allowClear; self.done = done
        _sel = State(initialValue: value)
        let c = Calendar.current
        _month = State(initialValue: c.date(from: c.dateComponents([.year, .month], from: value ?? Date())) ?? Date())
        _exact = State(initialValue: value.map { Self.hhmm($0) } ?? "")
    }

    private static func hhmm(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute], from: d)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    private var quick: [(String, Date, String)] {
        var out: [(String, Date, String)] = []
        let h = Calendar.current.component(.hour, from: Date())
        if h < 17 { out.append(("Today", TodoDate.at(0, 18), "6 PM")) }
        if h < 21 { out.append(("Tonight", TodoDate.at(0, 22), "10 PM")) }
        out.append(("Tomorrow", TodoDate.at(1, 9), "9 AM"))
        out.append(("Tomorrow eve", TodoDate.at(1, 18), "6 PM"))
        if let ex = examDate, let d = Calendar.current.date(byAdding: .day, value: -1, to: ex),
           let b = Calendar.current.date(bySettingHour: 21, minute: 0, second: 0, of: d), b > Date() {
            out.append(("Before exam", b, b.formatted(.dateTime.weekday(.abbreviated)) + " 9 PM"))
        }
        return Array(out.prefix(5))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 6) {
                ForEach(quick, id: \.0) { label, d, hint in
                    Button { done(d) } label: {
                        VStack(spacing: 1) {
                            Text(label).font(.system(size: 12, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.75)
                            Text(hint).font(.system(size: 10.5)).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.08)))
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
            calendar
            HStack(spacing: 6) {
                ForEach([(9, "9 AM"), (12, "12 PM"), (15, "3 PM"), (18, "6 PM"), (21, "9 PM")], id: \.0) { h, l in
                    let on = sel.map { Calendar.current.component(.hour, from: $0) == h && Calendar.current.component(.minute, from: $0) == 0 } ?? false
                    Button(l) { setTime(h, 0) }
                        .buttonStyle(TodoChipStyle(on: on)).fixedSize()
                }
                TextField("hh:mm", text: $exact)
                    .textFieldStyle(.plain).font(.system(size: 12).monospacedDigit())
                    .multilineTextAlignment(.center)
                    .frame(height: 26).frame(maxWidth: .infinity)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.06)))
                    .focused($exactFocus)
                    .onSubmit(applyExact)
                    .onChange(of: exactFocus) { _, f in if !f { applyExact() } }
                    .help("Exact time (24h or 7:30 pm)")
            }
            HStack(spacing: 8) {
                Text(sel.map { TodoDate.nice($0) } ?? "Pick a day").font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer()
                if allowClear { Button("Clear") { done(nil) }.buttonStyle(PillButtonStyle()) }
                Button("Done") { applyExact(); done(sel) }.buttonStyle(PillButtonStyle(prominent: true))
                    .keyboardShortcut(.defaultAction).disabled(sel == nil)
            }
        }
        .padding(16)
        .frame(width: 390)
    }

    private var calendar: some View {
        let c = Calendar.current
        let first = month
        let startDow = (c.component(.weekday, from: first) + 5) % 7          // Monday first
        let today = c.startOfDay(for: Date())
        return VStack(spacing: 6) {
            HStack {
                Text(month.formatted(.dateTime.month(.wide).year())).font(.system(size: 13, weight: .semibold))
                Spacer()
                Button { shift(-1) } label: { Image(systemName: "chevron.left").frame(width: 24, height: 24) }
                    .buttonStyle(.plain).accessibilityLabel("Previous month")
                Button { shift(1) } label: { Image(systemName: "chevron.right").frame(width: 24, height: 24) }
                    .buttonStyle(.plain).accessibilityLabel("Next month")
            }
            let cols = Array(repeating: GridItem(.flexible(), spacing: 2), count: 7)
            LazyVGrid(columns: cols, spacing: 2) {
                ForEach(["Mo", "Tu", "We", "Th", "Fr", "Sa", "Su"], id: \.self) {
                    Text($0).font(.system(size: 10.5)).foregroundStyle(.tertiary).frame(height: 18)
                }
                ForEach(0..<42, id: \.self) { i in
                    let d = c.date(byAdding: .day, value: i - startDow, to: first) ?? first
                    let inMonth = c.isDate(d, equalTo: first, toGranularity: .month)
                    let isSel = sel.map { c.isDate($0, inSameDayAs: d) } ?? false
                    let isExam = examDate.map { c.isDate($0, inSameDayAs: d) } ?? false
                    Button { pick(d) } label: {
                        Text("\(c.component(.day, from: d))")
                            .font(.system(size: 12, weight: c.isDateInToday(d) ? .bold : .regular).monospacedDigit())
                            .foregroundStyle(isSel ? Color.black : (!inMonth || d < today) ? Color.white.opacity(0.3) : Color.white)
                            .frame(maxWidth: .infinity).frame(height: 26)
                            .background(Circle().fill(isSel ? Color.white : Color.clear).frame(width: 26, height: 26))
                            .overlay(Circle().strokeBorder(Color.white.opacity(isExam && !isSel ? 0.6 : 0), style: StrokeStyle(lineWidth: 1, dash: [2, 2])).frame(width: 26, height: 26))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(isExam ? "Exam day" : "")
                    .accessibilityLabel(d.formatted(date: .complete, time: .omitted) + (isExam ? ", exam day" : ""))
                    .accessibilityAddTraits(isSel ? .isSelected : [])
                }
            }
        }
    }

    private func shift(_ n: Int) { month = Calendar.current.date(byAdding: .month, value: n, to: month) ?? month }
    private func pick(_ d: Date) {
        let c = Calendar.current
        let h = sel.map { c.component(.hour, from: $0) } ?? 18, m = sel.map { c.component(.minute, from: $0) } ?? 0
        sel = c.date(bySettingHour: h, minute: m, second: 0, of: d)
        if let s = sel { exact = Self.hhmm(s); month = c.date(from: c.dateComponents([.year, .month], from: s)) ?? month }
    }
    private func setTime(_ h: Int, _ m: Int) {
        let base = sel ?? Date()
        sel = Calendar.current.date(bySettingHour: h, minute: m, second: 0, of: base)
        if let s = sel { exact = Self.hhmm(s) }
    }
    private func applyExact() {
        let v = exact.trimmingCharacters(in: .whitespaces)
        guard !v.isEmpty, let re = try? NSRegularExpression(pattern: #"^(\d{1,2})[:.]?(\d{2})?\s*(am|pm)?$"#, options: .caseInsensitive),
              let m = re.firstMatch(in: v, range: NSRange(v.startIndex..., in: v)) else { return }
        func g(_ i: Int) -> String? { Range(m.range(at: i), in: v).map { String(v[$0]) } }
        guard var h = Int(g(1) ?? "") else { return }
        let mi = Int(g(2) ?? "0") ?? 0
        if let ap = g(3)?.lowercased() { h = h % 12 + (ap == "pm" ? 12 : 0) }
        guard h <= 23, mi <= 59 else { return }
        setTime(h, mi)
    }
}

/// Small choice chip (times in the picker): the chosen one is white.
struct TodoChipStyle: ButtonStyle {
    var on = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 9).frame(height: 26)
            .foregroundStyle(on ? Color.black : Color.white)
            .background(Capsule().fill(on ? Color.white : Color.white.opacity(0.08)))
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(Capsule())
    }
}
