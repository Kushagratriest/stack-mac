import Foundation

/// Talks to Stack's Python engine (sorter_app.py) directly, with the same JSON actions the web page
/// uses (POST /api/<name>). Native screens use this instead of the page; the engine stays the one
/// place that owns the data (the MCP tools and agents read the same files).
final class StackAPI {
    static let shared = StackAPI()
    private(set) var base: URL?
    private var token = ""

    /// From the URL the server prints at start: http://127.0.0.1:PORT/?t=TOKEN
    func configure(from url: URL) {
        let c = URLComponents(url: url, resolvingAgainstBaseURL: false)
        token = c?.queryItems?.first(where: { $0.name == "t" })?.value ?? ""
        if let host = c?.host, let port = c?.port { base = URL(string: "http://\(host):\(port)") }
    }

    struct Failure: LocalizedError { let errorDescription: String? }

    /// Native screens call this after they changed something, so everything showing that data reloads
    /// (AppCore re-reads the engine for the timer, counts, reminders and the island).
    var onChange: () -> Void = {}
    func changed() { DispatchQueue.main.async { self.onChange() } }

    /// Set by AppDelegate: shows a page.
    var onGo: (String) -> Void = { _ in }
    /// Switch the app to another page (study, todo, claude, organizer, overview, review, tidy, activity, try, settings).
    func go(_ route: String) {
        let safe = route.filter { $0.isLetter }
        DispatchQueue.main.async { self.onGo(safe) }
    }
    /// An engine thumbnail (GET /thumb/<id>).
    func thumbURL(_ id: String) -> URL? {
        guard let base else { return nil }
        var c = URLComponents(url: base.appendingPathComponent("thumb/\(id)"), resolvingAgainstBaseURL: false)
        c?.queryItems = [URLQueryItem(name: "t", value: token)]
        return c?.url
    }

    func call(_ name: String, _ body: [String: Any] = [:]) async throws -> [String: Any] {
        guard let base else { throw Failure(errorDescription: "Stack's engine hasn't started yet.") }
        var req = URLRequest(url: base.appendingPathComponent("api/\(name)"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(token, forHTTPHeaderField: "X-Token")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        req.timeoutInterval = 30
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw Failure(errorDescription: "Stack's engine refused the request.") }
        return (try JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    func call<T: Decodable>(_ name: String, _ body: [String: Any] = [:], as type: T.Type) async throws -> T {
        let raw = try await call(name, body)
        return try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: raw))
    }
}
