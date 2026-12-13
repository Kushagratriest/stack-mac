import Cocoa
import SwiftUI
import WebKit

// MARK: - Sorter screens: shared pieces (Organizer, Summary, Needs Your OK, Tidy Up, Activity, Test a File Name)
// Same data and actions as the page (ui.html): api "state", "groups", "inbox" and their act_* in sorter_app.py.

// MARK: Data

struct SorterStatus: Codable { var agent: Bool; var paused: Bool; var downloads: String? }
struct SorterSuggestion: Codable, Identifiable, Hashable {
    var id: String; var kind: String; var name: String; var path: String?; var folder: String; var reason: String
    var size: Int64; var size_h: String
}
struct SorterTidyMove: Codable, Identifiable, Hashable {
    var id: String; var name: String; var path: String?; var from: String; var to: String; var why: String
}
struct SorterActivity: Codable, Identifiable, Hashable {
    var id: String; var t: String; var action: String; var name: String; var path: String?
    var from: String; var to: String?; var why: String?; var undone: Bool?; var can_undo: Bool?
}
struct SorterState: Codable {
    var status: SorterStatus; var suggestions: [SorterSuggestion]; var tidy: [SorterTidyMove]; var activity: [SorterActivity]
}

/// What an action said back: the engine's message, and how many files it moved (for Undo).
struct SorterResult { var message: String; var moved: Int }

enum Sorter {
    static func state() async throws -> SorterState { try await StackAPI.shared.call("state", as: SorterState.self) }

    /// Runs an action that changes data, then tells everything else to reload.
    @discardableResult
    static func act(_ name: String, _ body: [String: Any] = [:]) async -> SorterResult {
        do {
            let r = try await StackAPI.shared.call(name, body)
            StackAPI.shared.changed()
            return SorterResult(message: r["message"] as? String ?? "", moved: r["moved"] as? Int ?? 0)
        } catch {
            return SorterResult(message: error.localizedDescription, moved: 0)
        }
    }

    /// A move by Organizer ids. The engine keeps one list of the ids it last showed ("groups" and "inbox" share it, and the
    /// hidden page may load "groups" too), so if nothing moved, read the list again and try once more.
    static func move(_ name: String, _ body: [String: Any], reread: () async -> Void) async -> SorterResult {
        let r = await act(name, body)
        guard r.moved == 0, r.message == "Nothing to move." else { return r }
        await reread()
        return await act(name, body)
    }

    /// Opens things (Finder, Quick Look); changes nothing, so no reload.
    static func open(_ name: String, _ body: [String: Any] = [:]) async -> String {
        do { return try await StackAPI.shared.call(name, body)["message"] as? String ?? "" }
        catch { return error.localizedDescription }
    }

    // ---- the page's text helpers, same rules ----

