import AppKit
import SwiftUI

// Offscreen render of the Chats page with sample data, in a window that is never shown.
// Build: swiftc everything in Sources except main.swift, plus this file. Usage: chat_harness <out.png> [join]
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "/tmp/chats.png"
let join = CommandLine.arguments.contains("join")

@MainActor func run() {
    let s = ChatStore.shared
    func msg(_ id: Int, _ room: String, _ a: String, _ b: String, _ t: String, file: String? = nil) -> ChatMessage {
        ChatMessage(id: id, room: room, author: a, body: b, file: file.map { _ in "f0000000000000001" }, file_name: file, file_size: file.map { _ in 2380 },
                    created: "2026-12-13T\(t):00Z", seq: id, file_ok: 1)
    }
    let rooms = [
        ChatRoom(id: "r1", kind: "group", name: "Hackathon", created_by: "Kush", created: "", seq: 6, members: ["Aayush", "Chhavi", "Kush", "Naman"]),
        ChatRoom(id: "r2", kind: "dm", name: "", created_by: "Kush", created: "", seq: 3, members: ["Kush", "Naman"]),
        ChatRoom(id: "r3", kind: "agent", name: "Hackathon agents", created_by: "Kush", created: "", seq: 8, members: ["Aayush", "Kush", "Naman"]),
    ]
    let ms = ["r1": [msg(4, "r1", "Naman", "who's doing the pitch deck?", "18:02"),
                     msg(5, "r1", "Aayush", "I can, send me the **feature list**", "18:03"),
                     msg(6, "r1", "Kush", "on it — putting the spec in the agent corner", "18:05")],
              "r2": [msg(3, "r2", "Naman", "bro the API key is in the env file", "17:40")],
              "r3": [msg(7, "r3", "Kush", "", "18:06", file: "spec.md"), msg(8, "r3", "Naman", "my agent picked it up 👍", "18:09")]]
    s.loadPreview(rooms: join ? [] : rooms, messages: join ? [:] : ms, me: "Kush", members: ["Aayush", "Chhavi", "Kush", "Naman"])
    s.openRoom = "r1"
    let view: AnyView = join ? AnyView(ChatJoinView(store: s)) : AnyView(ChatsView(store: s))
    let host = NSHostingView(rootView: view.frame(width: 900, height: 600).background(Color(white: 0.08)).environment(\.colorScheme, .dark))
    let w = NSWindow(contentRect: NSRect(x: -3000, y: -3000, width: 900, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
    w.appearance = NSAppearance(named: .darkAqua)
    w.contentView = host
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.6))
    host.layoutSubtreeIfNeeded()
    guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
    host.cacheDisplay(in: host.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out))
    print("wrote", out)
}
NSApplication.shared.setActivationPolicy(.prohibited)
MainActor.assumeIsolated { run() }
