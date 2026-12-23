import Darwin
import Foundation

/// A process that leads its own process group, so it can be stopped with all its children.
/// The start time tells it apart from a later process that got the same pid.
struct ProcessGroup: Codable, Equatable {
    let pid: pid_t
    let startSeconds: Int
    let startMicroseconds: Int

    struct SpawnError: LocalizedError {
        let code: Int32
        var errorDescription: String? { String(cString: strerror(code)) }
    }

    /// Runs `arguments` in its own session with stdout and stderr appended to `log`.
    static func spawn(_ arguments: [String], folder: String, environment: [String: String], log: URL) throws -> ProcessGroup {
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_addopen(&actions, 1, log.path, O_WRONLY | O_CREAT | O_APPEND, 0o600)
        posix_spawn_file_actions_adddup2(&actions, 1, 2)
        posix_spawn_file_actions_addchdir_np(&actions, folder)

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        // Default signal handling, no inherited files, and a new session (which implies a new group).
        var defaults = sigset_t(), mask = sigset_t()
        sigfillset(&defaults)
        sigemptyset(&mask)
        posix_spawnattr_setsigdefault(&attributes, &defaults)
        posix_spawnattr_setsigmask(&attributes, &mask)
        posix_spawnattr_setflags(&attributes, Int16(
            POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))

        var argv: [UnsafeMutablePointer<CChar>?] = arguments.map { strdup($0) } + [nil]
        var envp: [UnsafeMutablePointer<CChar>?] = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { (argv + envp).forEach { free($0) } }

        var pid: pid_t = 0
        let result = posix_spawn(&pid, arguments[0], &actions, &attributes, &argv, &envp)
        guard result == 0 else { throw SpawnError(code: result) }
        // The child can't be reaped before we do it, so its entry is still there even if it already exited.
        let start = info(pid)?.kp_proc.p_un.__p_starttime
        return ProcessGroup(pid: pid, startSeconds: Int(start?.tv_sec ?? 0), startMicroseconds: Int(start?.tv_usec ?? 0))
    }

    /// Whether the original leading process is still running.
    var isLeaderAlive: Bool {
        guard let process = Self.info(pid)?.kp_proc, process.p_stat != SZOMB else { return false }
        let start = process.p_un.__p_starttime
        return Int(start.tv_sec) == startSeconds && Int(start.tv_usec) == startMicroseconds
    }

    /// Whether any process of the group is left. Zombies don't count.
    var isAlive: Bool { kill(-pid, 0) == 0 }

    func signal(_ signal: Int32) { _ = kill(-pid, signal) }

    /// Collects the exit status. Returns nil while running, or if the process isn't our child.
    func reap() -> Int32? {
        var status: Int32 = 0
        return waitpid(pid, &status, WNOHANG) == pid ? status : nil
    }

    /// Asks the group to quit, and forces it after `grace` seconds.
    func terminate(grace: TimeInterval = 5) async {
        signal(SIGTERM)
        if await waitUntilGone(timeout: grace) { return }
        signal(SIGKILL)
        _ = await waitUntilGone(timeout: 2)
    }

    private func waitUntilGone(timeout: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            _ = reap()
            if !isAlive { return true }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return false
    }

    private static func info(_ pid: pid_t) -> kinfo_proc? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info
    }
}
