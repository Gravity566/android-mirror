import AppKit
import ApplicationServices
import CoreImage
import CoreMedia
import Foundation
import Network
import ScreenCaptureKit

// MARK: - Tiny HTTP server (local network only)

struct HTTPRequest {
    var method: String
    var path: String
    var query: [String: String]
    var headers: [String: String]
    var body: Data
}

struct HTTPResponse {
    var status = 200
    var headers: [String: String] = [:]
    var body = Data()
}

func jsonResponse(_ obj: Any, status: Int = 200) -> HTTPResponse {
    let data = (try? JSONSerialization.data(withJSONObject: obj)) ?? Data("{}".utf8)
    return HTTPResponse(status: status, headers: ["Content-Type": "application/json"], body: data)
}

func isLocalPeer(_ e: NWEndpoint) -> Bool {
    guard case let .hostPort(host, _) = e else { return false }
    let h = "\(host)".lowercased().components(separatedBy: "%")[0].replacingOccurrences(of: "::ffff:", with: "")
    if h == "::1" || h.hasPrefix("127.") || h.hasPrefix("10.") || h.hasPrefix("192.168.") || h.hasPrefix("169.254.")
        || h.hasPrefix("fe80:") || h.hasPrefix("fc") || h.hasPrefix("fd") { return true }
    if h.hasPrefix("172."), let second = Int(h.split(separator: ".").dropFirst().first ?? ""), (16...31).contains(second) { return true }
    return false
}

final class MiniHTTPServer {
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "mini.http")
    var handler: ((HTTPRequest, NWConnection) async -> HTTPResponse)?
    var onFailure: ((String) -> Void)?

    func start(port: UInt16) throws {
        let l = try NWListener(using: .tcp, on: NWEndpoint.Port(rawValue: port)!)
        l.newConnectionHandler = { [weak self] c in
            c.start(queue: self?.queue ?? .main)
            self?.receive(c, Data())
        }
        l.stateUpdateHandler = { [weak self] state in
            if case let .failed(err) = state { self?.onFailure?("\(err)") }
        }
        l.start(queue: queue)
        listener = l
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    private func receive(_ c: NWConnection, _ buf: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            guard let self else { return }
            var buffer = buf
            if let d = data { buffer.append(d) }
            if buffer.count > 1_000_000 { c.cancel(); return }
            if let req = Self.parse(buffer) {
                Task {
                    let resp = await self.handler?(req, c) ?? HTTPResponse(status: 503)
                    self.send(c, resp)
                }
            } else if error != nil || done {
                c.cancel()
            } else {
                self.receive(c, buffer)
            }
        }
    }

    static func parse(_ data: Data) -> HTTPRequest? {
        guard let split = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(decoding: data[data.startIndex..<split.lowerBound], as: UTF8.self)
        var lines = head.components(separatedBy: "\r\n")
        let first = lines.removeFirst().split(separator: " ")
        guard first.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for l in lines {
            if let i = l.firstIndex(of: ":") {
                headers[l[..<i].lowercased()] = l[l.index(after: i)...].trimmingCharacters(in: .whitespaces)
            }
        }
        let len = Int(headers["content-length"] ?? "0") ?? 0
        guard data.distance(from: split.upperBound, to: data.endIndex) >= len else { return nil }
        let body = data[split.upperBound..<data.index(split.upperBound, offsetBy: len)]
        let comps = URLComponents(string: "http://x" + String(first[1]))
        var query: [String: String] = [:]
        for item in comps?.queryItems ?? [] { query[item.name] = item.value ?? "" }
        return HTTPRequest(method: String(first[0]), path: comps?.path ?? "/", query: query, headers: headers, body: Data(body))
    }

    private func send(_ c: NWConnection, _ r: HTTPResponse) {
        let names = [200: "OK", 204: "No Content", 400: "Bad Request", 401: "Unauthorized", 403: "Forbidden", 404: "Not Found", 503: "Unavailable"]
        var head = "HTTP/1.1 \(r.status) \(names[r.status] ?? "OK")\r\nContent-Length: \(r.body.count)\r\nConnection: close\r\n"
        for (k, v) in r.headers { head += "\(k): \(v)\r\n" }
        head += "\r\n"
        var out = Data(head.utf8)
        out.append(r.body)
        c.send(content: out, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in c.cancel() })
    }
}

