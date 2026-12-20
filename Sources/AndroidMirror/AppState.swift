import Foundation
import SwiftUI

@MainActor
final class AppState: ObservableObject {
    @Published var devices: [Device] = []
    @Published var selected: String?
    @Published var adbPath: String? = Tools.adb
    @Published var scrcpyPath: String? = Tools.scrcpy
    @Published var mirroring = false
    @Published var callState: CallState = .idle
    @Published var incomingNumber = ""
    @Published var conversations: [Conversation] = []
    @Published var calls: [CallEntry] = []
    @Published var notifications: [PhoneNotification] = []
    @Published var status = ""
    @Published var lang: String = currentLang {
        didSet { currentLang = lang; UserDefaults.standard.set(lang, forKey: "lang") }
    }
    @Published var setupLog = ""
    @Published var installing = false

    @Published var stayAwake = true
    @Published var screenOff = false
    @Published var alwaysOnTop = false
    @Published var maxSize = 1280

    // Phone app (companion) connection
    @Published var phoneHost = UserDefaults.standard.string(forKey: "phoneHost") ?? ""
    @Published var paired = false
    @Published var companionOnline = false
    @Published var pairingError = ""
    @Published var phoneReachable = false
    @Published var skipPairing = false
    @Published var contacts: [Contact] = []
    @Published var openAddress: String?
    @Published var messageTarget: String?
    private var companion: Companion?
    private var lastSmsVersion = -1
    private var lastNotifVersion = -1
    private var seenNotifKeys = Set<String>()
    private var notifiedRing = false
    private var lastStateHash = ""
    let mac = MacShare()
    private var lastAutoConnect = Date.distantPast
    @Published var autoConnecting = false
    @Published var needAdb = false

    private var scrcpyProcess: Process?
    private var pollTask: Task<Void, Never>?

    var adb: ADB { ADB(serial: selected) }
    var device: Device? { devices.first { $0.serial == selected } }
    var ready: Bool { device?.ready == true }
    var connected: Bool { companionOnline || ready }

    init() {
        if let t = Keychain.get("phoneToken"), !phoneHost.isEmpty {
            companion = Companion(host: phoneHost, token: t)
            paired = true
        }
    }

