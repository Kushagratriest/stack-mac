import SwiftUI

/// Test a File Name: type a name, see where the sorter would put it and why. Same as the page's doTry (api "explain").
struct TryNameScreen: View {
    static let isReady = true

    struct Result: Codable { var name: String; var dest: String; var rule: String; var college: String? }

    @State private var name: String
    @State private var result: Result?
    @State private var message: String?
    @FocusState private var focused: Bool

    static let examples = ["TCS392 unit 4 notes.pdf", "Idioms worksheet 3.pdf", "WhatsApp Image 2026-12-06 at 10.01.22.jpeg",
                           "offpay_logo_dark.png", "Screenshot 2026-12-06 at 09.12.44.png", "Syllabus.pdf"]

    init(preview name: String = "", result: Result? = nil) { _name = State(initialValue: name); _result = State(initialValue: result) }

    var body: some View {
        SorterPage(title: "Test a File Name") {
            EmptyView()
        } content: {
            SMCard {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("Type a file name, e.g. TCS392 unit 3 notes.pdf", text: $name)
                            .textFieldStyle(.plain).focused($focused).autocorrectionDisabled()
                            .onExitCommand { name = "" }
                    }
                    .font(.system(size: 15))
                    .padding(.horizontal, 14).frame(height: 42)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(0.06)))
                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.white.opacity(0.08)))

                    SorterFlow(spacing: 6) {
                        ForEach(Self.examples, id: \.self) { e in
                            Button(e) { name = e }
                                .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(.secondary)
                                .padding(.horizontal, 10).frame(height: 24)
                                .background(Capsule().fill(Color.white.opacity(0.07)))
                                .contentShape(Capsule())
                        }
                    }

                    if let r = result, !name.trimmingCharacters(in: .whitespaces).isEmpty { outcome(r) }
                    else if let m = message { Text(m).font(.system(size: 13)).foregroundStyle(.secondary) }
                }
            }
        } bottom: { EmptyView() }
        .onAppear { focused = true }
        .task(id: name) {
            let n = name.trimmingCharacters(in: .whitespaces)
            guard !n.isEmpty else { result = nil; message = nil; return }
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            await explain(n)
        }
    }

    private func outcome(_ r: Result) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider().padding(.bottom, 6)
            HStack(spacing: 12) {
                SorterBadge(name: r.name, size: 36)
                Image(systemName: "arrow.right").foregroundStyle(.secondary)
                Text(Sorter.shortPath(r.dest)).font(.system(size: 17, weight: .semibold)).textSelection(.enabled)
            }
            Text(Sorter.shortWhy(r.rule)).font(.system(size: 13)).foregroundStyle(.secondary)
            if let c = Self.collegeNote(r) { Text(c).font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
        .accessibilityElement(children: .combine)
    }

    /// The page's college line: which words matched, or why it wasn't sure enough for ~/Clg.
    static func collegeNote(_ r: Result) -> String? {
        guard let c = r.college, !c.isEmpty else { return nil }
        var words: [String] = []
        if let open = c.firstIndex(of: "("), let close = c[open...].firstIndex(of: ")") {
            words = c[c.index(after: open)..<close].replacingOccurrences(of: "keyword:", with: "").components(separatedBy: ", ").filter { !$0.isEmpty }
        }
        if c.hasPrefix("not sure") || c.hasPrefix("too close") || c.hasPrefix("no matching") {
            return "Not confident enough to file it in ~/Clg\(words.isEmpty ? "" : " (only matched: \(words.joined(separator: ", ")))"), so it's sorted by type instead."
        }
        if r.rule.hasPrefix("college") { return "Matched words: \(words.joined(separator: ", "))" }
        return nil
    }

    private func explain(_ n: String) async {
        do {
            let raw = try await StackAPI.shared.call("explain", ["name": n])
            if let m = raw["message"] as? String, raw["result"] == nil { result = nil; message = m; return }
            let d = try JSONSerialization.data(withJSONObject: raw["result"] ?? [:])
            result = try JSONDecoder().decode(Result.self, from: d); message = nil
        } catch {
            result = nil; message = "Couldn't ask the sorter (\(error.localizedDescription))."
        }
    }
}

/// Wraps its children onto new lines, left to right (the example names).
struct SorterFlow: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for s in subviews {
            let z = s.sizeThatFits(.unspecified)
            if x > 0 && x + z.width > w { y += line + spacing; x = 0; line = 0 }
            x += z.width + spacing; line = max(line, z.height); widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + line)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, line: CGFloat = 0
        for s in subviews {
            let z = s.sizeThatFits(.unspecified)
            if x > bounds.minX && x + z.width > bounds.maxX { y += line + spacing; x = bounds.minX; line = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(z))
            x += z.width + spacing; line = max(line, z.height)
        }
    }
}
