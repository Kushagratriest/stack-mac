import SwiftUI
import AppKit

struct PS: Decodable { var id: String; var title: String?; var status: String; var project: String?; var last_prompt: String?; var said: String?; var prompts: Int?; var updated: Double? }
struct PA: Decodable { var sessions: [PS] }
struct PM: Decodable { var who: String; var text: String; var time: String }
struct PC: Decodable { var msgs: [PM] }
let dir = CommandLine.arguments[1]
let agents = try! JSONDecoder().decode(PA.self, from: Data(contentsOf: URL(fileURLWithPath: dir + "/proto_agents.json")))
let chat = try! JSONDecoder().decode(PC.self, from: Data(contentsOf: URL(fileURLWithPath: dir + "/proto_chat.json")))

struct Thread: Identifiable { var id: String; var title: String; var parts: [PS]; var head: PS { parts[0] } }
func base(_ t: String) -> String { t.replacingOccurrences(of: #"\s*\(fork( \d+)?\)$"#, with: "", options: .regularExpression) }
func has(_ t: Thread, _ st: [String]) -> Bool { t.parts.contains { st.contains($0.status) } }
let all: [Thread] = {
    var out: [Thread] = []
    for s in agents.sessions {
        let b = base(s.title ?? "New session")
        if let i = out.firstIndex(where: { $0.title == b }) { out[i].parts.append(s) } else { out.append(Thread(id: s.id, title: b, parts: [s])) }
    }
    return out
}()
let working = all.filter { has($0, ["working"]) }
let turn = all.filter { !has($0, ["working"]) && has($0, ["waiting", "needs_you"]) }
let earlier = all.filter { !has($0, ["working", "waiting", "needs_you"]) }
func ago(_ ts: Double?) -> String { guard let ts else { return "" }; let s = max(0, Date().timeIntervalSince1970 - ts)
    return s < 60 ? "now" : s < 3600 ? "\(Int(s / 60))m" : s < 86400 ? "\(Int(s / 3600))h" : "\(Int(s / 86400))d" }
func clean(_ s: String?) -> String { guard var s else { return "" }; if s.hasPrefix("> ") { s.removeFirst(2) }; return s.replacingOccurrences(of: "\n", with: " ") }
func stateWord(_ t: Thread) -> String { has(t, ["working"]) ? "Working" : has(t, ["needs_you"]) ? "Needs you" : has(t, ["waiting"]) ? "Your turn" : "Ended" }
let card = Color(white: 0.03)
let edge = Color.white.opacity(0.08)

struct Section: View {
    var title: String; var n: Int
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(.system(size: 17, weight: .semibold))
            Text("\(n)").font(.system(size: 15)).foregroundStyle(.tertiary)
        }
    }
}
struct Seg: View {
    var body: some View {
        HStack(spacing: 6) {
            ForEach([("Claude Code", "\(all.count)", true), ("Antigravity", "1", false)], id: \.0) { t, n, on in
                HStack(spacing: 6) { Text(t); Text(n).opacity(0.5) }
                    .font(.system(size: 13, weight: .semibold)).padding(.horizontal, 16).frame(height: 32)
                    .foregroundStyle(on ? Color.black : Color.white)
                    .background(Capsule().fill(on ? Color.white : Color.white.opacity(0.1)))
            }
        }
    }
}

