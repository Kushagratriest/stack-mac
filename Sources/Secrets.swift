import Foundation

/// Stack's own keys (team chat keys, the Spotify refresh token) in one private file:
/// ~/Library/Application Support/Stack/secrets.json, readable only by your user (0600, folder 0700).
///
/// Why not the Keychain: Stack is signed with a local certificate that has no Apple team ID, and for such
/// apps macOS ties Keychain access to the exact build, so every update asked for your login password.
/// The Windows version keeps its keys the same way (team.json in your profile).
enum StackSecrets {
    private static let url: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Stack", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("secrets.json")
    }()
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [String: String]?

    private static func load() -> [String: String] {
        if let c = cache { return c }
        let d = (try? Data(contentsOf: url)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: String] } ?? [:]
        cache = d
        return d
    }

    static func get(_ name: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        return load()[name].flatMap { $0.isEmpty ? nil : $0 }
    }

    static func set(_ name: String, _ value: String?) {
        lock.lock(); defer { lock.unlock() }
        var d = load()
        d[name] = value
        cache = d
        guard let data = try? JSONSerialization.data(withJSONObject: d, options: [.sortedKeys]) else { return }
        let tmp = url.appendingPathExtension("tmp")
        FileManager.default.createFile(atPath: tmp.path, contents: data, attributes: [.posixPermissions: 0o600])
        _ = try? FileManager.default.replaceItemAt(url, withItemAt: tmp)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.deletingLastPathComponent().path)
    }
}
