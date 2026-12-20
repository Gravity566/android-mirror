import Foundation
import UserNotifications

struct CompanionError: Error {
    let code: Int
    let message: String
}

/// Talks to the Android Mirror phone app over the local network.
final class Companion {
    let base: String
    let token: String?

    init(host: String, token: String?) {
        base = "http://" + (host.contains(":") ? host : host + ":8765")
        self.token = token
    }

    func call(_ path: String, method: String = "GET", query: [String: String] = [:], body: [String: Any]? = nil, timeout: TimeInterval = 6) async throws -> Any {
        guard var comps = URLComponents(string: base + path) else { throw CompanionError(code: 0, message: tr("Bad address")) }
        if !query.isEmpty { comps.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        guard let url = comps.url else { throw CompanionError(code: 0, message: tr("Bad address")) }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = method
        if let t = token { req.setValue("Bearer " + t, forHTTPHeaderField: "Authorization") }
        if let b = body {
            req.httpBody = try JSONSerialization.data(withJSONObject: b)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let obj = try? JSONSerialization.jsonObject(with: data)
        if code != 200 {
            throw CompanionError(code: code, message: (obj as? [String: Any])?["error"] as? String ?? "HTTP \(code)")
        }
        return obj ?? [:]
    }

    func get(_ path: String, query: [String: String] = [:], timeout: TimeInterval = 6) async throws -> Any { try await call(path, query: query, timeout: timeout) }
    func post(_ path: String, _ body: [String: Any]) async throws -> Any { try await call(path, method: "POST", body: body) }
}

/// Stores small secrets in a private file (owner-only). A rebuilt, unsigned app can't reliably reopen
/// its own Keychain items, which made the app ask for the pairing code on every launch.
enum Keychain {
    private static var dir: URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AndroidMirror", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        return d
    }
    private static func file(_ key: String) -> URL { dir.appendingPathComponent(key) }

    static func set(_ key: String, _ value: String) {
        let f = file(key)
        try? Data(value.utf8).write(to: f, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: f.path)
    }
    static func get(_ key: String) -> String? {
        guard let d = try? Data(contentsOf: file(key)) else { return nil }
        let s = String(decoding: d, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }
    static func delete(_ key: String) { try? FileManager.default.removeItem(at: file(key)) }
}

func requestNotificationPermission() {
    guard Bundle.main.bundleIdentifier != nil else { return }
    UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
}

func notifyMac(_ title: String, _ body: String) {
    guard Bundle.main.bundleIdentifier != nil else { return }
    let c = UNMutableNotificationContent()
    c.title = title
    c.body = body
    c.sound = .default
    UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
}

func jsonNum(_ v: Any?) -> Double { (v as? NSNumber)?.doubleValue ?? 0 }
