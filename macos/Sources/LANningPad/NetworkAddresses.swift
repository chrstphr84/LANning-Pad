import Foundation
import Network
import Observation
import SystemConfiguration

struct LANAddress: Identifiable, Hashable {
    let interface: String   // BSD name, e.g. en0
    let name: String        // e.g. Wi-Fi, Ethernet, VPN
    let ip: String
    var id: String { interface + "/" + ip }
    var label: String { "\(name) — \(ip)" }
}

/// IPv4 addresses other devices might reach this Mac on, refreshed when the network changes.
@MainActor @Observable
final class NetworkMonitor {
    private(set) var addresses: [LANAddress] = []
    private let monitor = NWPathMonitor()

    init() {
        refresh()
        monitor.pathUpdateHandler = { [weak self] _ in
            // Interfaces settle a moment after the path changes.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { MainActor.assumeIsolated { self?.refresh() } }
        }
        monitor.start(queue: .global(qos: .utility))
    }

    func refresh() {
        let now = Self.current()
        if now != addresses { addresses = now }
    }

    /// The preferred interface's address, else the first one (Wi-Fi/Ethernet sort first).
    func address(preferring iface: String?) -> LANAddress? {
        addresses.first { $0.interface == iface } ?? addresses.first
    }

    static func current() -> [LANAddress] {
        var names: [String: String] = [:]
        if let all = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] {
            for i in all {
                if let bsd = SCNetworkInterfaceGetBSDName(i) as String?,
                   let n = SCNetworkInterfaceGetLocalizedDisplayName(i) as String? {
                    names[bsd] = n
                }
            }
        }
        var out: [LANAddress] = []
        var ifap: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifap) == 0, let first = ifap else { return [] }
        defer { freeifaddrs(ifap) }
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let ifa = ptr.pointee
            let flags = Int32(ifa.ifa_flags)
            guard let sa = ifa.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET),
                  flags & IFF_UP != 0, flags & IFF_RUNNING != 0, flags & IFF_LOOPBACK == 0 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let ip = String(cString: host)
            if ip.hasPrefix("169.254.") { continue } // link-local: rarely reachable
            let bsd = String(cString: ifa.ifa_name)
            out.append(LANAddress(interface: bsd, name: names[bsd] ?? friendlyName(bsd), ip: ip))
        }
        return out.sorted { (rank($0), $0.interface) < (rank($1), $1.interface) }
    }

    private static func friendlyName(_ bsd: String) -> String {
        if bsd.hasPrefix("utun") || bsd.hasPrefix("ipsec") || bsd.hasPrefix("ppp") { return "VPN" }
        if bsd.hasPrefix("bridge") { return "Bridge" }
        if bsd.hasPrefix("vnic") { return "Virtual machine network" }
        return bsd
    }

    private static func rank(_ a: LANAddress) -> Int {
        a.interface.hasPrefix("en") ? 0 : a.name == "VPN" ? 2 : 1
    }
}
