import SwiftUI
import Quartz

/// The Markdown Claude writes: paragraphs, headings, lists (nested, numbered, checklists), quotes,
/// dividers, tables, code blocks, `code`, **bold**, *italic*, links. File paths that exist on this Mac
/// become links that open in Quick Look (PDF, Word, Excel, PowerPoint, images, code…), right over Stack;
/// web links open in the browser. (ClaudeView sets the openURL handler; QuickLook below shows the file.)
/// The open chat's folder, for paths Claude writes relative to it.
private struct CLBaseKey: EnvironmentKey { static let defaultValue: String? = nil }
extension EnvironmentValues { var clBase: String? { get { self[CLBaseKey.self] } set { self[CLBaseKey.self] = newValue } } }

struct CLMarkdown: View {
    let text: String
    var size: CGFloat = 13                 // the chat uses a reading size (see CLBubble)
    var reading = false                    // more air between lines and blocks
    var base: String? = nil                // the chat's folder: relative paths resolve from here

    private enum Block: Hashable {
        case para(String), heading(String, Int), item(String, String, Int), code(String), table([[String]]), quote(String), rule
    }

    private var blocks: [Block] {
        var out: [Block] = [], code: [String]? = nil, rows: [[String]] = [], quote: [String] = []
        func endTable() { if !rows.isEmpty { out.append(.table(rows)); rows = [] } }
        func endQuote() { if !quote.isEmpty { out.append(.quote(quote.joined(separator: "\n"))); quote = [] } }
        for l in text.components(separatedBy: "\n") {
            let t = l.trimmingCharacters(in: .whitespaces)
            if code == nil && t.hasPrefix("|") && t.hasSuffix("|") && t.count > 1 {           // a table row
                let cells = t.dropFirst().dropLast().components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                if !cells.allSatisfy({ $0.range(of: #"^:?-{2,}:?$"#, options: .regularExpression) != nil }) { rows.append(cells) }
                continue
            }
            endTable()
            if t.hasPrefix("```") {
                endQuote()
                if let c = code { out.append(.code(c.joined(separator: "\n"))); code = nil } else { code = [] }
                continue
            }
            if code != nil { code?.append(l); continue }
            if t.hasPrefix(">") { quote.append(String(t.dropFirst()).trimmingCharacters(in: .whitespaces)); continue }
            endQuote()
            if t.isEmpty { continue }
            if t.range(of: #"^([-*_])(\s*\1){2,}$"#, options: .regularExpression) != nil { out.append(.rule); continue }
            let level = min(3, (l.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }) / 2)
            if let m = t.firstMatch(of: #/^[-*•]\s+\[([ xX])\]\s+(.*)/#) {
                out.append(.item(m.1 == " " ? "○" : "✓", String(m.2), level)); continue
            }
            if let m = t.firstMatch(of: #/^(\d+)[.)]\s+(.*)/#) { out.append(.item("\(m.1).", String(m.2), level)); continue }
            if let m = t.firstMatch(of: #/^[-*•+]\s+(.*)/#) { out.append(.item(level == 0 ? "•" : "◦", String(m.1), level)); continue }
            if let m = t.firstMatch(of: #/^(#{1,4})\s+(.*)/#) { out.append(.heading(String(m.2), m.1.count)); continue }
            out.append(.para(t))
        }
        endTable(); endQuote()
        if let c = code { out.append(.code(c.joined(separator: "\n"))) }
        return out
    }

    static func inline(_ s: String) -> AttributedString { inline(s, base: nil, size: 13) }

    /// Inline Markdown, with links kept (underlined) and file paths that exist turned into file links.
    static func inline(_ s: String, base: String?, size: CGFloat) -> AttributedString {
        var a = (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
        for run in a.runs where run.link != nil {
            a[run.range].underlineStyle = .single
            a[run.range].foregroundColor = nil                       // no blue: white text, underlined
        }
        for run in a.runs where run.inlinePresentationIntent?.contains(.code) == true {
            a[run.range].font = .system(size: max(11, size - 1.5), design: .monospaced)
        }
        // file paths: ~/…, /…, or relative to the chat's folder (only if they exist)
        let plain = String(a.characters)
        let pattern = #"(~?/[^\s`'"()<>,;]+|[A-Za-z0-9_.\-]+(?:/[A-Za-z0-9_.\-]+)+\.[A-Za-z0-9]{1,6})"#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return a }
        var seen = Set<String>()
        for m in re.matches(in: plain, range: NSRange(plain.startIndex..., in: plain)) {
            guard let r = Range(m.range, in: plain) else { continue }
            let raw = String(plain[r]).trimmingCharacters(in: CharacterSet(charactersIn: ".:"))
            guard !seen.contains(raw), let url = fileURL(raw, base: base) else { continue }
            seen.insert(raw)
            var from = a.startIndex
            while let found = a[from...].range(of: raw) {
                if a[found].runs.allSatisfy({ $0.link == nil }) {
                    a[found].link = url
                    a[found].underlineStyle = .single
                }
                from = found.upperBound
            }
        }
        return a
    }

    /// Files on this Mac that a message mentions (for the chips under it), in order, at most 6.
    static func files(in text: String, base: String?) -> [URL] {
        let pattern = #"(~?/[^\s`'"()<>,;*]+|[A-Za-z0-9_.\-]+(?:/[A-Za-z0-9_.\-]+)+\.[A-Za-z0-9]{1,6})"#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        var out: [URL] = []
        for m in re.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let r = Range(m.range, in: text) else { continue }
            let raw = String(text[r]).trimmingCharacters(in: CharacterSet(charactersIn: ".:"))
            var dir: ObjCBool = false
            if let u = fileURL(raw, base: base), !out.contains(u),
               FileManager.default.fileExists(atPath: u.path, isDirectory: &dir), !dir.boolValue { out.append(u) }   // files, not folders
            if out.count == 6 { break }
        }
        return out
    }

    private static func fileURL(_ p: String, base: String?) -> URL? {
        var path = (p as NSString).expandingTildeInPath
        if !path.hasPrefix("/") {
            guard let base else { return nil }
            path = (base as NSString).appendingPathComponent(path)
        }
        guard path.count > 2, FileManager.default.fileExists(atPath: path) else { return nil }
        return URL(fileURLWithPath: path)
    }

    @Environment(\.clBase) private var envBase
    private func line(_ s: String) -> AttributedString { Self.inline(s, base: base ?? envBase, size: size) }

    var body: some View {
        VStack(alignment: .leading, spacing: reading ? 12 : 6) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, b in
                switch b {
                case .para(let s): Text(line(s)).lineSpacing(reading ? 4 : 0)
                case .heading(let s, let lvl):
                    Text(line(s)).font(.system(size: size + (reading ? (lvl <= 1 ? 4 : lvl == 2 ? 2.5 : 1.5) : 0), weight: .semibold))
                        .padding(.top, reading ? 6 : 4)
                case .item(let mark, let s, let lvl):
                    HStack(alignment: .firstTextBaseline, spacing: reading ? 8 : 6) {
                        Text(mark).foregroundStyle(.secondary).monospacedDigit().frame(minWidth: 14, alignment: .trailing)
                        Text(line(s)).lineSpacing(reading ? 4 : 0)
                    }
                    .padding(.leading, CGFloat(lvl) * 20)
                case .quote(let s):
                    CLMarkdown(text: s, size: size, reading: reading, base: base)
                        .foregroundStyle(.secondary)
                        .padding(.leading, 14)
                        .overlay(alignment: .leading) { Rectangle().fill(Color.white.opacity(0.25)).frame(width: 2) }
                case .rule:
                    Rectangle().fill(Color.white.opacity(0.12)).frame(height: 1).padding(.vertical, 4)
                case .table(let rows): table(rows)
                case .code(let s):
                    ScrollView(.horizontal, showsIndicators: false) {
                        Text(s).font(.system(size: reading ? 12.5 : 12, design: .monospaced)).lineSpacing(reading ? 3 : 0)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(reading ? 12 : 10)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.06)))
                }
            }
        }
        .font(.system(size: size))
        .tint(.white)                          // links: white and underlined, never blue
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// A table: header row in semibold, hairlines between rows, columns as wide as their content allows.
    private func table(_ rows: [[String]]) -> some View {
        let cols = rows.map(\.count).max() ?? 0
        return Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { r, row in
                GridRow(alignment: .firstTextBaseline) {
                    ForEach(0..<cols, id: \.self) { c in
                        Text(line(c < row.count ? row[c] : ""))
                            .font(.system(size: size - 0.5, weight: r == 0 ? .semibold : .regular))
                            .foregroundStyle(r == 0 ? Color.primary : Color.primary.opacity(0.88))
                            .lineSpacing(reading ? 2 : 0)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.vertical, 8)
                    }
                }
                if r < rows.count - 1 { Divider().gridCellUnsizedAxes(.horizontal) }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 2)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.04)))
    }
}

