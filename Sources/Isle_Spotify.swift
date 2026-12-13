import Cocoa
import Network
import CryptoKit
import Security

// MARK: - The music card's heart, for real: Spotify's official Web API with a PKCE login (no password, no secret).
// One-time: Kush creates an app on developer.spotify.com (redirect http://127.0.0.1:43811/callback) and Stack keeps its
// Client ID in defaults (`spotifyClientID`). The refresh token lives in Stack's secrets file (Secrets.swift). Requests only on a song change
// (is it liked?) and on a tap (like / unlike): nothing polls.

@MainActor
final class IsleSpotify {
    static let shared = IsleSpotify()
    static let redirect = "http://127.0.0.1:43811/callback"
    private var access: (token: String, until: Date)?
    private var verifier = ""
    private var listener: NWListener?
    private var pending: [(Bool) -> Void] = []

    var clientID: String? { UserDefaults.standard.string(forKey: "spotifyClientID").flatMap { $0.isEmpty ? nil : $0 } }
    var connected: Bool { Keychain.get() != nil }

    // MARK: login (opens Spotify's own consent page in the browser; a one-shot listener on 127.0.0.1 takes the code)
    func login(_ done: @escaping (Bool) -> Void) {
        guard let id = clientID else { done(false); return }
        pending.append(done)
        guard listener == nil else { return }
        verifier = Self.random(64)
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
        var c = URLComponents(string: "https://accounts.spotify.com/authorize")!
        c.queryItems = [.init(name: "client_id", value: id), .init(name: "response_type", value: "code"),
                        .init(name: "redirect_uri", value: Self.redirect), .init(name: "code_challenge_method", value: "S256"),
                        .init(name: "code_challenge", value: challenge),
                        .init(name: "scope", value: "user-library-read user-library-modify user-read-currently-playing")]
        do {
            let l = try NWListener(using: .tcp, on: 43811)
            l.newConnectionHandler = { [weak self] conn in
                conn.start(queue: .main)
                conn.receive(minimumIncompleteLength: 1, maximumLength: 8192) { data, _, _, _ in
                    let req = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                    let path = req.split(separator: " ").dropFirst().first.map(String.init) ?? ""
                    let code = URLComponents(string: "http://x" + path)?.queryItems?.first { $0.name == "code" }?.value
                    let body = code == nil ? "Stack couldn't connect to Spotify. You can close this tab." : "Stack is connected to Spotify. You can close this tab."
                    let resp = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nConnection: close\r\n\r\n<html><body style=\"font:16px -apple-system;padding:40px\">\(body)</body></html>"
                    conn.send(content: Data(resp.utf8), completion: .contentProcessed { _ in conn.cancel() })
                    MainActor.assumeIsolated {
                        guard let self, path.hasPrefix("/callback") else { return }
                        self.listener?.cancel(); self.listener = nil
                        Task { await self.finishLogin(code) }
                    }
                }
            }
            l.start(queue: .main)
            listener = l
            NSWorkspace.shared.open(c.url!)
            // give up after 3 minutes
            DispatchQueue.main.asyncAfter(deadline: .now() + 180) { [weak self] in
                guard let self, self.listener != nil else { return }
                self.listener?.cancel(); self.listener = nil; self.finish(false)
            }
        } catch { finish(false) }
    }
    private func finishLogin(_ code: String?) async {
        guard let code, let id = clientID else { finish(false); return }
        let ok = await token(["grant_type": "authorization_code", "code": code, "redirect_uri": Self.redirect, "client_id": id, "code_verifier": verifier])
        finish(ok)
    }
    private func finish(_ ok: Bool) { let p = pending; pending = []; p.forEach { $0(ok) } }

    private func token(_ form: [String: String]) async -> Bool {
        var req = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = form.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")" }.joined(separator: "&").data(using: .utf8)
        guard let (d, r) = try? await URLSession.shared.data(for: req), (r as? HTTPURLResponse)?.statusCode == 200,
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let at = j["access_token"] as? String else { return false }
        access = (at, Date().addingTimeInterval(Double(j["expires_in"] as? Int ?? 3600) - 60))
        if let rt = j["refresh_token"] as? String { Keychain.set(rt) }
        return true
    }
    private func bearer() async -> String? {
        if let a = access, a.until > Date() { return a.token }
        guard let rt = Keychain.get(), let id = clientID else { return nil }
        return await token(["grant_type": "refresh_token", "refresh_token": rt, "client_id": id]) ? access?.token : nil
    }

    // MARK: API
    private func call(_ method: String, _ path: String) async -> (Int, Data)? {
        guard let t = await bearer(), let u = URL(string: "https://api.spotify.com/v1" + path) else { return nil }
        var req = URLRequest(url: u); req.httpMethod = method
        req.setValue("Bearer \(t)", forHTTPHeaderField: "Authorization")
        guard let (d, r) = try? await URLSession.shared.data(for: req) else { return nil }
        return ((r as? HTTPURLResponse)?.statusCode ?? 0, d)
    }
    /// The playing track's id (Spotify's own view of what's playing).
    func currentID() async -> String? {
        guard let (s, d) = await call("GET", "/me/player/currently-playing"), s == 200,
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let item = j["item"] as? [String: Any] else { return nil }
        return item["id"] as? String
    }
    // Spotify's library endpoints (/me/library, by URI); the older /me/tracks ones answer 403 for new apps.
    func isLiked(_ id: String) async -> Bool? {
        guard let (s, d) = await call("GET", "/me/library/contains?uris=spotify:track:\(id)"), s == 200,
              let a = try? JSONSerialization.jsonObject(with: d) as? [Bool] else { return nil }
        return a.first
    }
    func setLiked(_ id: String, _ on: Bool) async -> Bool {
        guard let (s, _) = await call(on ? "PUT" : "DELETE", "/me/library?uris=spotify:track:\(id)") else { return false }
        return (200..<300).contains(s)
    }

    static func random(_ n: Int) -> String {
        let chars = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return String((0..<n).map { _ in chars[Int.random(in: 0..<chars.count)] })
    }

    /// The refresh token, in Stack's private secrets file (the Keychain asked for your password after every update).
    enum Keychain {
        static func set(_ v: String) { StackSecrets.set("spotify:refresh-token", v) }
        static func get() -> String? { StackSecrets.get("spotify:refresh-token") }
    }
}

extension Data {
    var base64URL: String { base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }
}