    static func size(_ n: Int64) -> String {
        let u = ["B", "KB", "MB", "GB"]; var v = Double(n); var i = 0
        while v >= 1024 && i < 3 { v /= 1024; i += 1 }
        return (i < 2 ? String(Int(v.rounded())) : String(format: "%.1f", v)) + " " + u[i]
    }
    static func plural(_ n: Int, _ w: String) -> String { "\(n) \(w)\(n == 1 ? "" : "s")" }
    static func shortPath(_ p: String?) -> String {
        var s = p ?? ""
        if s.hasPrefix("~/Downloads/") { s.removeFirst("~/Downloads/".count) }
        else if s == "~/Downloads" { s = "Downloads" }
        return s
    }
    static func ext(_ name: String) -> String {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return "" }
        let e = name[name.index(after: dot)...]
        return e.count <= 5 && e.allSatisfy({ $0.isLetter || $0.isNumber }) ? e.lowercased() : ""
    }
    static func shortWhy(_ w: String?) -> String {
        let w = w ?? ""
        func after(_ p: String) -> String { String(w.dropFirst(p.count)).trimmingCharacters(in: .whitespaces) }
        if w.hasPrefix("approved in app:") {
            return w.range(of: "duplicate|same contents", options: [.regularExpression, .caseInsensitive]) != nil ? "Duplicate, approved by you" : "Approved by you"
        }
        if w.hasPrefix("college subject:") { return "Matched college subject · " + after("college subject:").replacingOccurrences(of: "=.*$", with: "", options: .regularExpression) }
        if w.hasPrefix("name pattern:") { return "Recognised by name · " + after("name pattern:") }
        if w.hasPrefix("downloaded from:") { return "Downloaded from " + after("downloaded from:") }
        if w.hasPrefix("project ") { return "Project keyword · " + after("project ") }
        if w.hasPrefix("file type") { return "By file type" }
        if w.hasPrefix("moved in Organizer") { return "You moved it in Organizer" }
        return w.replacingOccurrences(of: " \\(.*$", with: "", options: .regularExpression)
    }
    static func midTrunc(_ n: String, _ max: Int = 70) -> String {
        guard n.count > max else { return n }
        return String(n.prefix(Int((Double(max) * 0.6).rounded(.up)))) + "…" + String(n.suffix(Int(Double(max) * 0.4)))
    }

    static let stamp: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH:mm:ss"; return f }()
    static func date(_ t: String) -> Date? { stamp.date(from: String(t.prefix(19))) }
    static func dayLabel(_ day: String) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        guard let d = f.date(from: day) else { return day }
        if Calendar.current.isDateInToday(d) { return "Today" }
        if Calendar.current.isDateInYesterday(d) { return "Yesterday" }
        return d.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
    }
}

// MARK: - Going to another page (same as clicking it in the sidebar)

enum SorterNav {
    static func go(_ route: String) { StackAPI.shared.go(route) }
}

// MARK: - Layout

/// The sorter pages' frame: like Study mode (scroll, centred column, the same margins).
struct SorterPage<Trailing: View, Content: View, Bottom: View>: View {
    let title: String
    var subtitle: String? = nil
    var maxWidth: CGFloat = 760
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content
    @ViewBuilder var bottom: Bottom

    @Environment(\.sorterFlat) private var flat

    var body: some View {
        if flat { column.frame(maxHeight: .infinity, alignment: .top).safeAreaInset(edge: .bottom, spacing: 0) { bottom } }
        else { ScrollView { column }.safeAreaInset(edge: .bottom, spacing: 0) { bottom } }
    }

    private var column: some View {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .center, spacing: 8) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).font(.system(size: 26, weight: .bold)).accessibilityAddTraits(.isHeader)
                        if let s = subtitle, !s.isEmpty {
                            Text(s).font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 12)
                    trailing
                }
                content
            }
            .frame(maxWidth: maxWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 28).padding(.top, 56).padding(.bottom, 40)
    }
}

/// Draw the sorter pages without scroll views (ImageRenderer snapshots can't draw a ScrollView).
private struct SorterFlatKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var sorterFlat: Bool { get { self[SorterFlatKey.self] } set { self[SorterFlatKey.self] = newValue } }
}

/// A heading inside a page, with an optional thing on the right ("See all", "Last 7 days").
struct SorterSection<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.system(size: 16, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Spacer()
            trailing
        }
        .padding(.top, 8)
    }
}
extension SorterSection where Trailing == EmptyView {
    init(_ title: String) { self.title = title; self.trailing = EmptyView() }
}

/// Nothing to show: a check, a line, a hint.
struct SorterEmpty: View {
    let title: String
    let text: String
    var body: some View {
        SMCard {
            VStack(spacing: 6) {
                Image(systemName: "checkmark.circle").font(.system(size: 22)).foregroundStyle(.secondary).padding(.bottom, 4)
                Text(title).font(.system(size: 15, weight: .semibold))
                Text(text).font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 18)
        }
    }
}

