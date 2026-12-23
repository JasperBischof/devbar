import Foundation

/// Starts, watches and stops the dev servers.
@MainActor
final class ServerManager: ObservableObject {
    enum State: Equatable {
        case stopped
        case starting
        case running
        case stopping
        case failed(String)

        var isActive: Bool { self == .starting || self == .running || self == .stopping }
    }

    private struct Server {
        let group: ProcessGroup
        let port: Int
        var exitSource: DispatchSourceProcess?
    }

    /// Saved while a server runs, so a new launch can find it after DevBar crashed or was updated.
    private struct Record: Codable {
        let group: ProcessGroup
        let port: Int
    }

    @Published private var states: [UUID: State] = [:]
    /// Ports of stopped projects that another program is using.
    @Published private(set) var foreignPorts: Set<Int> = []

    private var servers: [UUID: Server] = [:]
    private var startIDs: [UUID: UUID] = [:]
    private var stopTasks: [UUID: Task<Void, Never>] = [:]
    private let recordFile: URL
    private let logFolder: URL
    private lazy var shellPath = Task { await ShellPath.load() }

    init(folder: URL = AppFolders.support, logFolder: URL = AppFolders.logs) {
        recordFile = folder.appendingPathComponent("running.json")
        self.logFolder = logFolder
        for folder in [folder, logFolder] {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        reattach()
    }

    func state(of project: Project) -> State { states[project.id] ?? .stopped }

    var runningCount: Int { states.values.filter { $0 == .running }.count }
    var hasFailure: Bool {
        states.values.contains { if case .failed = $0 { return true } else { return false } }
    }

    func logFile(for project: Project) -> URL {
        let name = project.name.replacingOccurrences(of: "/", with: "-")
        return logFolder.appendingPathComponent("\(name)-\(project.id.uuidString.prefix(8)).log")
    }

    // MARK: Start

    func start(_ project: Project) async {
        guard !state(of: project).isActive else { return }
        let id = project.id
        let startID = UUID()
        startIDs[id] = startID
        states[id] = .starting
        // False once this start was cancelled by a stop while we were waiting.
        func isCurrent() -> Bool { startIDs[id] == startID && states[id] == .starting }

        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: project.path, isDirectory: &isFolder), isFolder.boolValue else {
            states[id] = .failed("Folder not found")
            return
        }
        let portInUse = await PortProbe.isOpen(project.port)
        guard isCurrent() else { return }
        guard !portInUse else {
            foreignPorts.insert(project.port)
            states[id] = .stopped
            return
        }
        foreignPorts.remove(project.port)
        let path = await shellPath.value
        guard isCurrent() else { return }

        let log = logFile(for: project)
        try? Data("$ \(project.resolvedCommand)\n".utf8).write(to: log)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: log.path)

        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = path
        environment["PORT"] = String(project.port)
        environment["BROWSER"] = "none" // Vite's `open: true` would open a tab on every start.
        environment["LANG"] = environment["LANG"] ?? "en_US.UTF-8"
        do {
            let group = try ProcessGroup.spawn(
                ["/bin/sh", "-c", project.resolvedCommand],
                folder: project.path, environment: environment, log: log)
            track(id, group, port: project.port)
        } catch {
            states[id] = .failed("Couldn't start: \(error.localizedDescription)")
        }
    }

    private func track(_ id: UUID, _ group: ProcessGroup, port: Int) {
        let source = DispatchSource.makeProcessSource(identifier: group.pid, eventMask: .exit, queue: .main)
        source.setEventHandler { [weak self] in
            Task { @MainActor in self?.leaderExited(id, group) }
        }
        servers[id] = Server(group: group, port: port, exitSource: source)
        states[id] = .starting
        saveRecords()
        source.resume()

        Task {
            while servers[id]?.group == group, states[id] == .starting {
                // Checked here too, in case the process was gone before the source was watching.
                if !group.isLeaderAlive {
                    leaderExited(id, group)
                    return
                }
                let isOpen = await PortProbe.isOpen(port)
                if isOpen, servers[id]?.group == group, states[id] == .starting {
                    states[id] = .running
                    return
                }
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
        }
    }

    private func leaderExited(_ id: UUID, _ group: ProcessGroup) {
        guard servers[id]?.group == group, states[id] != .stopping else { return }
        let status = group.reap()
        forget(id)
        if let status, status & 0x7f == 0 {
            states[id] = .failed("Exited with code \((status >> 8) & 0xff)")
        } else {
            states[id] = .failed("Stopped unexpectedly")
        }
        // Children may outlive the leader and keep the port busy.
        if group.isAlive { Task { await group.terminate() } }
    }

    // MARK: Stop

    func stop(_ project: Project) async { await stop(id: project.id) }

    private func stop(id: UUID) async {
        if let task = stopTasks[id] { return await task.value }
        startIDs[id] = nil
        guard let server = servers[id] else {
            states[id] = .stopped
            return
        }
        states[id] = .stopping
        let task = Task {
            await server.group.terminate()
            forget(id)
            states[id] = .stopped
            stopTasks[id] = nil
        }
        stopTasks[id] = task
        await task.value
    }

    func stopAll() async {
        let ids = Array(states.keys)
        await withTaskGroup(of: Void.self) { group in
            for id in ids { group.addTask { await self.stop(id: id) } }
        }
    }

    func restart(_ project: Project) async {
        await stop(project)
        await start(project)
    }

    /// Stops the server and drops everything known about the project.
    func discard(_ project: Project) async {
        await stop(project)
        states[project.id] = nil
        try? FileManager.default.removeItem(at: logFile(for: project))
    }

    private func forget(_ id: UUID) {
        servers[id]?.exitSource?.cancel()
        servers[id] = nil
        saveRecords()
    }

    // MARK: Upkeep

    /// Looks for other programs on the ports of stopped projects, and keeps logs small.
    func refresh(_ projects: [Project]) async {
        var found: Set<Int> = []
        for project in projects where !state(of: project).isActive {
            if await PortProbe.isOpen(project.port), !state(of: project).isActive {
                found.insert(project.port)
            }
        }
        if found != foreignPorts { foreignPorts = found }
        for project in projects { trimLog(logFile(for: project)) }
    }

    private func trimLog(_ log: URL, limit: Int = 5_000_000) {
        let size = (try? FileManager.default.attributesOfItem(atPath: log.path)[.size] as? Int) ?? 0
        // Servers append, so they keep writing at the new end of the file.
        if size > limit { truncate(log.path, 0) }
    }

    private func reattach() {
        guard let data = try? Data(contentsOf: recordFile),
              let records = try? JSONDecoder().decode([UUID: Record].self, from: data)
        else { return }
        for (id, record) in records where record.group.isLeaderAlive {
            track(id, record.group, port: record.port)
        }
        saveRecords()
    }

    private func saveRecords() {
        let records = servers.mapValues { Record(group: $0.group, port: $0.port) }
        try? JSONEncoder().encode(records).write(to: recordFile, options: .atomic)
    }
}