// MARK: - Screen capture (only runs while a phone is asking for frames)

final class ScreenFeed: NSObject, SCStreamOutput, SCStreamDelegate {
    private var stream: SCStream?
    private let lock = NSLock()
    private var latest: CIImage?
    private var seq = 0
    private var cached: (Int, Data)?
    private let ci = CIContext()
    private var starting = false
    private var lastAsk = Date.distantPast
    var lastError = ""
    var size = CGSize.zero

    func frame(after: Int, timeout: TimeInterval) async -> (Int, Data)? {
        lock.lock(); lastAsk = Date(); lock.unlock()
        await ensureRunning()
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if let r = current(after: after) { return r }
            try? await Task.sleep(nanoseconds: 40_000_000)
        }
        return nil
    }

    private func current(after: Int) -> (Int, Data)? {
        lock.lock(); defer { lock.unlock() }
        guard let img = latest, seq > after else { return nil }
        if let c = cached, c.0 == seq { return c }
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let data = ci.jpegRepresentation(of: img, colorSpace: cs,
                                               options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.7])
        else { return nil }
        cached = (seq, data)
        return cached
    }

    private func ensureRunning() async {
        lock.lock()
        if stream != nil || starting { lock.unlock(); return }
        starting = true
        lock.unlock()
        defer { lock.lock(); starting = false; lock.unlock() }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) ?? content.displays.first else {
                lastError = tr("No display found.")
                return
            }
            let scale = min(1.0, 2000.0 / Double(display.width))
            let cfg = SCStreamConfiguration()
            cfg.width = max(2, Int(Double(display.width) * scale))
            cfg.height = max(2, Int(Double(display.height) * scale))
            cfg.minimumFrameInterval = CMTime(value: 1, timescale: 12)
            cfg.pixelFormat = kCVPixelFormatType_32BGRA
            cfg.showsCursor = true
            cfg.queueDepth = 3
            let s = SCStream(filter: SCContentFilter(display: display, excludingWindows: []), configuration: cfg, delegate: self)
            try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: DispatchQueue(label: "screenfeed"))
            try await s.startCapture()
            lock.lock(); stream = s; size = CGSize(width: cfg.width, height: cfg.height); lock.unlock()
            lastError = ""
        } catch {
            lastError = tr("Screen Recording isn't allowed yet. %@", error.localizedDescription)
        }
    }

    func stopIfIdle(after seconds: TimeInterval) {
        lock.lock(); let idle = Date().timeIntervalSince(lastAsk) > seconds; lock.unlock()
        if idle { stop() }
    }

    func stop() {
        lock.lock()
        let s = stream
        stream = nil
        latest = nil
        cached = nil
        lock.unlock()
        if let s { Task { try? await s.stopCapture() } }
    }

    func stream(_ s: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sb.isValid,
              let info = (CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
              let raw = info[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete,
              let pb = CMSampleBufferGetImageBuffer(sb) else { return }
        lock.lock(); latest = CIImage(cvPixelBuffer: pb); seq += 1; lock.unlock()
    }

    func stream(_ s: SCStream, didStopWithError error: Error) {
        lock.lock(); stream = nil; lock.unlock()
    }
}

// MARK: - Mouse and keyboard from the phone

final class MacInput {
    private let keys: [String: CGKeyCode] = [
        "return": 36, "tab": 48, "space": 49, "delete": 51, "escape": 53, "left": 123, "right": 124, "down": 125, "up": 126,
        "forwarddelete": 117, "home": 115, "end": 119,
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14,
        "r": 15, "y": 16, "t": 17, "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38, "k": 40, "n": 45, "m": 46,
    ]

    private func point(_ o: [String: Any]) -> CGPoint {
        let b = CGDisplayBounds(CGMainDisplayID())
        let x = min(max(jsonNum(o["x"]), 0), 1), y = min(max(jsonNum(o["y"]), 0), 1)
        return CGPoint(x: b.minX + x * b.width, y: b.minY + y * b.height)
    }

    private func mouse(_ type: CGEventType, _ p: CGPoint, _ button: CGMouseButton = .left, clicks: Int64 = 1) {
        guard let e = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: button) else { return }
        e.setIntegerValueField(.mouseEventClickState, value: clicks)
        e.post(tap: .cghidEventTap)
    }

    func handle(_ o: [String: Any]) {
        switch o["type"] as? String {
        case "mouse":
            let p = point(o)
            switch o["action"] as? String {
            case "move": mouse(.mouseMoved, p)
            case "down": mouse(.leftMouseDown, p)
            case "drag": mouse(.leftMouseDragged, p)
            case "up": mouse(.leftMouseUp, p)
            case "click": mouse(.mouseMoved, p); mouse(.leftMouseDown, p); mouse(.leftMouseUp, p)
            case "click2": mouse(.leftMouseDown, p, clicks: 2); mouse(.leftMouseUp, p, clicks: 2)
            case "rclick": mouse(.mouseMoved, p); mouse(.rightMouseDown, p, .right); mouse(.rightMouseUp, p, .right)
            default: break
            }
        case "scroll":
            let dy = Int32(max(-400, min(400, jsonNum(o["dy"])))), dx = Int32(max(-400, min(400, jsonNum(o["dx"]))))
            CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0)?.post(tap: .cghidEventTap)
        case "text":
            guard let text = o["text"] as? String else { return }
            for ch in text.prefix(200) {
                var u = Array(String(ch).utf16)
                for down in [true, false] {
                    let e = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down)
                    e?.keyboardSetUnicodeString(stringLength: u.count, unicodeString: &u)
                    e?.post(tap: .cghidEventTap)
                }
            }
        case "key":
            guard let name = (o["key"] as? String)?.lowercased(), let code = keys[name] else { return }
            var flags: CGEventFlags = []
            for m in (o["mods"] as? [String]) ?? [] {
                switch m {
                case "cmd": flags.insert(.maskCommand)
                case "shift": flags.insert(.maskShift)
                case "option": flags.insert(.maskAlternate)
                case "control": flags.insert(.maskControl)
                default: break
                }
            }
            for down in [true, false] {
                let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
                e?.flags = flags
                e?.post(tap: .cghidEventTap)
            }
        default: break
        }
    }
}

