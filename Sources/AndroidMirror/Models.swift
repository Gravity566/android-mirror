import Foundation

struct Device: Identifiable, Hashable {
    let serial: String
    let state: String
    let model: String
    var id: String { serial }
    var ready: Bool { state == "device" }
}

struct SMS: Identifiable {
    let id = UUID()
    let address: String
    let date: Date
    let outgoing: Bool
    let body: String
}

struct Conversation: Identifiable {
    var id: String { address }
    let address: String
    var name: String = ""
    var messages: [SMS]
    var title: String { name.isEmpty ? address : name }
    var last: SMS { messages[messages.count - 1] }
}

struct CallEntry: Identifiable {
    let id = UUID()
    let number: String
    let name: String
    let date: Date
    let duration: Int
    let type: Int // 1 incoming, 2 outgoing, 3 missed
}

struct PhoneNotification: Identifiable {
    let id = UUID()
    let package: String
    let title: String
    let text: String
    var key: String = ""
}

struct Contact: Identifiable {
    let id = UUID()
    let name: String
    let number: String
}

enum CallState { case idle, ringing, offhook }
