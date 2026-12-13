import Darwin
import Foundation

/// A process listening on a TCP port, found so the user can stop a forgotten
/// `lanpad` (or anything else) that's holding the port the app wants.
struct PortOwner: Equatable {
    let pid: pid_t
    let name: String
    let path: String?

    var isLanpad: Bool { name == "lanpad" || path?.hasSuffix("/lanpad") == true }

    /// Listeners on `port` that this user could stop. `lsof` only sees other
    /// users' and system (launchd) processes when run as root, so an empty
    /// result doesn't mean the port is free.
    static func find(port: Int) -> [PortOwner] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        // -F pc: one "p<pid>" then "c<command>" line per process; no DNS or port-name lookups.
        p.arguments = ["-nP", "-iTCP:\(port)", "-sTCP:LISTEN", "-F", "pc"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return [] }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()

        var owners: [PortOwner] = []
        var pid: pid_t?
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            switch line.first {
            case "p": pid = pid_t(line.dropFirst())
            case "c":
                if let pid, !owners.contains(where: { $0.pid == pid }) {
                    owners.append(PortOwner(pid: pid, name: String(line.dropFirst()), path: executablePath(pid)))
                }
            default: break
            }
        }
        return owners
    }

    private static func executablePath(_ pid: pid_t) -> String? {
        var buf = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 else { return nil }
        return String(cString: buf)
    }

    /// Ask the process to quit, then wait for it to go. Returns whether it's gone.
    /// Only a lanpad is force-killed if it ignores the request: its text is already
    /// on disk, while another program may have unsaved work.
    func stop() async -> Bool {
        guard kill(pid, SIGTERM) == 0 else { return errno == ESRCH }
        if await waitForExit(seconds: 2) { return true }
        guard isLanpad else { return false }
        kill(pid, SIGKILL)
        return await waitForExit(seconds: 1)
    }

    private func waitForExit(seconds: Double) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if isGone { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return isGone
    }

    // A zombie has already closed its sockets; it's only waiting for its parent to reap it.
    private var isGone: Bool {
        if kill(pid, 0) != 0 && errno == ESRCH { return true }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size && info.pbi_status == SZOMB
    }
}
