import SwiftUI

enum Section: String, CaseIterable, Identifiable {
    case mirror = "Screen", calls = "Calls", messages = "Messages", contacts = "Contacts", notifications = "Notifications", remote = "Mac on phone"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .mirror: return "iphone.gen3"
        case .calls: return "phone.fill"
        case .messages: return "message.fill"
        case .contacts: return "person.2.fill"
        case .remote: return "laptopcomputer.and.iphone"
        case .notifications: return "bell.fill"
        }
    }
}

struct RootView: View {
    @EnvironmentObject var app: AppState
    @State private var section: Section? = .messages

    var body: some View {
        if !app.paired && !app.skipPairing {
            ConnectView()
        } else {
            NavigationSplitView {
                List(Section.allCases, selection: $section) { s in
                    Label(tr(s.rawValue), systemImage: s.icon).tag(s)
                }
                .navigationSplitViewColumnWidth(min: 170, ideal: 190)
            } detail: {
                VStack(spacing: 0) {
                    StatusHeader()
                    SharingBanner(mac: app.mac)
                    if app.callState == .ringing { CallBanner() }
                    Divider()
                    switch section ?? .messages {
                    case .mirror: MirrorView()
                    case .calls: CallsView()
                    case .messages: MessagesView()
                    case .contacts: ContactsView()
                    case .notifications: NotificationsView()
                    case .remote: RemoteView(mac: app.mac)
                    }
                    if !app.status.isEmpty {
                        Divider()
                        Text(app.status).font(.callout).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(8)
                    }
                }
            }
            .onChange(of: app.messageTarget) { t in if t != nil { section = .messages } }
        }
    }
}

/// First-run screen: three plain steps.
struct ConnectView: View {
    @EnvironmentObject var app: AppState
    @State private var code = ""
    @State private var working = false

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                HStack { Spacer(); LanguagePicker() }
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 84, height: 84)
                tx(tr("Connect your phone")).font(.system(size: 30, weight: .bold))
                tx(tr("Takes about a minute. Your phone and this Mac must be on the same Wi-Fi."))
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)

                StepCard(number: 1, title: tr("On your phone"), done: app.phoneReachable) {
                    tx(tr("Open the **Android Mirror** app and tap **Start connection**."))
                    HStack(spacing: 8) {
                        if app.phoneReachable {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                            tx(tr("Phone found")).foregroundStyle(.green)
                        } else {
                            ProgressView().controlSize(.small)
                            Text(app.phoneHost.isEmpty ? tr("Waiting for the phone address…") : tr("Looking for your phone…"))
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                StepCard(number: 2, title: tr("Type the code from your phone"), done: false) {
                    tx(tr("Your phone shows a 6-digit number. Type it here:"))
                    TextField("000000", text: $code)
                        .font(.system(size: 34, weight: .semibold, design: .monospaced))
                        .multilineTextAlignment(.center)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 220)
                        .onChange(of: code) { c in
                            let d = String(c.filter(\.isNumber).prefix(6))
                            if d != c { code = d }
                            if d.count == 6 && !working { pairNow() }
                        }
                        .onSubmit { pairNow() }
                    if working { HStack { ProgressView().controlSize(.small); tx(tr("Connecting…")) } }
                    if !app.pairingError.isEmpty {
                        Label(app.pairingError, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red).font(.callout)
                    }
                }

                StepCard(number: 3, title: tr("That's it"), done: false) {
                    tx(tr("It connects by itself after you type all 6 digits."))
                        .foregroundStyle(.secondary)
                }

                DisclosureGroup(tr("Phone address (only if it isn't found)")) {
                    VStack(alignment: .leading, spacing: 6) {
                        TextField(tr("For example 192.168.1.7"), text: $app.phoneHost).textFieldStyle(.roundedBorder).frame(width: 240)
                        tx(tr("The phone shows its address under the code.")).font(.caption).foregroundStyle(.secondary)
                    }.padding(.top, 6)
                }.frame(maxWidth: 440)

                Button(tr("Skip. Use a USB cable only")) { app.skipPairing = true }
                    .buttonStyle(.link).font(.callout)
            }
            .padding(32).frame(maxWidth: 560).frame(maxWidth: .infinity)
        }
    }

    private func pairNow() {
        guard code.count == 6 else { app.pairingError = tr("Type all 6 digits."); return }
        working = true
        Task {
            await app.pair(host: app.phoneHost, code: code)
            working = false
            if !app.paired { code = "" }
        }
    }
}

