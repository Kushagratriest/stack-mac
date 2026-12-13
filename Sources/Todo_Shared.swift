import SwiftUI
import WebKit

// Shared by the native To-do and Claude screens: the short message bar at the bottom (the page's toast,
// with an optional action such as Undo), page navigation, and date words.

/// A one-line message at the bottom of a screen, with an optional action ("Undo"). Goes away by itself.
final class StackBanner: ObservableObject {
    struct Message: Equatable {
        let id = UUID()
        var text: String
        var action: String?
        static func == (a: Message, b: Message) -> Bool { a.id == b.id }
    }
    @Published private(set) var current: Message?
    private var run: (() -> Void)?

    func show(_ text: String, action: String? = nil, seconds: Double? = nil, _ fn: (() -> Void)? = nil) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        let m = Message(text: t, action: fn == nil ? nil : action)
        current = m; run = fn
        let wait = seconds ?? (fn == nil ? 3.2 : 7)
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            if self?.current == m { self?.current = nil; self?.run = nil }
        }
    }
    func act() { let f = run; current = nil; run = nil; f?() }
    func dismiss() { current = nil; run = nil }
}

struct StackBannerView: View {
    @ObservedObject var banner: StackBanner
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        VStack {
            Spacer()
            if let m = banner.current {
                HStack(spacing: 14) {
                    Text(m.text).font(.system(size: 13)).lineLimit(2)
                    if let a = m.action {
                        Button(a) { banner.act() }.buttonStyle(.plain).font(.system(size: 13, weight: .semibold))
                    }
                }
                .padding(.horizontal, 18).frame(minHeight: 38)
                .background(Capsule().fill(Color(white: 0.12)))
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.1)))
                .shadow(color: .black.opacity(0.5), radius: 16, y: 6)
                .padding(.bottom, 22)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isStaticText)
            }
        }
        .frame(maxWidth: .infinity)
        .animation(reduceMotion ? .linear(duration: 0.12) : .snappy, value: banner.current)
    }
}

/// Switch the app to another page. The sidebar and route still follow the (hidden) web page, so this
/// asks the page to go there; it reports the route back to the window, which shows the right screen.
enum StackNav {
    static func go(_ route: String) { StackAPI.shared.go(route) }
}

/// Dates the way the page writes them ("Today, 6:00 PM", "Fri 12 Dec, 9:00 AM").
enum TodoDate {
    static func dayWord(_ d: Date) -> String? {
        let c = Calendar.current
        if c.isDateInToday(d) { return "Today" }
        if c.isDateInTomorrow(d) { return "Tomorrow" }
        if c.isDateInYesterday(d) { return "Yesterday" }
        return nil
    }
    static func nice(_ d: Date) -> String {
        let t = d.formatted(date: .omitted, time: .shortened)
        if let w = dayWord(d) { return "\(w), \(t)" }
        return "\(d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))), \(t)"
    }
    static func nice(_ iso: String?) -> String { iso.map { nice(SMTime.date($0)) } ?? "" }

    static func at(_ daysAhead: Int, _ h: Int, _ m: Int = 0) -> Date {
        let c = Calendar.current
        let d = c.date(byAdding: .day, value: daysAhead, to: Date()) ?? Date()
        return c.date(bySettingHour: h, minute: m, second: 0, of: d) ?? d
    }

    /// "... tomorrow 6pm", "by tonight", "mon 9am" in a task title -> (due, the title without it). Same rules as the page.
    static func parse(_ text: String) -> (date: Date, rest: String)? {
        let pattern = #"\b(?:by\s+|on\s+|at\s+)?(today|tonight|tomorrow|tmrw|tmr|mon(?:day)?|tue(?:s(?:day)?)?|wed(?:nesday)?|thu(?:rs(?:day)?)?|fri(?:day)?|sat(?:urday)?|sun(?:day)?)(?:\s+(?:at\s+)?(\d{1,2})(?::(\d{2}))?\s*(am|pm)?)?\b"#
        guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return nil }
        let ns = text as NSString
        guard let m = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
        func g(_ i: Int) -> String? { let r = m.range(at: i); return r.location == NSNotFound ? nil : ns.substring(with: r) }
        let w = (g(1) ?? "").lowercased()
        let c = Calendar.current
        var day = Date()
        if ["tomorrow", "tmrw", "tmr"].contains(w) { day = c.date(byAdding: .day, value: 1, to: day) ?? day }
        else if w != "today" && w != "tonight" {
            let names = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]
            if let idx = names.firstIndex(of: String(w.prefix(3))) {
                var add = (idx - (c.component(.weekday, from: day) - 1) + 7) % 7
                if add == 0 { add = 7 }
                day = c.date(byAdding: .day, value: add, to: day) ?? day
            }
        }
        var h = w == "tonight" ? 21 : 18, mi = 0
        if let hs = g(2), let hv = Int(hs) {
            h = hv; mi = Int(g(3) ?? "0") ?? 0
            if let ap = g(4)?.lowercased() { h = h % 12 + (ap == "pm" ? 12 : 0) } else if h < 8 { h += 12 }
        }
        guard h < 24, mi < 60, let d = c.date(bySettingHour: h, minute: mi, second: 0, of: day) else { return nil }
        var rest = ns.replacingCharacters(in: m.range, with: "")
        rest = rest.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
        rest = rest.replacingOccurrences(of: #"\s+(by|on|at)$"#, with: "", options: [.regularExpression, .caseInsensitive])
        return (d, rest.trimmingCharacters(in: .whitespaces))
    }

    static func ago(_ ts: Double) -> String {
        let s = max(0, Date().timeIntervalSince1970 - ts)
        return s < 60 ? "just now" : s < 3600 ? "\(Int(s / 60)) min ago" : s < 86400 ? "\(Int(s / 3600)) h ago" : "\(Int(s / 86400)) d ago"
    }
}

func stackPlural(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }
