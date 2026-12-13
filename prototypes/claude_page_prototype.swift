import SwiftUI
import AppKit

// ---------- data from the real engine (snapshot) ----------
struct PS: Decodable { var id: String; var title: String?; var status: String; var project: String?; var last_prompt: String?; var said: String?; var prompts: Int?; var updated: Double? }
struct PA: Decodable { var sessions: [PS] }
struct PM: Decodable { var who: String; var text: String; var time: String }
struct PC: Decodable { var msgs: [PM] }
let dir = CommandLine.arguments[1]
let agents = try! JSONDecoder().decode(PA.self, from: Data(contentsOf: URL(fileURLWithPath: dir + "/proto_agents.json")))
let chat = try! JSONDecoder().decode(PC.self, from: Data(contentsOf: URL(fileURLWithPath: dir + "/proto_chat.json")))

struct Thread: Identifiable { var id: String; var title: String; var parts: [PS]; var head: PS { parts[0] } }
func base(_ t: String) -> String { t.replacingOccurrences(of: #"\s*\(fork( \d+)?\)$"#, with: "", options: .regularExpression) }
func threads(_ ss: [PS]) -> [Thread] {
    var out: [Thread] = []
    for s in ss {
        let b = base(s.title ?? "New session")
        if let i = out.firstIndex(where: { $0.title == b }) { out[i].parts.append(s) } else { out.append(Thread(id: s.id, title: b, parts: [s])) }
    }
    return out
}
func ago(_ ts: Double?) -> String { guard let ts else { return "" }; let s = max(0, Date().timeIntervalSince1970 - ts)
    return s < 60 ? "just now" : s < 3600 ? "\(Int(s / 60)) min ago" : s < 86400 ? "\(Int(s / 3600)) h ago" : "\(Int(s / 86400)) d ago" }

func has(_ t: Thread, _ st: [String]) -> Bool { t.parts.contains { st.contains($0.status) } }
enum Variant { case mono, colour }
let claudeTint = Color(red: 0.85, green: 0.47, blue: 0.34)     // Claude's coral
let agyTint = Color(red: 0.36, green: 0.58, blue: 0.98)        // Antigravity blue

func line(_ v: Variant, agent: Bool, state: String) -> Color {
    switch v {
    case .mono: return state == "turn" ? .white : state == "working" ? .white.opacity(0.45) : .clear
    case .colour:
        let c = agent ? agyTint : claudeTint
        return state == "turn" ? c : state == "working" ? c.opacity(0.55) : .clear
    }
}

// ---------- pieces ----------
struct Tabs: View {
    var v: Variant; var agy: Bool
    var body: some View {
        HStack(spacing: 6) {
            tab("Claude Code", "4", on: !agy, tint: claudeTint)
            tab("Antigravity", "1", on: agy, tint: agyTint)
        }
    }
    func tab(_ t: String, _ n: String, on: Bool, tint: Color) -> some View {
        HStack(spacing: 7) {
            if v == .colour { Circle().fill(tint).frame(width: 7, height: 7) }
            Text(t)
            Text(n).foregroundStyle(on ? Color.black.opacity(0.5) : Color.white.opacity(0.45))
        }
        .font(.system(size: 13, weight: .semibold))
        .padding(.horizontal, 16).frame(height: 32)
        .foregroundStyle(on ? Color.black : Color.white)
        .background(Capsule().fill(on ? Color.white : Color.white.opacity(0.1)))
    }
}

struct Card: View {
    var t: Thread; var v: Variant; var state: String; var agent = false
    var body: some View {
        let s = t.head
        HStack(alignment: .top, spacing: 0) {
            RoundedRectangle(cornerRadius: 2).fill(line(v, agent: agent, state: state)).frame(width: 3).padding(.vertical, 2)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(t.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    if t.parts.count > 1 {
                        Text("\(t.parts.count) parts").font(.system(size: 11, weight: .semibold)).padding(.horizontal, 7).frame(height: 18)
                            .overlay(Capsule().strokeBorder(Color.white.opacity(0.3)))
                    }
                    Spacer()
                    Text(ago(s.updated)).font(.system(size: 12)).foregroundStyle(.tertiary)
                    Image(systemName: "ellipsis").foregroundStyle(.secondary).frame(width: 22)
                }
                Text([s.project == "No folder" ? nil : s.project, state == "turn" ? "Your turn" : "Working", (s.prompts ?? 0) == 1 ? "1 message" : "\(s.prompts ?? 0) messages"].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                if let p0 = s.last_prompt, !p0.isEmpty {
                    let p = p0.hasPrefix("> ") ? String(p0.dropFirst(2)) : p0
                    (Text("You  ").foregroundColor(.secondary).fontWeight(.semibold) + Text(p))
                        .font(.system(size: 13)).lineLimit(1)
                }
                if let sd = s.said, !sd.isEmpty {
                    (Text(agent ? "Antigravity  " : "Claude  ").foregroundColor(.secondary).fontWeight(.semibold) + Text(sd).foregroundColor(.white.opacity(0.75)))
                        .font(.system(size: 13)).lineLimit(2)
                }
            }
            .padding(.leading, 14)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 16).padding(.trailing, 16).padding(.leading, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(white: 0.03)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.white.opacity(0.08)))
    }
}

struct Group2<C: View>: View {
    var title: String; var count: Int; @ViewBuilder var content: C
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) { Text(title).font(.system(size: 13, weight: .semibold)); Text("\(count)").font(.system(size: 13)).foregroundStyle(.tertiary) }
                .padding(.leading, 4)
            content
        }
    }
}

struct ListProto: View {
    var v: Variant
    var body: some View {
        let all = threads(agents.sessions)                       // forks of one chat are one thread
        let working = all.filter { has($0, ["working"]) }
        let turn = all.filter { !has($0, ["working"]) && has($0, ["waiting", "needs_you"]) }
        let earlier = all.filter { !has($0, ["working", "waiting", "needs_you"]) }
        VStack(alignment: .leading, spacing: 22) {
            HStack(alignment: .firstTextBaseline) {
                Text("Claude").font(.system(size: 28, weight: .bold))
                Spacer()
                Tabs(v: v, agy: false)
            }
            Group2(title: "Your turn", count: turn.count) { VStack(spacing: 10) { ForEach(turn) { Card(t: $0, v: v, state: "turn") } } }
            Group2(title: "Working", count: working.count) { VStack(spacing: 10) { ForEach(working) { Card(t: $0, v: v, state: "working") } } }
            Group2(title: "Earlier", count: earlier.count) {
                VStack(spacing: 0) {
                    ForEach(Array(earlier.prefix(4).enumerated()), id: \.offset) { i, t in
                        if i > 0 { Divider() }
                        HStack(spacing: 10) {
                            Text(t.title).font(.system(size: 13)).lineLimit(1)
                            if t.parts.count > 1 { Text("· \(t.parts.count) parts").font(.system(size: 12)).foregroundStyle(.tertiary) }
                            Spacer()
                            Text(ago(t.head.updated)).font(.system(size: 12)).foregroundStyle(.tertiary)
                        }.padding(.vertical, 10)
                    }
                    Divider()
                    HStack { if earlier.count > 4 { Text("Show \(earlier.count - 4) more").font(.system(size: 13)).foregroundStyle(.secondary) }; Spacer()
                        Text("Clear").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary) }.padding(.top, 10)
                }
                .padding(.horizontal, 16).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(white: 0.03)))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.white.opacity(0.08)))
                .opacity(0.75)
            }
        }
    }
}

struct Bubble: View {
    var m: PM
    var body: some View {
        let me = m.who == "user"
        HStack {
            if me { Spacer(minLength: 120) }
            VStack(alignment: me ? .trailing : .leading, spacing: 4) {
                Text(m.text).font(.system(size: 13.5)).lineSpacing(2)
                    .foregroundStyle(me ? Color.black : Color.white)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(me ? Color.white : Color(white: 0.11)))
                Text(m.time).font(.system(size: 11)).foregroundStyle(.tertiary).padding(.horizontal, 6)
            }
            if !me { Spacer(minLength: 120) }
        }
    }
}

struct ChatProto: View {
    var v: Variant; var working: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "chevron.left").font(.system(size: 15, weight: .semibold)).frame(width: 30, height: 30)
                    .background(Circle().fill(Color.white.opacity(0.1)))
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        if v == .colour { Circle().fill(claudeTint).frame(width: 8, height: 8) }
                        Text("Delete option on click").font(.system(size: 20, weight: .bold))
                    }
                    Text(working ? "Claude Code · Working · 5 parts · 263 messages" : "Claude Code · Your turn · 5 parts · 263 messages")
                        .font(.system(size: 12.5)).foregroundStyle(.secondary)
                }
                Spacer()
                Text("Open in Claude").font(.system(size: 13, weight: .semibold)).padding(.horizontal, 16).frame(height: 32)
                    .background(Capsule().fill(Color.white.opacity(0.1)))
                Image(systemName: "ellipsis").frame(width: 28, height: 32)
            }
            .padding(.bottom, 14)
            HStack(spacing: 6) {
                ForEach(["Part 1", "Part 2", "Part 3", "Part 4", "Part 5"], id: \.self) { p in
                    Text(p).font(.system(size: 12, weight: .semibold)).padding(.horizontal, 12).frame(height: 26)
                        .foregroundStyle(p == "Part 5" ? Color.black : Color.white)
                        .background(Capsule().fill(p == "Part 5" ? Color.white : Color.white.opacity(0.08)))
                }
            }
            .padding(.bottom, 16)
            Divider()
            VStack(spacing: 14) {
                Text("Yesterday").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.tertiary)
                ForEach(Array(chat.msgs.enumerated()), id: \.offset) { _, m in Bubble(m: m) }
                if working {
                    HStack(spacing: 8) {
                        HStack(spacing: 4) { ForEach(0..<3) { i in Circle().fill(Color.white.opacity(i == 0 ? 0.9 : 0.4)).frame(width: 6, height: 6) } }
                            .padding(.horizontal, 14).frame(height: 34).background(Capsule().fill(Color(white: 0.11)))
                        Text("Editing Screen_Claude.swift").font(.system(size: 12)).foregroundStyle(.tertiary)
                        Spacer()
                    }
                }
            }
            .padding(.vertical, 16)
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 8) {
                if working {
                    HStack(spacing: 8) {
                        Image(systemName: "clock").font(.system(size: 12))
                        Text("Queued: also make the cards smaller").font(.system(size: 12.5))
                        Spacer()
                        Text("Edit").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.secondary)
                    }
                    .foregroundStyle(.secondary).padding(.horizontal, 4)
                }
                HStack(spacing: 10) {
                    Text(working ? "Sends when Claude finishes…" : "Message Claude…").font(.system(size: 13.5)).foregroundStyle(.tertiary)
                    Spacer()
                    Text("Plan").font(.system(size: 12, weight: .semibold)).padding(.horizontal, 10).frame(height: 24)
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.25)))
                    Image(systemName: "arrow.up").font(.system(size: 13, weight: .bold)).foregroundStyle(.black)
                        .frame(width: 30, height: 30).background(Circle().fill(Color.white.opacity(working ? 0.35 : 1)))
                }
                .padding(.leading, 16).padding(.trailing, 6).frame(height: 44)
                .background(Capsule().fill(Color(white: 0.09)))
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.1)))
            }
        }
    }
}

@MainActor func render<V: View>(_ v: V, _ name: String, h: CGFloat = 1180) {
    let view = v.padding(.horizontal, 32).padding(.top, 40).padding(.bottom, 28)
        .frame(width: 820, height: h, alignment: .top)
        .background(Color(white: 0.09)).environment(\.colorScheme, .dark).preferredColorScheme(.dark)
    let r = ImageRenderer(content: view); r.scale = 1
    let rep = NSBitmapImageRep(cgImage: r.cgImage!)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: dir + "/proto2/" + name))
}
MainActor.assumeIsolated {
    render(ListProto(v: .mono), "A_list_mono.png", h: 1000)
    render(ListProto(v: .colour), "B_list_colour.png", h: 1000)
    render(ChatProto(v: .mono, working: false), "C_chat_yourturn.png", h: 1000)
    render(ChatProto(v: .colour, working: true), "D_chat_working.png", h: 1000)
}