struct StepCard<Content: View>: View {
    let number: Int
    let title: String
    let done: Bool
    @ViewBuilder var content: Content
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                Circle().fill(done ? Color.green : Color.accentColor).frame(width: 30, height: 30)
                if done { Image(systemName: "checkmark").foregroundStyle(.white).font(.system(size: 14, weight: .bold)) }
                else { Text("\(number)").foregroundStyle(.white).bold() }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.headline)
                content
            }
            Spacer(minLength: 0)
        }
        .padding(16).frame(maxWidth: 440, alignment: .leading)
        .background(.quaternary.opacity(0.5)).clipShape(RoundedRectangle(cornerRadius: 14))
    }
}

/// One line that says whether everything works.
struct LanguagePicker: View {
    @EnvironmentObject var app: AppState
    var body: some View {
        Picker(selection: $app.lang) {
            Text("English").tag("en")
            Text("Oʻzbekcha").tag("uz")
        } label: { Image(systemName: "globe") }
        .pickerStyle(.menu).fixedSize()
    }
}

struct StatusHeader: View {
    @EnvironmentObject var app: AppState
    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(app.companionOnline ? Color.green : Color.orange).frame(width: 10, height: 10)
            if app.companionOnline {
                tx(tr("Phone connected")).bold()
            } else if app.paired {
                tx(tr("Phone app is off. Open **Android Mirror** on your phone and tap **Start connection**."))
            } else {
                tx(tr("Cable only. Messages and calls work best with the phone app."))
                Button(tr("Connect phone")) { app.skipPairing = false }
            }
            Spacer()
            LanguagePicker()
            if app.paired {
                Menu {
                    Button(tr("Unpair this phone"), role: .destructive) { app.unpair() }
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).fixedSize()
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }
}

/// Screen mirroring. This one still needs a USB cable (or Wi-Fi debugging).
struct MirrorView: View {
    @EnvironmentObject var app: AppState
    @State private var address = ""
    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Image(systemName: "iphone.gen3").font(.system(size: 56)).foregroundStyle(.secondary)
                Text(app.mirroring ? tr("Your phone screen is open") : tr("See and control your phone screen")).font(.title2.bold())
                tx(tr("Opens your phone in its own window. Click, scroll and type with your Mac."))
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)

                if app.adbPath == nil || app.scrcpyPath == nil {
                    SetupView()
                } else {
                    HStack(spacing: 8) {
                        Image(systemName: app.ready ? "checkmark.circle.fill" : "cable.connector")
                            .foregroundStyle(app.ready ? .green : .orange)
                        if app.ready { Text(tr("Phone detected:") + " " + (app.device?.model ?? "")) }
                        else if app.device?.state == "unauthorized" { tx(tr("Tap **Allow** on your phone screen.")) }
                        else if app.autoConnecting { ProgressView().controlSize(.small); tx(tr("Looking for your phone over Wi-Fi…")) }
                        else { tx(tr("Screen not linked yet. Plug in the USB cable once, then open \"Use Wi-Fi instead of a cable\" below.")) }
                    }
                    if app.mirroring {
                        Button(tr("Stop")) { app.stopMirror() }.controlSize(.large)
                    } else {
                        Button(tr("Show my phone screen")) { app.startMirror() }
                            .controlSize(.large).buttonStyle(.borderedProminent).disabled(!app.ready)
                    }
                    GroupBox(tr("Options")) {
                        VStack(alignment: .leading) {
                            Toggle(tr("Keep phone awake"), isOn: $app.stayAwake)
                            Toggle(tr("Turn phone screen off while mirroring"), isOn: $app.screenOff)
                            Toggle(tr("Keep window on top"), isOn: $app.alwaysOnTop)
                            Picker(tr("Quality"), selection: $app.maxSize) {
                                tx(tr("Best")).tag(0); tx(tr("High")).tag(1920); tx(tr("Medium")).tag(1280); tx(tr("Low")).tag(800)
                            }.frame(width: 220)
                        }.frame(maxWidth: .infinity, alignment: .leading).disabled(app.mirroring)
                    }.frame(maxWidth: 380)
                    DisclosureGroup(tr("Use Wi-Fi instead of a cable")) {
                        VStack(alignment: .leading, spacing: 8) {
                            Button(tr("Switch my plugged-in phone to Wi-Fi")) { Task { await app.switchToWiFi() } }.disabled(!app.ready)
                            HStack {
                                TextField(tr("Phone address"), text: $address).textFieldStyle(.roundedBorder).frame(width: 160)
                                Button(tr("Connect")) { Task { await app.connectWiFi(address) } }
                            }
                        }.padding(.top, 6)
                    }.frame(maxWidth: 380)
                }
            }
            .padding(28).frame(maxWidth: .infinity)
        }
        .onAppear { app.needAdb = true }
        .onDisappear { app.needAdb = false }
    }
}

