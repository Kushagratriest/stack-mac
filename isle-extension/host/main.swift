import Foundation

// Native messaging host for the Stack Island extension: Brave ⇄ Stack, on this Mac only.
// In: length-prefixed JSON from the extension → a distributed notification to Stack (the frame goes to a cache file).
// Out: Stack's commands (play/pause/seek) → length-prefixed JSON back to the extension.
let center = DistributedNotificationCenter.default()
let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Stack")
try? FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
let out = FileHandle.standardOutput
import AppKit
// which browser started us (so Stack can bring the right one forward for picture in picture)
let browser = NSRunningApplication(processIdentifier: getppid())?.bundleIdentifier ?? ""

center.addObserver(forName: Notification.Name("com.user.stack.isle.videocmd"), object: nil, queue: .main) { n in
    guard let s = n.object as? String, let d = s.data(using: .utf8) else { return }
    var len = UInt32(d.count).littleEndian
    out.write(Data(bytes: &len, count: 4)); out.write(d)
}

Thread {
    let input = FileHandle.standardInput
    var shot = 0
    while true {
        let head = input.readData(ofLength: 4)
        guard head.count == 4 else { exit(0) }                         // Brave closed the port
        let n = head.withUnsafeBytes { $0.load(as: UInt32.self) }
        let body = input.readData(ofLength: Int(UInt32(littleEndian: n)))
        guard var m = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else { continue }
        if let t = m["thumb"] as? String, let comma = t.firstIndex(of: ","), let jpg = Data(base64Encoded: String(t[t.index(after: comma)...])) {
            shot += 1
            let file = cache.appendingPathComponent("isle-video-\(shot % 2).jpg")
            if (try? jpg.write(to: file)) != nil { m["thumb"] = file.path }
        } else { m["thumb"] = "" }
        m["browser"] = browser
        guard let d = try? JSONSerialization.data(withJSONObject: m), let s = String(data: d, encoding: .utf8) else { continue }
        DispatchQueue.main.async { center.postNotificationName(Notification.Name("com.user.stack.isle.video"), object: s, userInfo: nil, deliverImmediately: true) }
    }
}.start()
RunLoop.main.run()
