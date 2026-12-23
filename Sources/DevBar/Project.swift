import Foundation

struct Project: Codable, Identifiable, Equatable {
    static let portPlaceholder = "{port}"

    var id = UUID()
    var name: String
    var path: String
    /// Shell command. `{port}` is replaced with `port` when the server starts.
    var command: String
    var port: Int
    var autostart = false

    var resolvedCommand: String {
        command.replacingOccurrences(of: Self.portPlaceholder, with: String(port))
    }

    var url: URL { URL(string: "http://localhost:\(port)")! }

    /// Whether a running server has to restart for the edited settings to apply.
    func needsRestart(comparedTo old: Project) -> Bool {
        path != old.path || command != old.command || port != old.port
    }
}

/// Reads a project folder and suggests how to run it.
enum ProjectDetector {
    static let firstPort = 5201

    static func detect(folder: URL, takenPorts: Set<Int>) -> Project? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("package.json")),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let scripts = json["scripts"] as? [String: String],
              let scriptName = ["dev", "start"].first(where: { scripts[$0] != nil }),
              let script = scripts[scriptName]
        else { return nil }

        let configured = configuredPort(in: folder)
        let port = configured.flatMap { takenPorts.contains($0) ? nil : $0 } ?? nextPort(takenPorts)
        return Project(
            name: folder.lastPathComponent,
            path: folder.path,
            command: command(folder: folder, scriptName: scriptName, script: script),
            port: port
        )
    }

    static func nextPort(_ taken: Set<Int>) -> Int {
        (firstPort...65535).first { !taken.contains($0) } ?? firstPort
    }

    /// Projects directly inside `root` (so `archive/` is left out).
    static func candidates(in root: URL) -> [URL] {
        let folders = (try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        return folders
            .filter { detect(folder: $0, takenPorts: []) != nil }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    private static func command(folder: URL, scriptName: String, script: String) -> String {
        func has(_ file: String) -> Bool {
            FileManager.default.fileExists(atPath: folder.appendingPathComponent(file).path)
        }
        let run: String
        if has("pnpm-lock.yaml") { run = "pnpm run \(scriptName)" }
        else if has("yarn.lock") { run = "yarn run \(scriptName)" }
        else if has("bun.lockb") || has("bun.lock") { run = "bun run \(scriptName)" }
        else { run = "npm run \(scriptName) --" }

        let words = Set(script.split(separator: " ").map(String.init))
        let strict = !words.isDisjoint(with: ["vite", "vp", "nuxt", "nuxi"])
        return "\(run) --port \(Project.portPlaceholder)" + (strict ? " --strictPort" : "")
    }

    private static func configuredPort(in folder: URL) -> Int? {
        for file in ["vite.config.ts", "vite.config.js", "vite.config.mjs", "nuxt.config.ts"] {
            guard let text = try? String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8),
                  let match = text.firstMatch(of: #/\bport:\s*(\d{4,5})\b/#),
                  let port = Int(match.1), port <= 65535
            else { continue }
            return port
        }
        return nil
    }
}