    func start() {
        guard pollTask == nil else { return }
        requestNotificationPermission()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                let fast = await self?.tick() ?? false
                try? await Task.sleep(nanoseconds: fast ? 300_000_000 : 3_000_000_000)
            }
        }
    }

    /// Returns true when the phone app answered, so the loop can go straight back to waiting for news.
    private func tick() async -> Bool {
        adbPath = Tools.adb
        scrcpyPath = Tools.scrcpy
        // adb is only needed for screen mirroring or cable-only use, so skip it otherwise (saves a process every few seconds).
        if needAdb || phoneHost.isEmpty || skipPairing { await refreshDevices() }
        if paired { await companionTick() } else { await probePhone() }
        if ready && !companionOnline { await pollCall() }
        if phoneHost.isEmpty && ready { await detectPhoneIP() }
        // Only loop fast when the phone really supports waiting (older phone app versions don't send a hash).
        return paired && companionOnline && !lastStateHash.isEmpty
    }

    // MARK: Phone app

    private func detectPhoneIP() async {
        let r = await adb.shell("ip -f inet addr show wlan0")
        if let ip = r.out.components(separatedBy: "inet ").dropFirst().first?.split(separator: "/").first {
            phoneHost = String(ip)
        }
    }

    func probePhone() async {
        let h = phoneHost.trimmingCharacters(in: .whitespaces)
        guard !h.isEmpty else { phoneReachable = false; return }
        do {
            _ = try await Companion(host: h, token: nil).get("/state")
            phoneReachable = true
        } catch let e as CompanionError {
            phoneReachable = e.code == 401
        } catch {
            phoneReachable = false
        }
    }

    func pair(host: String, code: String) async {
        pairingError = ""
        let h = host.trimmingCharacters(in: .whitespaces)
        let c = code.trimmingCharacters(in: .whitespaces)
        guard !h.isEmpty, !c.isEmpty else { pairingError = tr("Enter the phone address and the code."); return }
        do {
            let r = try await Companion(host: h, token: nil).post("/pair", ["code": c]) as? [String: Any]
            guard let token = r?["token"] as? String else { pairingError = tr("Unexpected reply from phone."); return }
            Keychain.set("phoneToken", token)
            UserDefaults.standard.set(h, forKey: "phoneHost")
            phoneHost = h
            companion = Companion(host: h, token: token)
            paired = true
            companionOnline = true
            lastSmsVersion = -1
            lastNotifVersion = -1
            status = tr("Paired with %@.", r?["device"] as? String ?? tr("your phone"))
        } catch let e as CompanionError {
            pairingError = e.code == 403 ? tr("That code is wrong. Check the number on your phone.") : e.message
        } catch {
            pairingError = tr("Can't reach your phone. Make sure the app shows a code and both are on the same Wi-Fi.")
        }
    }

    func unpair() {
        Keychain.delete("phoneToken")
        companion = nil
        paired = false
        companionOnline = false
        conversations = []; calls = []; notifications = []; contacts = []
    }

    private func companionTick() async {
        guard let c = companion else { return }
        do {
            // Long poll: the phone holds this request open until something changes (no repeated polling).
            let q: [String: String] = lastStateHash.isEmpty ? [:] : ["wait": "1", "h": lastStateHash]
            let s = try await c.get("/state", query: q, timeout: 40) as? [String: Any] ?? [:]
            lastStateHash = s["hash"] as? String ?? ""
            companionOnline = true
            let call = s["call"] as? String ?? "idle"
            callState = call == "ringing" ? .ringing : call == "offhook" ? .offhook : .idle
            incomingNumber = s["incoming"] as? String ?? ""
            if call == "ringing" {
                if !notifiedRing {
                    notifiedRing = true
                    notifyMac(tr("Incoming call"), incomingNumber.isEmpty ? tr("Your phone is ringing") : incomingNumber)
                }
            } else { notifiedRing = false }
            let sv = Int(jsonNum(s["smsVersion"]))
            if sv != lastSmsVersion {
                let first = lastSmsVersion < 0
                lastSmsVersion = sv
                await loadMessages()
                if !first, let top = conversations.first, !top.last.outgoing {
                    notifyMac(top.title, top.last.body)
                }
            }
            let nv = Int(jsonNum(s["notifVersion"]))
            if nv != lastNotifVersion {
                let first = lastNotifVersion < 0
                lastNotifVersion = nv
                await loadNotifications(announce: !first)
            }
            if let missing = s["missingPermissions"] as? [String], !missing.isEmpty {
                status = tr("Phone app needs permission: ") + missing.joined(separator: ", ")
            }
        } catch let e as CompanionError where e.code == 401 {
            status = tr("The phone forgot this Mac. Pair again.")
            unpair()
        } catch {
            companionOnline = false
            lastStateHash = ""
        }
    }

    // MARK: Mac on phone

    func startMacShare() async {
        mac.refreshPermissions()
        guard paired, companionOnline, let c = companion else {
            status = tr("Connect the phone app first. It must show Phone connected.")
            return
        }
        guard let host = localIPAddress(preferNear: phoneHost) else {
            status = tr("Couldn't find this Mac's Wi-Fi address. Is Wi-Fi on?")
            return
        }
        mac.onAutoStop = { [weak self] in
            Task { @MainActor in
                notifyMac("Android Mirror", tr("Sharing your Mac screen turned off after 30 idle minutes."))
                _ = try? await self?.companion?.post("/mac/unlink", [:])
            }
        }
        guard mac.start() else { return }
        do {
            _ = try await c.post("/mac/link", ["host": host, "port": Int(mac.port), "token": mac.token,
                                               "name": ProcessInfo.processInfo.hostName])
            status = tr("Your phone can open this Mac's screen now. In the phone app tap Open Mac screen.")
        } catch {
            mac.stop()
            status = tr("The phone app didn't answer. Open it on your phone and try again.")
        }
    }

    func stopMacShare() async {
        mac.stop()
        if companionOnline, let c = companion { _ = try? await c.post("/mac/unlink", [:]) }
        status = tr("Stopped sharing your Mac screen.")
    }

    func loadContacts() async {
        guard companionOnline, let c = companion else { return }
        if let arr = try? await c.get("/contacts") as? [[String: Any]] {
            contacts = arr.map { Contact(name: $0["name"] as? String ?? "", number: $0["number"] as? String ?? "") }
        }
    }

    func loadThread(_ address: String) async {
        openAddress = address
        guard companionOnline, let c = companion else { return }
        guard let arr = try? await c.get("/thread", query: ["address": address]) as? [[String: Any]], !arr.isEmpty else { return }
        let msgs = arr.map {
            SMS(address: address, date: Date(timeIntervalSince1970: jsonNum($0["date"]) / 1000),
                outgoing: $0["outgoing"] as? Bool ?? false, body: $0["body"] as? String ?? "")
        }
        if let i = conversations.firstIndex(where: { $0.address == address }) {
            conversations[i].messages = msgs
        } else {
            conversations.insert(Conversation(address: address, messages: msgs), at: 0)
        }
    }

    // MARK: Devices

    func refreshDevices() async {
        guard Tools.adb != nil else { return }
        let r = await ADB(serial: nil).run(["devices", "-l"])
        var list: [Device] = []
        for line in r.out.split(separator: "\n") {
            if line.hasPrefix("*") || line.hasPrefix("List of") { continue }
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard parts.count >= 2 else { continue }
            var model = parts[0]
            if let m = parts.first(where: { $0.hasPrefix("model:") }) {
                model = String(m.dropFirst(6)).replacingOccurrences(of: "_", with: " ")
            }
            list.append(Device(serial: parts[0], state: parts[1], model: model))
        }
        devices = list
        // On the Screen tab, try to bring the Wi-Fi debugging link back by itself (cable not needed if it is still on).
        if needAdb, !list.contains(where: { $0.ready }), !phoneHost.isEmpty,
           Date().timeIntervalSince(lastAutoConnect) > 10 {
            lastAutoConnect = Date()
            autoConnecting = true
            let host = phoneHost.contains(":") ? phoneHost : phoneHost + ":5555"
            _ = await ADB(serial: nil).run(["connect", host], timeout: 8)
            autoConnecting = false
            let again = await ADB(serial: nil).run(["devices", "-l"])
            var relist: [Device] = []
            for line in again.out.split(separator: "\n") {
                if line.hasPrefix("*") || line.hasPrefix("List of") { continue }
                let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
                guard parts.count >= 2 else { continue }
                var model = parts[0]
                if let m = parts.first(where: { $0.hasPrefix("model:") }) {
                    model = String(m.dropFirst(6)).replacingOccurrences(of: "_", with: " ")
                }
                relist.append(Device(serial: parts[0], state: parts[1], model: model))
            }
            devices = relist
        }
        list = devices
        if selected == nil || !list.contains(where: { $0.serial == selected }) {
            selected = list.first(where: { $0.ready })?.serial ?? list.first?.serial
        }
    }

    func connectWiFi(_ address: String) async {
        let a = address.trimmingCharacters(in: .whitespaces)
        guard !a.isEmpty else { return }
        let target = a.contains(":") ? a : a + ":5555"
        let r = await ADB(serial: nil).run(["connect", target], timeout: 15)
        status = (r.out + r.err).trimmingCharacters(in: .whitespacesAndNewlines)
        await refreshDevices()
    }

    /// Switch a USB-connected phone to Wi-Fi debugging.
    func switchToWiFi() async {
        guard ready else { status = tr("Connect the phone by USB first."); return }
        let route = await adb.shell("ip -f inet addr show wlan0")
        let ip = route.out.components(separatedBy: "inet ").dropFirst().first?
            .split(separator: "/").first.map(String.init)
        guard let ip else { status = tr("Could not find the phone's Wi-Fi address. Is Wi-Fi on?"); return }
        _ = await adb.run(["tcpip", "5555"])
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        await connectWiFi(ip)
        status += "  You can unplug the cable now."
    }

    // MARK: Mirroring

    func startMirror() {
        guard let scrcpy = Tools.scrcpy else { status = tr("scrcpy isn't installed."); return }
        guard let serial = selected, ready else { status = tr("Your phone isn't detected by the cable or Wi-Fi debugging yet."); return }
        guard scrcpyProcess == nil else { status = tr("The phone window is already starting. Check behind other windows."); return }
        var args = ["-s", serial, "--window-title", "Android Mirror"]
        if stayAwake { args.append("--stay-awake") }
        if screenOff { args.append("--turn-screen-off") }
        if alwaysOnTop { args.append("--always-on-top") }
        if maxSize > 0 { args += ["--max-size", String(maxSize)] }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: scrcpy)
        p.arguments = args
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = Tools.searchDirs.joined(separator: ":") + ":" + (env["PATH"] ?? "")
        if let adb = Tools.adb { env["ADB"] = adb }
        p.environment = env
        let err = Pipe()
        p.standardError = err
        p.standardOutput = FileHandle.nullDevice
        var tail = ""
        err.fileHandleForReading.readabilityHandler = { h in
            let s = String(decoding: h.availableData, as: UTF8.self)
            if !s.isEmpty { tail = String((tail + s).suffix(600)) }
        }
        p.terminationHandler = { [weak self] proc in
            err.fileHandleForReading.readabilityHandler = nil
            let msg = tail
            Task { @MainActor in
                self?.mirroring = false
                self?.scrcpyProcess = nil
                if proc.terminationStatus != 0 {
                    self?.status = tr("Screen mirror closed (code %d). ", Int(proc.terminationStatus)) + msg.suffix(300)
                }
            }
        }
        do {
            try p.run()
            scrcpyProcess = p
            mirroring = true
            status = tr("Opening your phone screen… look for a window called Android Mirror.")
        } catch {
            status = tr("Could not start scrcpy: %@", error.localizedDescription)
        }
    }

    func stopMirror() { scrcpyProcess?.terminate() }

    // MARK: Calls

    func dial(_ number: String) async {
        let n = number.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        if companionOnline, let c = companion {
            do { _ = try await c.post("/call/dial", ["number": n]); status = tr("Calling %@…", n) }
            catch let e as CompanionError { status = tr("Call failed: ") + e.message }
            catch { status = tr("Call failed.") }
            return
        }
        guard ready else { return }
        let enc = n.replacingOccurrences(of: "#", with: "%23").replacingOccurrences(of: "+", with: "%2B")
        let r = await adb.shell("am start -a android.intent.action.CALL -d tel:\(enc)")
        status = r.out.contains("Error") || r.out.contains("Exception")
            ? tr("Call failed. Allow the phone permission and unlock the phone.") : tr("Calling %@…", n)
    }
    func answerCall() async {
        if companionOnline, let c = companion { _ = try? await c.post("/call/answer", [:]); return }
        _ = await adb.shell("input keyevent KEYCODE_CALL")
    }
    func hangUp() async {
        if companionOnline, let c = companion { _ = try? await c.post("/call/end", [:]); return }
        _ = await adb.shell("input keyevent KEYCODE_ENDCALL")
    }

    private func pollCall() async {
        let r = await adb.shell("dumpsys telephony.registry")
        var state = 0
        var number = ""
        for line in r.out.split(separator: "\n") {
            let l = line.trimmingCharacters(in: .whitespaces)
            if l.hasPrefix("mCallState="), let v = Int(l.dropFirst("mCallState=".count)) { state = max(state, v) }
            if l.hasPrefix("mCallIncomingNumber=") {
                let v = String(l.dropFirst("mCallIncomingNumber=".count))
                if !v.isEmpty && v != "null" { number = v }
            }
        }
        callState = state == 1 ? .ringing : state == 2 ? .offhook : .idle
        incomingNumber = number
    }

    func loadCallLog() async {
        if companionOnline, let c = companion {
            if let arr = try? await c.get("/calls") as? [[String: Any]] {
                calls = arr.prefix(100).map {
                    CallEntry(number: $0["number"] as? String ?? "", name: $0["name"] as? String ?? "",
                              date: Date(timeIntervalSince1970: jsonNum($0["date"]) / 1000),
                              duration: Int(jsonNum($0["duration"])), type: Int(jsonNum($0["type"])))
                }
            }
            return
        }
        guard ready else { return }
        let keys = ["number", "date", "duration", "type", "name"]
        let r = await adb.shell("content query --uri content://call_log/calls --projection \(keys.joined(separator: ":")) --sort 'date DESC'")
        calls = parseRows(r.out, keys: keys).prefix(100).map {
            CallEntry(number: $0["number"] ?? "", name: $0["name"] ?? "",
                      date: Date(timeIntervalSince1970: (Double($0["date"] ?? "") ?? 0) / 1000),
                      duration: Int($0["duration"] ?? "") ?? 0, type: Int($0["type"] ?? "") ?? 1)
        }
        if calls.isEmpty { status = tr("No call log returned. Your phone may block reading it over adb.") }
    }

    // MARK: Messages

    func loadMessages() async {
        if companionOnline, let c = companion {
            if let arr = try? await c.get("/conversations") as? [[String: Any]] {
                let old = Dictionary(uniqueKeysWithValues: conversations.map { ($0.address, $0.messages) })
                conversations = arr.map { d in
                    let addr = d["address"] as? String ?? ""
                    let last = SMS(address: addr, date: Date(timeIntervalSince1970: jsonNum(d["date"]) / 1000),
                                   outgoing: d["outgoing"] as? Bool ?? false, body: d["body"] as? String ?? "")
                    var conv = Conversation(address: addr, name: d["name"] as? String ?? "", messages: [last])
                    if let m = old[addr], m.count > 1 { conv.messages = m }
                    return conv
                }
                if let a = openAddress { await loadThread(a) }
            }
            return
        }
        guard ready else { return }
        let keys = ["address", "date", "type", "body"]
        let r = await adb.shell("content query --uri content://sms --projection \(keys.joined(separator: ":")) --sort 'date DESC'")
        let rows = parseRows(r.out, keys: keys).prefix(1500)
        var groups: [String: [SMS]] = [:]
        for row in rows {
            let t = Int(row["type"] ?? "") ?? 1
            let m = SMS(address: row["address"] ?? "", date: Date(timeIntervalSince1970: (Double(row["date"] ?? "") ?? 0) / 1000),
                        outgoing: t != 1, body: row["body"] ?? "")
            groups[m.address, default: []].append(m)
        }
        conversations = groups.map { Conversation(address: $0.key, messages: $0.value.sorted { $0.date < $1.date }) }
            .sorted { $0.last.date > $1.last.date }
        if conversations.isEmpty { status = tr("No messages returned. Your phone may block reading SMS over adb.") }
    }

    /// Returns true when the SMS was sent directly; false when only the composer was opened on the phone.
    func sendSMS(to: String, text: String) async -> Bool {
        if companionOnline, let c = companion {
            do {
                _ = try await c.post("/sms/send", ["to": to, "text": text])
                status = tr("Message sent to %@.", to)
                return true
            } catch let e as CompanionError {
                status = tr("Could not send: ") + e.message
                if !ready { return false }
            } catch {
                status = tr("Could not reach the phone.")
                if !ready { return false }
            }
        }
        let cmd = "service call isms 5 i32 0 s16 com.android.mms.service s16 null s16 \(shq(to)) s16 null s16 \(shq(text)) s16 null s16 null i32 0 i64 0"
        let r = await adb.shell(cmd)
        let out = r.out + r.err
        if out.contains("Parcel(") && !out.contains("Exception") && !out.lowercased().contains("error") {
            status = tr("Message sent to %@.", to)
            return true
        }
        _ = await adb.shell("am start -a android.intent.action.SENDTO -d sms:\(shq(to)) --es sms_body \(shq(text))")
        status = tr("Your phone doesn't allow sending from here, so I opened the message on it. Press Send in the Mirror window.")
        return false
    }

    // MARK: Notifications

    func loadNotifications(announce: Bool = false) async {
        if companionOnline, let c = companion {
            if let arr = try? await c.get("/notifications") as? [[String: Any]] {
                notifications = arr.map {
                    PhoneNotification(package: $0["app"] as? String ?? "", title: $0["title"] as? String ?? "",
                                      text: $0["text"] as? String ?? "", key: $0["key"] as? String ?? "")
                }
                for n in notifications where !seenNotifKeys.contains(n.key) {
                    seenNotifKeys.insert(n.key)
                    if announce { notifyMac(n.title.isEmpty ? n.package : n.title, n.text) }
                }
            }
            return
        }
        guard ready else { return }
        let r = await adb.shell("dumpsys notification --noredact", timeout: 60)
        var list: [PhoneNotification] = []
        var pkg = "", title = "", text = ""
        func flush() {
            if !pkg.isEmpty && (!title.isEmpty || !text.isEmpty) && pkg != "android" {
                list.append(PhoneNotification(package: pkg, title: title, text: text))
            }
            title = ""; text = ""
        }
        let valueRe = try? NSRegularExpression(pattern: "^android\\.(title|text)=(?:\\w+ \\()?(.*?)\\)?$")
        for raw in r.out.split(separator: "\n") {
            let l = raw.trimmingCharacters(in: .whitespaces)
            if l.hasPrefix("NotificationRecord(") {
                flush()
                if let range = l.range(of: "pkg=") {
                    pkg = String(l[range.upperBound...].prefix { $0 != " " })
                }
            } else if let re = valueRe {
                let ns = l as NSString
                if let m = re.firstMatch(in: l, range: NSRange(location: 0, length: ns.length)) {
                    let key = ns.substring(with: m.range(at: 1))
                    let val = ns.substring(with: m.range(at: 2))
                    if key == "title" { title = val } else { text = val }
                }
            }
        }
        flush()
        notifications = list
    }

    // MARK: Setup

    func installTools() async {
        guard let brew = Tools.brew else {
            setupLog = tr("Homebrew is not installed. Install it from https://brew.sh first.")
            return
        }
        installing = true
        setupLog = "Running: brew install android-platform-tools scrcpy\n"
        let r = await runProcess(brew, ["install", "android-platform-tools", "scrcpy"], timeout: 900)
        setupLog += r.out + r.err
        installing = false
        adbPath = Tools.adb
        scrcpyPath = Tools.scrcpy
    }
}