// MARK: - Sharing core (thread-safe)

final class ShareCore {
    private let lock = NSLock()
    private var _token = ""
    private var _sharing = false
    private var _control = true
    private var _lastActivity = Date.distantPast
    private var _lastFrame = Date.distantPast
    private var watcher: Task<Void, Never>?
    let server = MiniHTTPServer()
    let feed = ScreenFeed()
    let input = MacInput()
    var onIdleStop: (() -> Void)?

    var token: String { lock.lock(); defer { lock.unlock() }; return _token }
    var sharing: Bool { lock.lock(); defer { lock.unlock() }; return _sharing }
    var control: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _control }
        set { lock.lock(); _control = newValue; lock.unlock() }
    }
    var viewerActive: Bool { lock.lock(); defer { lock.unlock() }; return Date().timeIntervalSince(_lastFrame) < 6 }

    func start(port: UInt16) throws {
        var bytes = [UInt8](repeating: 0, count: 24)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        lock.lock(); _token = bytes.map { String(format: "%02x", $0) }.joined(); _sharing = true; _lastActivity = Date(); lock.unlock()
        server.handler = { [weak self] req, conn in await self?.route(req, conn) ?? HTTPResponse(status: 503) }
        try server.start(port: port)
        watcher = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard let self, self.sharing else { return }
                self.feed.stopIfIdle(after: 10)
                self.lock.lock(); let idle = Date().timeIntervalSince(self._lastActivity); self.lock.unlock()
                if idle > 30 * 60 { self.onIdleStop?(); return }
            }
        }
    }

    func stop() {
        lock.lock(); _sharing = false; _token = ""; lock.unlock()
        watcher?.cancel()
        server.stop()
        feed.stop()
    }

    private func authorized(_ r: HTTPRequest) -> Bool {
        let t = token
        guard !t.isEmpty, let h = r.headers["authorization"], h.hasPrefix("Bearer ") else { return false }
        let a = Array(h.dropFirst(7).utf8), b = Array(t.utf8)
        guard a.count == b.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<a.count { diff |= a[i] ^ b[i] }
        return diff == 0
    }

    private func route(_ r: HTTPRequest, _ c: NWConnection) async -> HTTPResponse {
        guard isLocalPeer(c.endpoint) else { return HTTPResponse(status: 403) }
        guard sharing, authorized(r) else { return jsonResponse(["error": tr("Not allowed")], status: 401) }
        lock.lock(); _lastActivity = Date(); lock.unlock()
        switch (r.method, r.path) {
        case ("GET", "/info"):
            let b = CGDisplayBounds(CGMainDisplayID())
            return jsonResponse(["width": Int(b.width), "height": Int(b.height), "control": control])
        case ("GET", "/frame"):
            let after = Int(r.query["after"] ?? "0") ?? 0
            guard let f = await feed.frame(after: after, timeout: 4) else { return HTTPResponse(status: 204) }
            lock.lock(); _lastFrame = Date(); lock.unlock()
            return HTTPResponse(status: 200, headers: ["Content-Type": "image/jpeg", "X-Seq": String(f.0)], body: f.1)
        case ("POST", "/input"):
            guard control else { return jsonResponse(["error": tr("View only")], status: 403) }
            guard AXIsProcessTrusted() else { return jsonResponse(["error": tr("Accessibility not allowed on the Mac")], status: 403) }
            if let o = (try? JSONSerialization.jsonObject(with: r.body)) as? [String: Any] { input.handle(o) }
            return jsonResponse(["ok": true])
        default:
            return HTTPResponse(status: 404)
        }
    }
}