/// A file in a chat: click for Quick Look; right-click to open it in Capricorn (images, PDFs), its own app,
/// or Finder.
struct CLFileChip: View {
    let url: URL
    var all: [URL] = []
    var body: some View {
        Button { QuickLook.shared.show(all.isEmpty ? [url] : all, at: all.firstIndex(of: url) ?? 0) } label: {
            HStack(spacing: 6) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 16, height: 16)
                Text(url.lastPathComponent).font(.system(size: 12, weight: .medium)).lineLimit(1)
            }
            .padding(.leading, 8).padding(.trailing, 11).frame(height: 28)
            .background(Capsule().fill(Color.white.opacity(0.07)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain).foregroundStyle(.secondary)
        .help(url.path)
        .contextMenu { CLFileMenu(url: url) }
    }
}

struct CLFileMenu: View {
    let url: URL
    var body: some View {
        Button("Quick Look") { QuickLook.shared.show(url) }
        if Capricorn.handles(url) { Button("Open in Capricorn") { Capricorn.open(url) } }
        Button("Open") { NSWorkspace.shared.open(url) }
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        Divider()
        Button("Copy Path") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(url.path, forType: .string) }
    }
}

/// Kush's own image and PDF tool (convert, compress to a size, remove backgrounds, merge PDFs, OCR).
enum Capricorn {
    static let bundleID = "local.capricorn.app"
    static var appURL: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) }
    static func handles(_ url: URL) -> Bool {
        guard appURL != nil else { return false }
        let ext = url.pathExtension.lowercased()
        return ["pdf", "png", "jpg", "jpeg", "heic", "heif", "webp", "tif", "tiff", "gif", "avif", "bmp", "raw", "dng", "cr2", "nef", "arw"].contains(ext)
    }
    static func open(_ url: URL) {
        guard let app = appURL else { return }
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }
}

/// Quick Look, the Finder's Space-bar preview: PDF, Word, Excel, PowerPoint, Pages, Keynote, images,
/// video, audio, code and more, drawn by macOS. Nothing runs until a file is opened.
@MainActor
final class QuickLook: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    static let shared = QuickLook()
    private var items: [URL] = []

    func show(_ url: URL) { show([url]) }
    func show(_ urls: [URL], at index: Int = 0) {
        items = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !items.isEmpty, let panel = QLPreviewPanel.shared() else { return }
        panel.dataSource = self
        panel.delegate = self
        panel.reloadData()
        panel.currentPreviewItemIndex = min(index, items.count - 1)
        panel.makeKeyAndOrderFront(nil)
    }

    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated { items.count }
    }
    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        MainActor.assumeIsolated { items[index] as NSURL }
    }
}
