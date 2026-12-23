import XCTest
@testable import DevBar

@MainActor
final class DevBarTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("devbar-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private func manager() -> ServerManager { ServerManager(folder: folder, logFolder: folder) }

    private func project(_ command: String, port: Int) -> Project {
        Project(name: "test", path: folder.path, command: command, port: port)
    }

    private func wait(_ seconds: Double = 20, until condition: () async -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if await condition() { return true }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return false
    }

    private let server = "python3 -m http.server {port} --bind 127.0.0.1"

    func testStartAndStopIncludingChildren() async {
        let servers = manager()
        let project = project("sleep 300 & \(server) & wait", port: 58201)
        await servers.start(project)
        let started = await wait { servers.state(of: project) == .running }
        XCTAssertTrue(started)
        await servers.stop(project)
        XCTAssertEqual(servers.state(of: project), .stopped)
        let isOpen = await PortProbe.isOpen(58201)
        XCTAssertFalse(isOpen)
    }

    func testForcesStubbornProcess() async {
        let servers = manager()
        let project = project("trap '' TERM; \(server) & while :; do sleep 1; done", port: 58202)
        await servers.start(project)
        _ = await wait { servers.state(of: project) == .running }
        await servers.stop(project)
        let isOpen = await PortProbe.isOpen(58202)
        XCTAssertFalse(isOpen)
    }

    func testReportsExitCode() async {
        let servers = manager()
        let project = project("exit 3", port: 58203)
        await servers.start(project)
        let failed = await wait { servers.state(of: project) == .failed("Exited with code 3") }
        XCTAssertTrue(failed, "\(servers.state(of: project))")
    }

    func testDoesNotStartOnForeignPort() async {
        let first = manager()
        let running = project(server, port: 58204)
        await first.start(running)
        _ = await wait { first.state(of: running) == .running }

        let other = project(server, port: 58204)
        await first.start(other)
        XCTAssertEqual(first.state(of: other), .stopped)
        XCTAssertTrue(first.foreignPorts.contains(58204))
        await first.stopAll()
    }

    func testReattachesAfterRelaunch() async {
        let first = manager()
        let project = project(server, port: 58205)
        await first.start(project)
        _ = await wait { first.state(of: project) == .running }

        let second = manager()
        let found = await wait { second.state(of: project) == .running }
        XCTAssertTrue(found)
        await second.stop(project)
        let isOpen = await PortProbe.isOpen(58205)
        XCTAssertFalse(isOpen)
    }

    func testStopWhileStarting() async {
        let servers = manager()
        let project = project(server, port: 58206)
        let start = Task { await servers.start(project) }
        _ = await wait { servers.state(of: project) == .starting }
        await servers.stop(project)
        await start.value
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        XCTAssertEqual(servers.state(of: project), .stopped)
        let isOpen = await PortProbe.isOpen(58206)
        XCTAssertFalse(isOpen)
    }

    func testDetection() throws {
        func write(_ name: String, _ text: String) throws {
            try text.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        XCTAssertNil(ProjectDetector.detect(folder: folder, takenPorts: []))
        try write("package.json", #"{"scripts":{"dev":"vite"}}"#)
        XCTAssertEqual(ProjectDetector.detect(folder: folder, takenPorts: [5201])?.port, 5202)
        try write("vite.config.ts", "export default { server: { port: 5180, open: true } }")
        let project = ProjectDetector.detect(folder: folder, takenPorts: [])
        XCTAssertEqual(project?.port, 5180)
        XCTAssertEqual(project?.resolvedCommand, "npm run dev -- --port 5180 --strictPort")
    }

    func testStoreRoundTripAndUnreadableFile() throws {
        let project = project("x", port: 5201)
        ProjectStore(folder: folder).save(project)
        XCTAssertEqual(ProjectStore(folder: folder).projects, [project])

        try Data("broken".utf8).write(to: folder.appendingPathComponent("projects.json"))
        let store = ProjectStore(folder: folder)
        XCTAssertTrue(store.projects.isEmpty)
        XCTAssertNotNil(store.error)
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertTrue(files.contains { $0.hasPrefix("projects-unreadable") })
    }
}
