import Foundation

enum AppFolders {
    static let support = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/DevBar")
    static let logs = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/DevBar")
    static let developer = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Developer")
}

/// The list of projects, saved as JSON.
@MainActor
final class ProjectStore: ObservableObject {
    @Published private(set) var projects: [Project] = []
    @Published private(set) var error: String?
    private let file: URL

    init(folder: URL = AppFolders.support) {
        file = folder.appendingPathComponent("projects.json")
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        do {
            projects = try JSONDecoder().decode([Project].self, from: Data(contentsOf: file))
        } catch {
            // Keep the unreadable file, so the next save doesn't destroy it.
            let backup = folder.appendingPathComponent("projects-unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: file, to: backup)
            self.error = "The project list couldn't be read. It was kept as \(backup.lastPathComponent)."
        }
    }

    func save(_ project: Project) {
        if let index = projects.firstIndex(where: { $0.id == project.id }) {
            projects[index] = project
        } else {
            projects.append(project)
        }
        write()
    }

    func remove(_ project: Project) {
        projects.removeAll { $0.id == project.id }
        write()
    }

    func takenPorts(except id: UUID? = nil) -> Set<Int> {
        Set(projects.filter { $0.id != id }.map(\.port))
    }

    private func write() {
        do {
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            try encoder.encode(projects).write(to: file, options: .atomic)
            error = nil
        } catch {
            self.error = "Couldn't save the project list: \(error.localizedDescription)"
        }
    }
}