struct SetupView: View {
    @EnvironmentObject var app: AppState
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            tx(tr("One more thing for screen mirroring")).font(.headline)
            tx(tr("This needs two free tools. Click the button and I'll install them."))
            Button(app.installing ? tr("Installing…") : tr("Install with Homebrew")) { Task { await app.installTools() } }
                .disabled(app.installing)
            if !app.setupLog.isEmpty {
                ScrollView { Text(app.setupLog).font(.system(.caption, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(maxHeight: 200).padding(8).background(.quaternary).clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }.frame(maxWidth: 420, alignment: .leading)
    }
}

struct CallBanner: View {
    @EnvironmentObject var app: AppState
    var body: some View {
        HStack {
            Image(systemName: "phone.arrow.down.left.fill")
            Text(tr("Incoming call") + (app.incomingNumber.isEmpty ? "" : ": " + app.incomingNumber)).bold()
            Spacer()
            Button(tr("Answer")) { Task { await app.answerCall() } }.tint(.green)
            Button(tr("Decline")) { Task { await app.hangUp() } }.tint(.red)
        }
        .padding(10).background(.green.opacity(0.15))
    }
}

struct CallsView: View {
    @EnvironmentObject var app: AppState
    @State private var number = ""
    private let keys = ["1","2","3","4","5","6","7","8","9","*","0","#"]
    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(spacing: 12) {
                TextField(tr("Phone number"), text: $number).textFieldStyle(.roundedBorder).font(.title3)
                    .onSubmit { Task { await app.dial(number) } }
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(56)), count: 3), spacing: 8) {
                    ForEach(keys, id: \.self) { k in
                        Button(k) { number += k }.frame(width: 56, height: 40)
                    }
                }
                HStack {
                    Button { number = String(number.dropLast()) } label: { Image(systemName: "delete.left") }
                    Button { Task { await app.dial(number) } } label: { Label(tr("Call"), systemImage: "phone.fill") }
                        .tint(.green).buttonStyle(.borderedProminent).disabled(!app.connected || number.isEmpty)
                    Button { Task { await app.hangUp() } } label: { Label(tr("End"), systemImage: "phone.down.fill") }
                        .tint(.red).buttonStyle(.borderedProminent).disabled(app.callState == .idle)
                }
                if app.callState == .offhook { Label(tr("On a call"), systemImage: "waveform").foregroundStyle(.green) }
                tx(tr("Call audio plays on your phone. Use speaker or earbuds.")).font(.caption).foregroundStyle(.secondary)
            }.padding().frame(width: 280)
            Divider()
            VStack(alignment: .leading) {
                HStack { tx(tr("Recent")).font(.headline); Spacer()
                    Button(tr("Refresh")) { Task { await app.loadCallLog() } } }.padding([.horizontal, .top])
                List(app.calls) { c in
                    HStack {
                        Image(systemName: c.type == 3 ? "phone.arrow.down.left" : c.type == 2 ? "phone.arrow.up.right" : "phone.arrow.down.left")
                            .foregroundStyle(c.type == 3 ? .red : .secondary)
                        VStack(alignment: .leading) {
                            Text(c.name.isEmpty ? c.number : c.name)
                            Text(c.date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(tr("Call")) { Task { await app.dial(c.number) } }
                    }
                }
            }
        }.task { await app.loadCallLog() }
    }
}