/// Couldn't load: say so and offer Try again.
struct SorterError: View {
    let text: String
    var retry: () -> Void
    var body: some View {
        SMCard {
            HStack(spacing: 12) {
                Text(text).font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Try again", action: retry).buttonStyle(PillButtonStyle())
            }
        }
    }
}

struct SorterLoading: View {
    var text = "Loading…"
    var body: some View {
        HStack(spacing: 8) { ProgressView().controlSize(.small); Text(text).foregroundStyle(.secondary) }
            .font(.system(size: 13)).padding(.top, 8)
    }
}

// MARK: - Rows

/// File-type badge: the extension, in grey (the page's coloured badge, without colour).
struct SorterBadge: View {
    let name: String
    var size: CGFloat = 32
    var body: some View {
        let e = Sorter.ext(name)
        Text(e.isEmpty ? "file" : String(e.prefix(4)))
            .font(.system(size: size * 0.3, weight: .semibold)).textCase(.uppercase)
            .foregroundStyle(.secondary)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.25, style: .continuous).fill(Color.white.opacity(0.08)))
            .accessibilityHidden(true)
    }
}

/// The engine's thumbnail of an Inbox file (/thumb/<id>), with the badge until it arrives or if there is none.
struct SorterThumb: View {
    let id: String
    let name: String
    var size: CGFloat = 36
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous).strokeBorder(Color.white.opacity(0.1)))
            } else {
                SorterBadge(name: name, size: size)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .task(id: id) { image = await SorterThumbCache.shared.image(id) }
    }
}

/// Thumbnails come from the engine's GET /thumb/<id> (StackAPI.thumbURL).
actor SorterThumbCache {
    static let shared = SorterThumbCache()
    private var images: [String: NSImage] = [:]
    private var missing: Set<String> = []

    func image(_ id: String) async -> NSImage? {
        if let i = images[id] { return i }
        if missing.contains(id) { return nil }
        guard let url = Self.url(id) else { return nil }
        guard let (data, resp) = try? await URLSession.shared.data(from: url),
              (resp as? HTTPURLResponse)?.statusCode == 200, let img = NSImage(data: data) else { missing.insert(id); return nil }
        images[id] = img
        return img
    }

    private static func url(_ id: String) -> URL? { StackAPI.shared.thumbURL(id) }
}

/// "~/Downloads → ~/Clg/ds": where a file came from and went (nil = the Trash).
func sorterRoute(_ from: String, _ to: String?) -> Text {
    Text("\(Text(Sorter.shortPath(from)))\(Text("  →  ").foregroundStyle(.secondary))\(Text(to.map(Sorter.shortPath) ?? "Trash").foregroundStyle(.primary))")
}

/// The visible ⋯ on a row; put the same items in the row's .contextMenu.
struct SorterRowMore<Items: View>: View {
    let label: String
    @ViewBuilder var items: Items
    var body: some View {
        Menu { items } label: { Image(systemName: "ellipsis").frame(width: 28, height: 28).contentShape(Rectangle()) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel(label).help(label)
    }
}

/// A checkbox in white (not the blue system one). `mixed` for "some of the group".
struct SorterCheck: View {
    enum Mark { case on, off, mixed }
    let mark: Mark
    let label: String
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: mark == .on ? "checkmark.square.fill" : mark == .mixed ? "minus.square.fill" : "square")
                .font(.system(size: 15))
                .foregroundStyle(mark == .off ? Color.white.opacity(0.45) : Color.white)
                .frame(width: 22, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(mark == .on ? "selected" : mark == .mixed ? "partly selected" : "not selected")
    }
}

/// One line of history: used by Activity and the Summary's Latest.
struct SorterActivityRow: View {
    let a: SorterActivity
    var undo: (SorterActivity) -> Void
    var reveal: (SorterActivity) -> Void