// ===== 1. Grid, grown up: the cards you like, sorted into sections; forks become a stack =====
struct BigCard: View {
    var t: Thread; var dim = false
    var body: some View {
        let s = t.head
        ZStack(alignment: .top) {
            if t.parts.count > 1 {     // forks: the card sits on a small deck
                RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color(white: 0.06)).padding(.horizontal, 22).offset(y: 12)
                RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color(white: 0.045)).padding(.horizontal, 11).offset(y: 6)
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text(t.title).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 8)
                    Image(systemName: "ellipsis").foregroundStyle(.secondary)
                }
                Text([s.project == "No folder" ? nil : s.project, stateWord(t), t.parts.count > 1 ? "\(t.parts.count) parts" : nil, ago(s.updated) + " ago"]
                        .compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 13)).foregroundStyle(.secondary)
                Text(clean(s.said)).font(.system(size: 14.5)).foregroundStyle(Color.white.opacity(0.85)).lineLimit(3).lineSpacing(2)
                    .padding(.top, 2)
            }
            .padding(20)
            .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(card))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.white.opacity(has(t, ["working"]) ? 0.5 : 0.09), lineWidth: has(t, ["working"]) ? 1.5 : 1))
        }
        .padding(.bottom, t.parts.count > 1 ? 12 : 0)
        .opacity(dim ? 0.55 : 1)
    }
}
struct DirectionGrid: View {
    var body: some View {
        let cols = [GridItem(.flexible(), spacing: 14, alignment: .top), GridItem(.flexible(), spacing: 14, alignment: .top)]
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline) { Text("Claude").font(.system(size: 30, weight: .bold)); Spacer(); Seg() }
            Section(title: "Your turn", n: turn.count)
            LazyVGrid(columns: cols, spacing: 14) { ForEach(turn) { BigCard(t: $0) } }
            Section(title: "Working", n: working.count).padding(.top, 6)
            LazyVGrid(columns: cols, spacing: 14) { ForEach(working) { BigCard(t: $0) } }
            HStack(alignment: .firstTextBaseline) { Section(title: "Earlier", n: earlier.count); Spacer()
                Text("Clear").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary) }.padding(.top, 6)
            HStack(spacing: 8) {
                ForEach(earlier.prefix(3)) { t in
                    Text(t.title).font(.system(size: 13, weight: .medium)).lineLimit(1).padding(.horizontal, 14).frame(height: 34)
                        .background(Capsule().fill(Color.white.opacity(0.07))).foregroundStyle(.secondary)
                }
                Text("+\(max(0, earlier.count - 3))").font(.system(size: 13, weight: .medium)).foregroundStyle(.tertiary)
            }
        }
    }
}

// ===== 2. Messages: a list on the left, the chat on the right, like Messages or Mail =====
struct Row: View {
    var t: Thread; var on = false
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Circle().fill(has(t, ["working", "waiting", "needs_you"]) ? Color.white : Color.clear)
                .overlay(Circle().strokeBorder(Color.white.opacity(0.4), lineWidth: has(t, ["working", "waiting", "needs_you"]) ? 0 : 1))
                .frame(width: 8, height: 8).padding(.top, 6)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(t.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 6)
                    Text(ago(t.head.updated)).font(.system(size: 12)).foregroundStyle(on ? Color.black.opacity(0.5) : Color.white.opacity(0.4))
                }
                Text(clean(t.head.said)).font(.system(size: 12.5)).lineLimit(2)
                    .foregroundStyle(on ? Color.black.opacity(0.7) : Color.white.opacity(0.55))
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .foregroundStyle(on ? Color.black : Color.white)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(on ? Color.white : Color.clear))
    }
}
struct Bubble: View {
    var m: PM
    var body: some View {
        let me = m.who == "user"
        HStack {
            if me { Spacer(minLength: 70) }
            Text(m.text).font(.system(size: 13.5)).lineSpacing(2).lineLimit(5)
                .foregroundStyle(me ? Color.black : Color.white)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(me ? Color.white : Color(white: 0.12)))
            if !me { Spacer(minLength: 70) }
        }
    }
}
struct Composer: View {
    var text = "Message Claude…"
    var body: some View {
        HStack(spacing: 10) {
            Text(text).font(.system(size: 13.5)).foregroundStyle(.tertiary)
            Spacer()
            Image(systemName: "arrow.up").font(.system(size: 13, weight: .bold)).foregroundStyle(.black)
                .frame(width: 30, height: 30).background(Circle().fill(Color.white))
        }
        .padding(.leading, 16).padding(.trailing, 6).frame(height: 44)
        .background(Capsule().fill(Color(white: 0.1))).overlay(Capsule().strokeBorder(edge))
    }
}
struct DirectionMessages: View {
    var body: some View {
        let list = turn + working + earlier
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                HStack { Text("Claude").font(.system(size: 22, weight: .bold)); Spacer()
                    Image(systemName: "line.3.horizontal.decrease").foregroundStyle(.secondary) }
                    .padding(.horizontal, 12).padding(.bottom, 10)
                ForEach(Array(list.prefix(8).enumerated()), id: \.offset) { i, t in Row(t: t, on: i == 0).opacity(has(t, ["ended"]) && !has(t, ["working", "waiting"]) ? 0.6 : 1) }
            }
            .frame(width: 300)
            .padding(.vertical, 14).padding(.horizontal, 8)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(card))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(edge))
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(turn.first?.title ?? "").font(.system(size: 19, weight: .bold))
                    Text("Your turn · \(turn.first?.parts.count ?? 1) parts · Claude Code").font(.system(size: 12.5)).foregroundStyle(.secondary)
                }
                Divider()
                ForEach(Array(chat.msgs.suffix(5).enumerated()), id: \.offset) { _, m in Bubble(m: m) }
                Spacer(minLength: 0)
                Composer()
            }
            .padding(.leading, 22)
        }
    }
}