struct MessagesView: View {
    @EnvironmentObject var app: AppState
    @State private var selection: String?
    @State private var newNumber = ""
    @State private var draft = ""

    private var thread: Conversation? { app.conversations.first { $0.address == selection } }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading) {
                HStack {
                    TextField(tr("New: number"), text: $newNumber).textFieldStyle(.roundedBorder)
                        .onSubmit { startNew() }
                    Button(tr("Refresh")) { Task { await app.loadMessages() } }
                }.padding(8)
                List(app.conversations, selection: $selection) { c in
                    VStack(alignment: .leading) {
                        Text(c.title).bold()
                        Text(c.last.body).lineLimit(1).font(.caption).foregroundStyle(.secondary)
                    }.tag(c.address)
                }
            }.frame(width: 260)
            Divider()
            VStack(spacing: 0) {
                if let sel = selection {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: 6) {
                                ForEach(thread?.messages ?? []) { m in
                                    HStack {
                                        if m.outgoing { Spacer(minLength: 60) }
                                        Text(m.body).padding(8)
                                            .background(m.outgoing ? Color.accentColor : Color.gray.opacity(0.25))
                                            .foregroundStyle(m.outgoing ? .white : .primary)
                                            .clipShape(RoundedRectangle(cornerRadius: 12))
                                            .textSelection(.enabled)
                                        if !m.outgoing { Spacer(minLength: 60) }
                                    }.id(m.id)
                                }
                            }.padding()
                        }
                        .onChange(of: thread?.messages.count) { _ in
                            if let last = thread?.messages.last { proxy.scrollTo(last.id, anchor: .bottom) }
                        }
                        .onChange(of: selection) { _ in
                            if let last = thread?.messages.last { proxy.scrollTo(last.id, anchor: .bottom) }
                        }
                    }
                    Divider()
                    HStack {
                        TextField(tr(tr("Message")) + ": " + sel, text: $draft).textFieldStyle(.roundedBorder).onSubmit { send(sel) }
                        Button { send(sel) } label: { Image(systemName: "paperplane.fill") }
                            .disabled(draft.isEmpty || !app.connected)
                    }.padding(8)
                } else {
                    Spacer(); tx(tr("Select a conversation")).foregroundStyle(.secondary); Spacer()
                }
            }
        }
        .task {
            await app.loadMessages()
            if let t = app.messageTarget { selection = t; app.messageTarget = nil }
        }
        .onChange(of: selection) { sel in
            if let sel { Task { await app.loadThread(sel) } }
        }
        .onChange(of: app.messageTarget) { t in
            if let t { selection = t; app.messageTarget = nil }
        }
    }

    private func startNew() {
        let n = newNumber.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        selection = n
        newNumber = ""
    }

    private func send(_ to: String) {
        let text = draft
        guard !text.isEmpty else { return }
        draft = ""
        Task {
            let direct = await app.sendSMS(to: to, text: text)
            if direct {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                await app.loadMessages()
            }
        }
    }
}

struct NotificationsView: View {
    @EnvironmentObject var app: AppState
    var body: some View {
        VStack(alignment: .leading) {
            HStack { tx(tr("Phone notifications")).font(.headline); Spacer()
                Button(tr("Refresh")) { Task { await app.loadNotifications() } } }.padding([.horizontal, .top])
            List(app.notifications) { n in
                VStack(alignment: .leading, spacing: 2) {
                    Text(n.package).font(.caption).foregroundStyle(.secondary)
                    if !n.title.isEmpty { Text(n.title).bold() }
                    if !n.text.isEmpty { Text(n.text) }
                }
            }
        }.task { await app.loadNotifications() }
    }
}

