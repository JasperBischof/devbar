import Darwin
import Foundation

enum PortProbe {
    /// Whether something on this Mac accepts connections on `port`.
    static func isOpen(_ port: Int) async -> Bool {
        await Task.detached { connects(port, AF_INET) || connects(port, AF_INET6) }.value
    }

    private static func connects(_ port: Int, _ family: Int32) -> Bool {
        let fd = socket(family, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)

        let portNumber = in_port_t(truncatingIfNeeded: port).bigEndian
        let result: Int32
        if family == AF_INET {
            var address = sockaddr_in()
            address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            address.sin_family = sa_family_t(AF_INET)
            address.sin_port = portNumber
            address.sin_addr.s_addr = in_addr_t(INADDR_LOOPBACK).bigEndian
            result = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        } else {
            var address = sockaddr_in6()
            address.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            address.sin6_family = sa_family_t(AF_INET6)
            address.sin6_port = portNumber
            address.sin6_addr = in6addr_loopback
            result = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in6>.size))
                }
            }
        }
        if result == 0 { return true }
        guard errno == EINPROGRESS else { return false }

        var poller = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
        guard poll(&poller, 1, 500) == 1 else { return false }
        var error: Int32 = 0
        var length = socklen_t(MemoryLayout<Int32>.size)
        return getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &length) == 0 && error == 0
    }
}

/// Apps opened from Finder or at login don't get the PATH from ~/.zshrc, so ask the shell for it.
enum ShellPath {
    static func load() async -> String {
        let inherited = ProcessInfo.processInfo.environment
        let fallback = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        let shell = getpwuid(getuid()).flatMap { String(cString: $0.pointee.pw_shell) } ?? "/bin/zsh"
        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("devbar-path-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: output) }

        var environment = inherited
        environment["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
        environment["TERM"] = "dumb"
        guard let process = try? ProcessGroup.spawn(
            [shell, "-ilc", "printf '\\n__DEVBAR__%s__DEVBAR__\\n' \"$PATH\""],
            folder: NSHomeDirectory(), environment: environment, log: output)
        else { return fallback }

        let deadline = Date().addingTimeInterval(15)
        while process.isLeaderAlive, Date() < deadline {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        await process.terminate(grace: 0.5)

        let text = (try? Data(contentsOf: output)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        let parts = text.components(separatedBy: "__DEVBAR__")
        return parts.count >= 3 && !parts[1].isEmpty ? parts[1] : fallback
    }
}