// ===== 3. One hero: the session that needs you most, big, with a reply box; the rest below =====
struct DirectionHero: View {
    var body: some View {
        let hero = turn.first!
        let rest = turn.dropFirst() + working + earlier
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline) { Text("Claude").font(.system(size: 30, weight: .bold)); Spacer(); Seg() }
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(hero.title).font(.system(size: 24, weight: .semibold))
                    Text("Your turn · \(hero.parts.count) parts · \(ago(hero.head.updated)) ago").font(.system(size: 14)).foregroundStyle(.secondary)
                }
                if let p = hero.head.last_prompt { Bubble(m: PM(who: "user", text: clean(p), time: "")) }
                Bubble(m: PM(who: "assistant", text: clean(hero.head.said), time: ""))
                Composer(text: "Reply…")
            }
            .padding(24)
            .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(card))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(edge))
            VStack(spacing: 0) {
                ForEach(Array(rest.prefix(7).enumerated()), id: \.offset) { i, t in
                    if i > 0 { Divider().padding(.leading, 40) }
                    HStack(spacing: 14) {
                        Circle().fill(has(t, ["working", "waiting", "needs_you"]) ? Color.white : Color.clear)
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.4), lineWidth: has(t, ["working", "waiting", "needs_you"]) ? 0 : 1))
                            .frame(width: 8, height: 8).frame(width: 14)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t.title).font(.system(size: 15, weight: .medium)).lineLimit(1)
                            Text(stateWord(t) + (t.parts.count > 1 ? " · \(t.parts.count) parts" : "")).font(.system(size: 12.5)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(ago(t.head.updated)).font(.system(size: 12.5)).foregroundStyle(.tertiary)
                        Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 13).padding(.horizontal, 18)
                    .opacity(has(t, ["working", "waiting", "needs_you"]) ? 1 : 0.55)
                }
            }
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(card))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(edge))
        }
    }
}

@MainActor func render<V: View>(_ v: V, _ name: String) {
    let view = v.padding(.horizontal, 36).padding(.top, 44).padding(.bottom, 28)
        .frame(width: 860, height: 1000, alignment: .top)
        .background(Color(white: 0.09)).environment(\.colorScheme, .dark)
    let r = ImageRenderer(content: view); r.scale = 2
    try! NSBitmapImageRep(cgImage: r.cgImage!).representation(using: .png, properties: [:])!
        .write(to: URL(fileURLWithPath: dir + "/proto3/" + name))
}
MainActor.assumeIsolated {
    render(DirectionGrid(), "1_grid.png")
    render(DirectionMessages(), "2_messages.png")
    render(DirectionHero(), "3_hero.png")
}