struct ContactsView: View {
    @EnvironmentObject var app: AppState
    @State private var query = ""
    private var filtered: [Contact] {
        query.isEmpty ? app.contacts : app.contacts.filter {
            $0.name.localizedCaseInsensitiveContains(query) || $0.number.contains(query)
        }
    }
    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                TextField(tr("Search contacts"), text: $query).textFieldStyle(.roundedBorder)
                Button(tr("Refresh")) { Task { await app.loadContacts() } }
            }.padding([.horizontal, .top])
            if !app.companionOnline {
                Spacer(); tx(tr("Contacts need the phone app. Pair it above.")).foregroundStyle(.secondary).frame(maxWidth: .infinity); Spacer()
            } else {
                List(filtered) { c in
                    HStack {
                        VStack(alignment: .leading) { Text(c.name); Text(c.number).font(.caption).foregroundStyle(.secondary) }
                        Spacer()
                        Button(tr("Message")) { app.messageTarget = c.number }
                        Button(tr("Call")) { Task { await app.dial(c.number) } }
                    }
                }
            }
        }.task { await app.loadContacts() }
    }
}

/// Always visible while the phone can see this Mac.
struct SharingBanner: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var mac: MacShare
    var body: some View {
        if mac.sharing {
            HStack(spacing: 8) {
                Image(systemName: "eye.fill")
                Text(mac.viewerActive ? tr("Your phone is looking at this Mac now") : tr("Your Mac screen can be opened from your phone")).bold()
                Spacer()
                Button(tr("Stop sharing")) { Task { await app.stopMacShare() } }.tint(.red)
            }
            .padding(10).background(.red.opacity(0.15))
        }
    }
}

struct RemoteView: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var mac: MacShare

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Image(systemName: "laptopcomputer.and.iphone").font(.system(size: 56)).foregroundStyle(.secondary)
                tx(tr("See and control this Mac from your phone")).font(.title2.bold())
                tx(tr("Works on the same Wi-Fi. Nothing is shared until you switch it on here, and it switches itself off after 30 idle minutes."))
                    .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 440)

                GroupBox {
                    VStack(alignment: .leading, spacing: 12) {
                        Toggle(isOn: Binding(get: { mac.sharing }, set: { on in
                            Task { on ? await app.startMacShare() : await app.stopMacShare() }
                        })) { tx(tr("Let my phone see this Mac")).font(.headline) }
                        Toggle(tr("Let my phone also click and type (otherwise view only)"), isOn: $mac.allowControl)
                        if mac.sharing {
                            Label(mac.viewerActive ? tr("Your phone is connected") : tr("Ready. Open Android Mirror on your phone and tap Open Mac screen."),
                                  systemImage: mac.viewerActive ? "checkmark.circle.fill" : "iphone")
                                .foregroundStyle(mac.viewerActive ? .green : .secondary)
                        }
                        if !mac.error.isEmpty { Label(mac.error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxWidth: 460)

                GroupBox(tr("macOS permissions (you approve these)")) {
                    VStack(alignment: .leading, spacing: 10) {
                        permission(tr("Screen Recording"), tr("Lets the app show your screen on the phone"), mac.screenOK) { mac.askScreen() }
                        permission(tr("Accessibility"), tr("Lets your phone move the pointer and type"), mac.accessOK) { mac.askAccess() }
                        tx(tr("If a permission is already on but still shows as needed, switch it off and on again, then reopen this app."))
                            .font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxWidth: 460)
            }
            .padding(28).frame(maxWidth: .infinity)
        }
        .onAppear { mac.refreshPermissions() }
    }

    private func permission(_ name: String, _ why: String, _ ok: Bool, _ action: @escaping () -> Void) -> some View {
        HStack {
            Image(systemName: ok ? "checkmark.circle.fill" : "circle.dashed").foregroundStyle(ok ? .green : .orange)
            VStack(alignment: .leading) { Text(name).bold(); Text(why).font(.caption).foregroundStyle(.secondary) }
            Spacer()
            if !ok { Button(tr("Allow")) { action() } }
        }
    }
}