    private var status: String? {
        if a.action == "trash" { return "Trashed" }
        if a.undone == true { return "Undone" }
        if a.can_undo == true { return nil }
        return "Moved since"
    }
    var body: some View {
        HStack(spacing: 12) {
            SorterBadge(name: a.name)
            VStack(alignment: .leading, spacing: 2) {
                Text(a.name).font(.system(size: 13.5, weight: .medium)).lineLimit(1).truncationMode(.middle).help(a.name)
                Text("\(sorterRoute(a.from, a.action == "trash" ? nil : a.to))\(Text("  ·  " + Sorter.shortWhy(a.why)).foregroundStyle(.secondary))")
                    .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).help(a.why ?? "")
            }
            Spacer(minLength: 8)
            if let s = status { Text(s).font(.system(size: 12)).foregroundStyle(.secondary) }
            Text(String(a.t.dropFirst(11).prefix(5))).font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit()
            SorterRowMore(label: "More for \(a.name)") { menu }
        }
        .padding(.vertical, 7)
        .contentShape(Rectangle())
        .contextMenu { menu }
    }
    @ViewBuilder private var menu: some View {
        Button("Undo this move") { undo(a) }.disabled(a.can_undo != true)
        Button("Show in Finder") { reveal(a) }
    }
}

// MARK: - Bottom bar: the message after an action (with Undo when the page offers it) and the selection bar

struct SorterNotice: Identifiable {
    let id = UUID()
    var text: String
    var undoLabel: String? = nil
    var undo: (() -> Void)? = nil
}

struct SorterBottomBar<Selection: View>: View {
    @Binding var notice: SorterNotice?
    var showSelection: Bool
    @ViewBuilder var selection: Selection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 8) {
            if let n = notice {
                HStack(spacing: 12) {
                    Text(n.text).font(.system(size: 13)).lineLimit(2)
                    if let u = n.undo {
                        Button(n.undoLabel ?? "Undo") { notice = nil; u() }
                            .buttonStyle(PillButtonStyle(prominent: true)).keyboardShortcut("z", modifiers: .command)
                    }
                    Button { notice = nil } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)) }
                        .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Dismiss")
                }
                .padding(.leading, 18).padding(.trailing, 12).frame(minHeight: 48)
                .background(Capsule().fill(Color(white: 0.12)))
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.1)))
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                .task(id: n.id) {
                    try? await Task.sleep(for: .seconds(n.undo == nil ? 3.2 : 7))
                    if notice?.id == n.id { withAnimation { notice = nil } }
                }
                .accessibilityElement(children: .contain)
            }
            if showSelection {
                HStack(spacing: 8) { selection }
                    .padding(.leading, 18).padding(.trailing, 8).frame(height: 48)
                    .background(Capsule().fill(Color(white: 0.12)))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.1)))
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .padding(.bottom, 18)
        .frame(maxWidth: .infinity)
        .animation(reduceMotion ? .linear(duration: 0.12) : .snappy, value: notice?.id)
        .animation(reduceMotion ? .linear(duration: 0.12) : .snappy, value: showSelection)
    }
}

/// Ask before trashing, with the page's words. Escape cancels.
struct SorterTrashConfirm: Identifiable {
    let id = UUID()
    var title: String
    var message: String
    var run: () -> Void
}

extension View {
    func sorterTrashConfirm(_ item: Binding<SorterTrashConfirm?>) -> some View {
        alert(item.wrappedValue?.title ?? "", isPresented: Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } }),
              presenting: item.wrappedValue) { c in
            Button("Cancel", role: .cancel) { item.wrappedValue = nil }
            Button("Move to Trash", role: .destructive) { item.wrappedValue = nil; c.run() }
        } message: { c in Text(c.message) }
    }

    /// Polls `load` every `seconds` while the screen is on show (the task ends when it goes away).
    func sorterPoll(every seconds: Double, _ load: @escaping () async -> Void) -> some View {
        task {
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(seconds))
            }
        }
    }
}