// MARK: - What the interface uses

@MainActor
final class MacShare: ObservableObject {
    @Published var sharing = false
    @Published var allowControl = true { didSet { core.control = allowControl } }
    @Published var viewerActive = false
    @Published var screenOK = false
    @Published var accessOK = false
    @Published var error = ""
    let port: UInt16 = 8766
    private let core = ShareCore()
    private var watcher: Task<Void, Never>?
    var token: String { core.token }
    var onAutoStop: (() -> Void)?

    func refreshPermissions() {
        screenOK = CGPreflightScreenCaptureAccess()
        accessOK = AXIsProcessTrusted()
    }

    func askScreen() {
        if !CGPreflightScreenCaptureAccess() { _ = CGRequestScreenCaptureAccess() }
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
    }

    func askAccess() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    func start() -> Bool {
        error = ""
        core.control = allowControl
        core.onIdleStop = { [weak self] in Task { @MainActor in self?.stop(); self?.onAutoStop?() } }
        core.server.onFailure = { [weak self] msg in Task { @MainActor in self?.error = tr("Sharing stopped: ") + msg; self?.stop() } }
        do { try core.start(port: port) } catch {
            self.error = tr("Couldn't start sharing: %@", error.localizedDescription)
            return false
        }
        sharing = true
        watcher = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard let self else { return }
                self.refreshPermissions()
                self.viewerActive = self.core.viewerActive
            }
        }
        return true
    }

    func stop() {
        core.stop()
        watcher?.cancel()
        sharing = false
        viewerActive = false
    }
}

// MARK: - This Mac's Wi-Fi address

func localIPAddress(preferNear phone: String = "") -> String? {
    var ifaddr: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
    defer { freeifaddrs(ifaddr) }
    var all: [(String, String)] = []
    for p in sequence(first: first, next: { $0.pointee.ifa_next }) {
        let i = p.pointee
        guard let addr = i.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET),
              (i.ifa_flags & UInt32(IFF_UP)) != 0, (i.ifa_flags & UInt32(IFF_LOOPBACK)) == 0 else { continue }
        let name = String(cString: i.ifa_name)
        guard name.hasPrefix("en") else { continue }
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
        all.append((name, String(cString: host)))
    }
    let prefix = phone.split(separator: ".").prefix(3).joined(separator: ".")
    if !prefix.isEmpty, let near = all.first(where: { $0.1.hasPrefix(prefix + ".") }) { return near.1 }
    return all.first(where: { $0.0 == "en0" })?.1 ?? all.first?.1
}
