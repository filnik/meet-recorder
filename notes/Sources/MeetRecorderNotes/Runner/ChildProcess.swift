import Darwin
import Foundation

/// Splits a byte stream into lines; a partial last line waits for more bytes.
struct LineSplitter {
    private var pending = Data()

    mutating func append(_ bytes: Data) -> [String] {
        pending.append(bytes)
        var lines: [String] = []
        while let newline = pending.firstIndex(of: UInt8(ascii: "\n")) {
            let line = pending[pending.startIndex..<newline]
            lines.append(String(decoding: line, as: UTF8.self).trimmingCharacters(in: CharacterSet(charactersIn: "\r")))
            pending = Data(pending[pending.index(after: newline)...])
        }
        return lines
    }

    mutating func finish() -> String? {
        defer { pending = Data() }
        return pending.isEmpty ? nil : String(decoding: pending, as: UTF8.self)
    }
}

enum ChildProcessError: Error, Equatable {
    case notFound(String)
    case spawnFailed(Int32)
}

/// A child in its own process group, stdin on /dev/null, stdout and stderr as line streams. `terminateTree` stops it
/// and everything it started.
final class ChildProcess: Sendable {
    let pid: pid_t
    let stdout: AsyncStream<String>
    let stderr: AsyncStream<String>
    private let exit: Task<Int32, Never>

    /// Done = process exit: a grandchild that keeps stdout open (a background task) must not hold the run.
    private init(pid: pid_t, stdoutFD: Int32, stderrFD: Int32, drainAfterExit: TimeInterval = 2) {
        self.pid = pid
        let (out, outContinuation) = AsyncStream.makeStream(of: String.self)
        let (err, errContinuation) = AsyncStream.makeStream(of: String.self)
        stdout = out
        stderr = err
        let outReader = PipeReader(stdoutFD, into: outContinuation)
        let errReader = PipeReader(stderrFD, into: errContinuation)
        exit = Task.detached {
            let status = await withCheckedContinuation { continuation in
                DispatchQueue.global().async {
                    var status: Int32 = 0
                    while waitpid(pid, &status, 0) == -1 && errno == EINTR {}
                    let signal = status & 0x7f
                    continuation.resume(returning: signal == 0 ? (status >> 8) & 0xff : 128 + signal)
                }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + drainAfterExit) {
                outReader.stop()
                errReader.stop()
            }
            return status
        }
    }

    /// Exit code, or 128 + signal.
    func exitStatus() async -> Int32 { await exit.value }

    static func launch(
        executable: String, arguments: [String], environment: [String: String], directory: String?
    ) throws -> ChildProcess {
        var outPipe: [Int32] = [0, 0]
        var errPipe: [Int32] = [0, 0]
        guard pipe(&outPipe) == 0 else { throw ChildProcessError.spawnFailed(errno) }
        guard pipe(&errPipe) == 0 else {
            let error = errno
            close(outPipe[0])
            close(outPipe[1])
            throw ChildProcessError.spawnFailed(error)
        }

        guard fcntl(outPipe[0], F_SETFL, O_NONBLOCK) == 0, fcntl(errPipe[0], F_SETFL, O_NONBLOCK) == 0 else {
            let error = errno
            (outPipe + errPipe).forEach { close($0) }
            throw ChildProcessError.spawnFailed(error)
        }

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&actions, outPipe[1], 1)
        posix_spawn_file_actions_adddup2(&actions, errPipe[1], 2)
        if let directory { posix_spawn_file_actions_addchdir_np(&actions, directory) }

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(
            &attributes,
            Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF))
        posix_spawnattr_setpgroup(&attributes, 0)
        var noSignals = sigset_t()
        sigemptyset(&noSignals)
        posix_spawnattr_setsigmask(&attributes, &noSignals)
        var allSignals = sigset_t()
        sigfillset(&allSignals)
        posix_spawnattr_setsigdefault(&attributes, &allSignals)

        let argv = ([executable] + arguments).map { strdup($0) } + [nil]
        let envp = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer {
            argv.forEach { free($0) }
            envp.forEach { free($0) }
        }

        var pid: pid_t = 0
        let result = posix_spawn(&pid, executable, &actions, &attributes, argv, envp)
        close(outPipe[1])
        close(errPipe[1])
        guard result == 0 else {
            close(outPipe[0])
            close(errPipe[0])
            throw result == ENOENT ? ChildProcessError.notFound(executable) : ChildProcessError.spawnFailed(result)
        }
        return ChildProcess(pid: pid, stdoutFD: outPipe[0], stderrFD: errPipe[0])
    }

    /// SIGTERM to the process group and every descendant (some leave the group), SIGKILL after a grace period.
    func terminateTree(grace: TimeInterval = 3) {
        let targets = Self.descendants(of: pid)
        kill(-pid, SIGTERM)
        targets.forEach { kill($0, SIGTERM) }
        let group = pid
        DispatchQueue.global().asyncAfter(deadline: .now() + grace) {
            kill(-group, SIGKILL)
            targets.forEach { kill($0, SIGKILL) }
        }
    }

    static func descendants(of root: pid_t) -> [pid_t] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var size = 0
        guard sysctl(&mib, 4, nil, &size, nil, 0) == 0 else { return [root] }
        var procs = [kinfo_proc](repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.stride + 16)
        size = procs.count * MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, 4, &procs, &size, nil, 0) == 0 else { return [root] }
        procs.removeLast(procs.count - size / MemoryLayout<kinfo_proc>.stride)
        var children: [pid_t: [pid_t]] = [:]
        for proc in procs { children[proc.kp_eproc.e_ppid, default: []].append(proc.kp_proc.p_pid) }
        var result: [pid_t] = []
        var queue = [root]
        while let next = queue.popLast() {
            result.append(next)
            queue += children[next] ?? []
        }
        return result
    }

    /// Both access to the splitter and the final close are serialized by the source's queue.
    private final class PipeReader: @unchecked Sendable {
        private let source: any DispatchSourceRead
        private var splitter = LineSplitter()

        init(_ fd: Int32, into continuation: AsyncStream<String>.Continuation) {
            source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: DispatchQueue(label: "notes-pipe"))
            source.setEventHandler {
                var buffer = [UInt8](repeating: 0, count: 64 * 1024)
                let count = Darwin.read(fd, &buffer, buffer.count)
                if count > 0 {
                    self.splitter.append(Data(buffer[0..<count])).forEach { continuation.yield($0) }
                } else if count == 0 || (errno != EINTR && errno != EAGAIN) {
                    self.stop()
                }
            }
            source.setCancelHandler {
                if let rest = self.splitter.finish() { continuation.yield(rest) }
                close(fd)
                continuation.finish()
            }
            source.activate()
        }

        func stop() { source.cancel() }
    }
}
