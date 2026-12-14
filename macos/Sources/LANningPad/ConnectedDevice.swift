import Foundation

/// A device that has used the pad, as reported by the server's "clients" event.
struct ConnectedDevice: Identifiable, Equatable {
    var id: String { ip }
    let ip: String
    let device: String
    let hostname: String?
    let mac: String?
    let isSelf: Bool
    let active: Bool
    let firstSeen: Date?
    let lastSeen: Date?

    init?(_ json: [String: Any]) {
        guard let ip = json["ip"] as? String else { return nil }
        self.ip = ip
        device = json["device"] as? String ?? "Unknown"
        hostname = (json["hostname"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        mac = (json["mac"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        isSelf = json["self"] as? Bool ?? false
        active = json["active"] as? Bool ?? false
        let f = ISO8601DateFormatter()
        firstSeen = (json["firstSeen"] as? String).flatMap { f.date(from: $0) }
        lastSeen = (json["lastSeen"] as? String).flatMap { f.date(from: $0) }
    }

    /// "iPhone · Safari — 192.168.1.20"
    var title: String { "\(device) — \(ip)" }

    /// "Connected now" or "Last seen 2:14 PM".
    var seen: String {
        if active { return "Connected now" }
        guard let lastSeen else { return "Not connected" }
        return "Last seen " + lastSeen.formatted(date: .omitted, time: .shortened)
    }
}
