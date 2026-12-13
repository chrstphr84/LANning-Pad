import Foundation
import Observation

/// Starts and supervises the bundled `lanpad` server (run with -supervised).
///
/// The server prints one JSON line when it is listening (or a coded error) and
/// exits when its stdin closes. We hold stdin open for its whole life, so if this
/// app crashes the server can't keep sharing behind the user's back.
@MainActor @Observable
final class ServerController {
    enum State: Equatable {
        case stopped
        case starting
        case running(port: Int, localOnly: Bool, password: Bool)
        case failed(String)
    }

    private(set) var state: State = .stopped { didSet { if state != oldValue { onStateChange?() } } }
    var onStateChange: (() -> Void)?
    /// Set when the last start failed because something else holds this port.
    private(set) var portConflict: Int?
    /// The folder the running server shares on its Browse page, if any.
    private(set) var browsing: String?

    private let settings: AppSettings
    private var process: Process?
    private var stdinPipe: Pipe?
    private var stopping = false
    private var restartAfterExit = false
    private var buffer = Data()
    private var stderrTail = ""
    private var readyTimeout: DispatchWorkItem?

    init(settings: AppSettings) { self.settings = settings }

    var port: Int? {
        if case .running(let p, _, _) = state { return p }
        return nil
    }
    var isRunning: Bool { port != nil }
    var isActive: Bool { process != nil }
    var childPID: pid_t? { process?.processIdentifier }

    func start() {
        guard process == nil else { return }
        guard let exe = Bundle.main.url(forAuxiliaryExecutable: "lanpad") else {
            state = .failed("The bundled lanpad server is missing from the app.")
            return
        }
        let p = Process()
        p.executableURL = exe
        p.arguments = [
            "-supervised",
            "-port", String(settings.port),
            "-bind", settings.localOnly ? "127.0.0.1" : "0.0.0.0",
            "-file", settings.expandedFilePath,
        ]
        if let folder = settings.activeBrowseFolder {
            p.arguments! += ["-browse", folder]
            if settings.browseHidden { p.arguments!.append("-browse-hidden") }
        }
        // Passed by environment, not argument, so it doesn't show up in `ps`.
        var env = ProcessInfo.processInfo.environment
        env["LANPAD_PASSWORD"] = settings.effectivePassword
        p.environment = env

        let out = Pipe(), err = Pipe(), inp = Pipe()
        p.standardOutput = out
        p.standardError = err
        p.standardInput = inp
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.consume(data) } }
        }
        err.fileHandleForReading.readabilityHandler = { [weak self] h in
            let s = String(decoding: h.availableData, as: UTF8.self)
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.stderrTail = String((self?.stderrTail ?? "") + s).suffix(500).description } }
        }
        p.terminationHandler = { [weak self] proc in
            let code = proc.terminationStatus, signaled = proc.terminationReason == .uncaughtSignal
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.exited(proc, code: code, signaled: signaled) } }
        }

        stopping = false
        portConflict = nil
        browsing = nil
        buffer = Data()
        stderrTail = ""
        state = .starting
        do {
            try p.run()
        } catch {
            state = .failed("Couldn't start the server: \(error.localizedDescription)")
            return
        }
        process = p
        stdinPipe = inp

        let timeout = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.state == .starting else { return }
                self.state = .failed("The server didn't report that it was ready.")
                self.stop()
            }
        }
        readyTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: timeout)
    }

    func stop() {
        guard let p = process else {
            if case .failed = state {} else { state = .stopped }
            return
        }
        stopping = true
        readyTimeout?.cancel()
        try? stdinPipe?.fileHandleForWriting.close()
        p.terminate()
    }

    func restart() {
        if process != nil {
            restartAfterExit = true
            stop()
        } else {
            start()
        }
    }

    /// Used when the app quits: make sure the server we own is gone before we are.
    func stopAndWait() {
        guard let p = process else { return }
        stopping = true
        try? stdinPipe?.fileHandleForWriting.close()
        p.terminate()
        let deadline = Date().addingTimeInterval(2)
        while p.isRunning && Date() < deadline { usleep(20_000) }
        if p.isRunning { kill(p.processIdentifier, SIGKILL) }
    }

    private func consume(_ data: Data) {
        buffer.append(data)
        while let nl = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<nl]
            buffer.removeSubrange(buffer.startIndex...nl)
            guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let event = obj["event"] as? String else { continue }
            if event == "ready", let port = obj["port"] as? Int {
                readyTimeout?.cancel()
                let bind = obj["bind"] as? String ?? ""
                browsing = (obj["browse"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                state = .running(port: port, localOnly: bind.hasPrefix("127."), password: obj["password"] as? Bool ?? false)
            } else if event == "error" {
                readyTimeout?.cancel()
                if obj["code"] as? String == "port_in_use" {
                    portConflict = settings.port
                    state = .failed("Port \(settings.port) is already in use, maybe by another lanpad. Choose Stop Other Server, or pick a different port in Settings.")
                } else if obj["code"] as? String == "browse_failed" {
                    let name = (settings.browseFolder as NSString).lastPathComponent
                    state = .failed("Couldn't share the folder “\(name)”: it may have been moved or deleted. Choose another folder in Settings, or turn off Browse Folder.")
                } else {
                    state = .failed(obj["message"] as? String ?? "The server couldn't start.")
                }
            }
        }
    }

    private func exited(_ proc: Process, code: Int32, signaled: Bool) {
        guard proc === process else { return }
        process = nil
        stdinPipe = nil
        browsing = nil
        readyTimeout?.cancel()
        if stopping {
            if case .failed = state {} else { state = .stopped }
        } else if case .failed = state {
            // Already explained (e.g. port in use).
        } else {
            let detail = stderrTail.trimmingCharacters(in: .whitespacesAndNewlines)
            state = .failed("The server stopped unexpectedly (\(signaled ? "signal" : "exit") \(code))." + (detail.isEmpty ? "" : " \(detail)"))
        }
        if restartAfterExit {
            restartAfterExit = false
            start()
        }
    }
}
