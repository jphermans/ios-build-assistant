import Foundation
import Darwin

/// Real interactive PTY shell session for the optional Agent Terminal. Commands
/// are approved/gated by InteractiveTerminalSheet before being written, output
/// is streamed through the PTY master, and cleanup kills the shell process
/// group. Used only when Agent Terminal is enabled and the folder is trusted.
struct AgentTerminalPTYError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

final class AgentTerminalPTYSession {
    let folder: URL
    private let onOutput: (String) -> Void
    private let readQueue = DispatchQueue(label: "io.jphsystems.IOSBuildAssistant.pty-read", qos: .userInitiated)
    private let stateQueue = DispatchQueue(label: "io.jphsystems.IOSBuildAssistant.pty-state")
    private var masterFD: Int32
    private var pid: pid_t
    private var source: DispatchSourceRead?
    private var stopped = false

    var isRunning: Bool {
        stateQueue.sync { pid > 0 && !stopped }
    }

    init(folder: URL, onOutput: @escaping (String) -> Void) throws {
        self.folder = folder.standardizedFileURL.resolvingSymlinksInPath()
        self.onOutput = onOutput
        var master: Int32 = -1
        var slave: Int32 = -1
        guard openpty(&master, &slave, nil, nil, nil) == 0 else {
            throw AgentTerminalPTYError("Could not allocate a pseudo-terminal: \(String(cString: strerror(errno)))")
        }
        var window = winsize(ws_row: 32, ws_col: 120, ws_xpixel: 0, ws_ypixel: 0)
        _ = ioctl(master, TIOCSWINSZ, &window)

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_adddup2(&actions, slave, STDIN_FILENO)
        posix_spawn_file_actions_adddup2(&actions, slave, STDOUT_FILENO)
        posix_spawn_file_actions_adddup2(&actions, slave, STDERR_FILENO)
        posix_spawn_file_actions_addclose(&actions, master)
        posix_spawn_file_actions_addclose(&actions, slave)
        _ = posix_spawn_file_actions_addchdir_np(&actions, self.folder.path)

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP))
        posix_spawnattr_setpgroup(&attributes, 0)

        let argv = ["/bin/bash", "--noprofile", "--norc", "-i"]
        let envDict = Self.environment()
        let cArgs = Self.cStringArray(argv)
        defer { cArgs.compactMap { $0 }.forEach { free($0) } }
        let cEnv = Self.cStringArray(envDict.map { "\($0.key)=\($0.value)" })
        defer { cEnv.compactMap { $0 }.forEach { free($0) } }

        var childPID: pid_t = 0
        let result = argv[0].withCString { executable in
            posix_spawn(&childPID, executable, &actions, &attributes, cArgs, cEnv)
        }
        Darwin.close(slave)
        guard result == 0 else {
            Darwin.close(master)
            throw AgentTerminalPTYError("Could not start interactive shell: \(String(cString: strerror(result)))")
        }
        self.masterFD = master
        self.pid = childPID
        startReader()
    }

    private static func environment() -> [String: String] {
        let common = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        let existing = ProcessInfo.processInfo.environment["PATH"] ?? ""
        let path = [existing, common].filter { !$0.isEmpty }.joined(separator: ":")
        var env: [String: String] = [
            "PATH": path,
            "HOME": NSHomeDirectory(),
            "USER": NSUserName(),
            "LOGNAME": NSUserName(),
            "SHELL": "/bin/bash",
            "TMPDIR": NSTemporaryDirectory(),
            "LANG": "en_US.UTF-8",
            "LC_ALL": "en_US.UTF-8",
            "TERM": "xterm-256color",
            "PS1": "iosba$ ",
        ]
        for (key, value) in AgentTerminalSettings.environmentVariables() {
            env[key] = value
        }
        return env
    }

    private static func cStringArray(_ strings: [String]) -> [UnsafeMutablePointer<CChar>?] {
        var result: [UnsafeMutablePointer<CChar>?] = strings.compactMap { strdup($0) }
        result.append(nil)
        return result
    }

    private func startReader() {
        let fd = masterFD
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: readQueue)
        source.setEventHandler { [weak self] in
            self?.drainOutput()
        }
        source.setCancelHandler {
            Darwin.close(fd)
        }
        self.source = source
        source.resume()
    }

    private func drainOutput() {
        var buffer = [UInt8](repeating: 0, count: 4096)
        let count = read(masterFD, &buffer, buffer.count)
        if count > 0 {
            let data = Data(buffer[0..<count])
            if let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) {
                onOutput(text)
            }
        } else if count == 0 || (errno != EAGAIN && errno != EINTR) {
            finishReading()
        }
    }

    private func finishReading() {
        stateQueue.sync {
            if stopped { return }
            stopped = true
            pid = 0
        }
        source?.cancel()
        source = nil
    }

    /// Writes one command line (terminated by newline) to the PTY shell.
    @discardableResult
    func write(_ command: String) -> Bool {
        guard isRunning else { return false }
        let text = command.hasSuffix("\n") ? command : command + "\n"
        let data = Data(text.utf8)
        var offset = 0
        while offset < data.count {
            let written = data.withUnsafeBytes { raw -> Int in
                guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return -1 }
                return Darwin.write(masterFD, base + offset, data.count - offset)
            }
            if written <= 0 {
                if errno == EINTR { continue }
                return false
            }
            offset += written
        }
        return true
    }

    func sendInterrupt() {
        guard isRunning else { return }
        var byte: UInt8 = 0x03
        _ = Darwin.write(masterFD, &byte, 1)
    }

    func stop() {
        let (shouldKill, childPID): (Bool, pid_t) = stateQueue.sync {
            if stopped { return (false, 0) }
            stopped = true
            let p = pid
            pid = 0
            return (true, p)
        }
        if shouldKill, childPID > 0 {
            kill(-childPID, SIGTERM)
            Task.detached(priority: .utility) {
                try? await Task.sleep(nanoseconds: UInt64((0.35) * 1_000_000_000))

                kill(-childPID, SIGKILL)
                waitpid(childPID, nil, WNOHANG)
            }
        }
        source?.cancel()
        source = nil
    }

    deinit {
        stop()
    }
}
