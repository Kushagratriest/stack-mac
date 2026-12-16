// stack-text — prints the text of a document so Stack can suggest where it belongs.
// PDFs: embedded text via PDFKit; if a PDF is scanned (almost no text), the first
// pages are read with on-device text recognition (Vision). Nothing leaves the Mac.
//
// Usage: stack-text <file> [maxPages]
// Build: swiftc -O stack-text.swift -o stack-text

import Foundation
import PDFKit
import Vision
import AppKit

let args = CommandLine.arguments
guard args.count > 1 else { FileHandle.standardError.write("usage: stack-text <file> [maxPages]\n".data(using: .utf8)!); exit(2) }
let url = URL(fileURLWithPath: args[1])
let maxPages = args.count > 2 ? max(1, Int(args[2]) ?? 2) : 2
let limit = maxPages > 6 ? 400_000 : 6000   // whole-paper reads (exam analysis) get more room

func emit(_ s: String) {
    let text = s.replacingOccurrences(of: "\u{0}", with: "")
    print(String(text.prefix(limit)))
    exit(0)
}

guard let doc = PDFDocument(url: url) else { exit(1) }

// 1. Embedded text (fast) — first few pages are enough to tell the subject
var embedded = ""
for i in 0..<min(doc.pageCount, maxPages + 2) {
    if let t = doc.page(at: i)?.string { embedded += "--- page \(i + 1)\n" + t + "\n" }
    if embedded.count > limit { break }
}
if embedded.replacingOccurrences(of: "--- page", with: "").trimmingCharacters(in: .whitespacesAndNewlines).count >= 80 * max(1, min(doc.pageCount, maxPages) / 2) { emit(embedded) }

// 2. Scanned PDF: recognise text on the first pages.
//    Pages are rendered sharp (~2400 px on the long side; photos of papers need it), the recogniser
//    knows programming words, and text is put back together row by row so a table's label column
//    ("Q1", "(a)") stays next to its question instead of coming out as a separate block.
var recognised = ""

struct Piece { var box: CGRect; var text: String }

/// Two pages photographed side by side: split at the empty vertical gutter and read each half.
func columns(_ ps: [Piece]) -> [[Piece]] {
    guard ps.count > 20 else { return [ps] }
    var best: (x: CGFloat, n: Int) = (0.5, Int.max)
    for k in 30...70 {
        let x = CGFloat(k) / 100
        let n = ps.filter { $0.box.minX < x && $0.box.maxX > x }.count
        if n < best.n { best = (x, n) }
    }
    let left = ps.filter { $0.box.midX < best.x }, right = ps.filter { $0.box.midX >= best.x }
    guard best.n <= 1, left.count > ps.count / 5, right.count > ps.count / 5 else { return [ps] }
    return [left, right]
}

/// Horizontal ruling lines of a table in this column (Vision coordinates: 0 = bottom, 1 = top).
/// A pixel row counts as a line when most of the column's width is dark there.
func horizontalRules(_ cg: CGImage, x0: CGFloat, x1: CGFloat) -> [CGFloat] {
    let w = cg.width, h = cg.height
    guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return [] }
    ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
    guard let data = ctx.data else { return [] }
    let px = data.bindMemory(to: UInt8.self, capacity: w * h)
    let a = max(0, Int(x0 * CGFloat(w))), b = min(w, Int(x1 * CGFloat(w)))
    guard b - a > 50 else { return [] }
    var lines: [CGFloat] = [], lastRow = -10
    for row in (h / 100)..<(h - h / 100) {          // not the image's own border
        var dark = 0, samples = 0
        for x in stride(from: a, to: b, by: 3) { samples += 1; if px[row * w + x] < 120 { dark += 1 } }
        if Double(dark) > Double(samples) * 0.6 {
            if row - lastRow > 6 { lines.append(1 - CGFloat(row) / CGFloat(h)) }
            lastRow = row
        }
    }
    return lines.sorted(by: >)
}

/// Unruled papers: each part label ((a), (b), (c)) is printed vertically centred beside its text.
/// A part therefore ends at the sentence break that best centres its label on it. Only real
/// sentence breaks between two labels are considered, so text is never moved or invented.
func centredParts(rows: [(y: CGFloat, items: [Piece])], labels: [Piece], lineH: CGFloat) -> String? {
    let lines = rows.map { r in (y: r.y, text: r.items.sorted { $0.box.minX < $1.box.minX }.map(\.text).joined(separator: " ")) }
    let isPart = { (s: String) -> Bool in s.range(of: #"^\s*\(?\s*[a-eаесАЕС]\s*\)\s*$"#, options: .regularExpression) != nil }
    // questions start below the "(20 Marks)" header row; an "(a)" up in the instructions isn't a part
    let marksRow = lines.first { $0.text.range(of: #"\(\s*\d{1,2}\s*marks?\s*\)"#, options: [.regularExpression, .caseInsensitive]) != nil }?.y ?? 2
    let parts = labels.filter { isPart($0.text) && $0.box.midY < marksRow }.sorted { $0.box.midY > $1.box.midY }
    let qs = labels.filter { $0.text.range(of: #"^\s*[QO0]\.?\s*\d{1,2}\s*$"#, options: .regularExpression) != nil }
    guard parts.count >= 2, lines.count >= parts.count else { return nil }
    // a row can start a part when the row above finished a sentence and this one starts a new one
    let canStart = { (k: Int) -> Bool in
        guard k > 0, k < lines.count else { return false }
        let prev = lines[k - 1].text.trimmingCharacters(in: .whitespaces), cur = lines[k].text.trimmingCharacters(in: .whitespaces)
        guard let last = prev.last, let first = cur.first else { return false }
        return ".?:)\"”".contains(last) && (first.isUppercase || first.isNumber || "\"“(".contains(first))
    }
    let mid = { (a: Int, b: Int) -> CGFloat in (lines[a].y + lines[b].y) / 2 }
    var starts: [Int] = []
    // first part: the start that, with its end, puts the label in the middle
    var bestFirst: (cost: CGFloat, s: Int, e: Int)?
    let ly0 = parts[0].box.midY, ly1 = parts[1].box.midY
    for e in lines.indices where lines[e].y < ly0 + lineH && lines[e].y > ly1 - lineH && canStart(e + 1) {
        for st in lines.indices where st <= e && lines[st].y >= ly0 - lineH / 2 && lines[st].y < marksRow - lineH / 2 && (st == 0 || canStart(st) || lines[st - 1].y >= marksRow - lineH / 2) {
            let c = abs(mid(st, e) - ly0)
            if bestFirst == nil || c < bestFirst!.cost { bestFirst = (c, st, e) }
        }
    }
    guard let f = bestFirst else { return nil }
    starts.append(f.s)
    var start = f.e + 1
    for i in 1..<parts.count {
        starts.append(start)
        let ly = parts[i].box.midY, next = i + 1 < parts.count ? parts[i + 1].box.midY : -1
        var best: (cost: CGFloat, e: Int)?
        for e in start..<lines.count where lines[e].y > next - lineH && (e == lines.count - 1 || canStart(e + 1)) {
            let c = abs(mid(start, e) - ly)
            if best == nil || c < best!.cost { best = (c, e) }
        }
        guard let b = best else { return nil }
        start = b.e + 1
    }
    var ends = Array(starts.dropFirst().map { $0 - 1 })
    ends.append(start - 1)
    // write it out: what's before the first part, then Qn + (a)/(b)/(c) parts, then whatever follows
    var out = lines[0..<starts[0]].map { $0.text + "\n" }.joined()
    var letter = 0, qn = 0
    let qNum = { (y: CGFloat, lo: CGFloat, hi: CGFloat) -> Int? in
        qs.first { $0.box.midY <= hi + lineH && $0.box.midY >= lo - lineH }.flatMap { Int($0.text.filter(\.isNumber)) } }
    // the letter as scanned (Cyrillic look-alikes and "e" for "c" are common)
    let letterOf = { (raw: String) -> Int in
        let r = raw.lowercased()
        if r.contains("b") { return 1 }
        if r.contains("c") || r.contains("с") || r.contains("e") || r.contains("е") { return 2 }
        return 0
    }
    for i in parts.indices {
        let raw = parts[i].text.lowercased()
        let isA = raw.contains("a") || raw.contains("а")
        if i == 0 && !isA {
            letter = letterOf(raw)          // this column starts inside a question carried over from the last page
        } else if i == 0 || isA || letter >= 3 {
            letter = 0
            // the question spans this (a) up to the part before the next (a)
            var j = i + 1
            while j < parts.count && !(parts[j].text.lowercased().contains("a") || parts[j].text.contains("а")) { j += 1 }
            let hi = lines[starts[i]].y, lo = lines[ends[j - 1]].y
            qn = qNum(min(hi, lo), lo, hi) ?? (qn + 1)
            out += "Q\(qn)\n"
        }
        let l = ["a", "b", "c", "d", "e"][min(letter, 4)]
        letter += 1
        out += "(\(l)) " + lines[starts[i]...ends[i]].map(\.text).joined(separator: "\n") + "\n"
    }
    if start < lines.count { out += lines[start...].map { $0.text + "\n" }.joined() }
    return out
}

/// One column as text. A table's narrow label column ("Q1", "(a)") is read apart from the text and
/// each label is put in front of the block of text it sits beside; outcome tags (CO1…) are dropped.
func layout(_ ps: [Piece], rules: [CGFloat] = []) -> String {
    let isTag = { (s: String) -> Bool in s.range(of: #"^[|\s]*[CС][OОoо0]\s?[0-9IlSЗзs]{1,2}[|\s]*$"#, options: .regularExpression) != nil }
    let isLabel = { (s: String) -> Bool in
        s.range(of: #"^\s*(Q\.?\s*\d{1,2}|\(?\s*[a-eаесАЕС]\s*\)|\(?[ivx]{1,4}\)\.?|\d{1,2}\s*\.?)\s*$"#, options: .regularExpression) != nil }
    let kept = ps.filter { !isTag($0.text) }
    let labels = kept.filter { isLabel($0.text) && $0.box.width < 0.08 }
    let text = kept.filter { !(isLabel($0.text) && $0.box.width < 0.08) }
    let hs = text.map { $0.box.height }.sorted()
    let lineH = hs.isEmpty ? 0.012 : hs[hs.count / 2]
    // rows of text, top to bottom, each read left to right
    var rows: [(y: CGFloat, items: [Piece])] = []
    for p in text.sorted(by: { $0.box.midY > $1.box.midY }) {
        if let k = rows.indices.last, abs(rows[k].y - p.box.midY) < lineH * 0.55 { rows[k].items.append(p) }
        else { rows.append((p.box.midY, [p])) }
    }
    // blocks: with a ruled table, each cell between two lines is one block (and a label belongs to
    // the cell it sits in); without lines, rows separated by more than a normal line gap
    var blocks: [[(y: CGFloat, line: String)]] = []
    var prefix: [Int: [String]] = [:], loose: [(CGFloat, String)] = []
    let cell = { (y: CGFloat) -> Int in rules.filter { $0 > y }.count }
    if rules.count >= 3 {
        var cellOf: [Int] = []
        for r in rows {
            let line = r.items.sorted { $0.box.minX < $1.box.minX }.map(\.text).joined(separator: " ")
            let c = cell(r.y)
            if let last = cellOf.last, last == c { blocks[blocks.count - 1].append((r.y, line)) } else { blocks.append([(r.y, line)]); cellOf.append(c) }
        }
        for l in labels.sorted(by: { $0.box.midY > $1.box.midY }) {
            if let i = cellOf.firstIndex(of: cell(l.box.midY)) { prefix[i, default: []].append(l.text.trimmingCharacters(in: .whitespaces)) }
            else { loose.append((l.box.midY, l.text)) }
        }
    } else if let text = centredParts(rows: rows, labels: labels, lineH: lineH) {
        return text
    } else {
        var lastY: CGFloat?
        for r in rows {
            let line = r.items.sorted { $0.box.minX < $1.box.minX }.map(\.text).joined(separator: " ")
            if let ly = lastY, ly - r.y <= lineH * 1.9, !blocks.isEmpty { blocks[blocks.count - 1].append((r.y, line)) }
            else { blocks.append([(r.y, line)]) }
            lastY = r.y
        }
        for l in labels.sorted(by: { $0.box.midY > $1.box.midY }) {
            let y = l.box.midY
            if let i = blocks.firstIndex(where: { b in y <= b.first!.y + lineH && y >= b.last!.y - lineH }) {
                prefix[i, default: []].append(l.text.trimmingCharacters(in: .whitespaces))
            } else { loose.append((y, l.text)) }
        }
    }
    var out = ""
    for (i, b) in blocks.enumerated() {
        let pre = (prefix[i] ?? []).sorted { a, _ in a.hasPrefix("Q") }    // "Q1" before "(a)"
        for q in pre where q.hasPrefix("Q") { out += q + "\n" }
        let part = pre.first { !$0.hasPrefix("Q") }
        for (j, l) in b.enumerated() { out += (j == 0 && part != nil ? part! + " " : "") + l.line + "\n" }
    }
    for (_, t) in loose { out += t + "\n" }
    return out
}

let vocabulary = ["C++", "cout", "cin", "endl", "namespace", "iostream", "constructor", "destructor", "polymorphism",
                  "inheritance", "encapsulation", "STL", "struct", "typedef", "template", "virtual", "friend",
                  "operator", "pointer", "malloc", "printf", "scanf", "int", "float", "double", "char", "void"]
for i in 0..<min(doc.pageCount, maxPages) {
    guard let page = doc.page(at: i) else { continue }
    let box = page.bounds(for: .mediaBox)
    let scale: CGFloat = max(2.0, 2400 / max(box.width, box.height, 1))
    let img = page.thumbnail(of: NSSize(width: box.width * scale, height: box.height * scale), for: .mediaBox)
    guard let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { continue }
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = true
    request.recognitionLanguages = ["en-US"]
    request.customWords = vocabulary
    try? VNImageRequestHandler(cgImage: cg).perform([request])
    recognised += "--- page \(i + 1)\n"
    let obs = (request.results ?? []).compactMap { o -> Piece? in
        guard let s = o.topCandidates(1).first?.string else { return nil }
        return Piece(box: o.boundingBox, text: s)
    }
    for column in columns(obs) {
        let x0 = column.map { $0.box.minX }.min() ?? 0, x1 = column.map { $0.box.maxX }.max() ?? 1
        recognised += layout(column, rules: horizontalRules(cg, x0: x0, x1: x1))
    }
    if recognised.count > limit { break }
}
emit(recognised.isEmpty ? embedded : recognised)
