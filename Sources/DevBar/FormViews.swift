import ServiceManagement
import SwiftUI

struct AddProjectView: View {
    @ObservedObject var store: ProjectStore
    @Binding var screen: PanelView.Screen
    @State private var candidates: [URL] = []

    var body: some View {
        VStack(spacing: 0) {
            ScreenHeader(title: "Add project") { screen = .list }
            if candidates.isEmpty {
                Text("No other projects found in ~/Developer.")
                    .font(.callout).foregroundStyle(.secondary).padding(20)
            } else {
                FittingScrollView(rows: candidates.count, rowHeight: 30) {
                    ForEach(candidates, id: \.path) { folder in
                        Button { select(folder) } label: {
                            HStack {
                                Text(folder.lastPathComponent)
                                Spacer()
                                Image(systemName: "plus").foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, HoverButtonStyle.inset + HoverButtonStyle.padding)
                            .frame(height: 30)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(HoverRowStyle())
                    }
                }
            }
            Divider()
            HStack {
                Button("Choose another folder…", action: chooseFolder).buttonStyle(.hoverPlain)
                Spacer()
            }
            .padding(.horizontal, HoverButtonStyle.inset)
            .padding(.vertical, 6)
        }
        .onAppear {
            let added = Set(store.projects.map(\.path))
            candidates = ProjectDetector.candidates(in: AppFolders.developer).filter { !added.contains($0.path) }
        }
    }

    private func select(_ folder: URL) {
        let taken = store.takenPorts()
        // Without a usable package.json the command stays empty for the user to fill in.
        let project = ProjectDetector.detect(folder: folder, takenPorts: taken) ?? Project(
            name: folder.lastPathComponent, path: folder.path, command: "", port: ProjectDetector.nextPort(taken))
        screen = .edit(project, isNew: true)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = AppFolders.developer
        panel.prompt = "Choose"
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let folder = panel.url { select(folder) }
    }
}

struct EditProjectView: View {
    @ObservedObject var store: ProjectStore
    @ObservedObject var servers: ServerManager
    @Binding var screen: PanelView.Screen
    let original: Project
    let isNew: Bool

    @State private var name: String
    @State private var command: String
    @State private var port: String
    @State private var autostart: Bool
    @State private var confirmsRemoval = false

    init(store: ProjectStore, servers: ServerManager, screen: Binding<PanelView.Screen>, original: Project, isNew: Bool) {
        self.store = store
        self.servers = servers
        _screen = screen
        self.original = original
        self.isNew = isNew
        _name = State(initialValue: original.name)
        _command = State(initialValue: original.command)
        _port = State(initialValue: String(original.port))
        _autostart = State(initialValue: original.autostart)
    }

    private var problem: String? {
        if name.trimmingCharacters(in: .whitespaces).isEmpty { return "Enter a name." }
        if command.trimmingCharacters(in: .whitespaces).isEmpty { return "Enter the command that starts the server." }
        guard let number = Int(port), (1024...65535).contains(number) else {
            return "The port must be a number from 1024 to 65535."
        }
        if let other = store.projects.first(where: { $0.id != original.id && $0.port == number }) {
            return "\(other.name) already uses port \(number)."
        }
        return nil
    }

    var body: some View {
        VStack(spacing: 0) {
            ScreenHeader(title: isNew ? "Add \(original.name)" : "Edit \(original.name)") {
                screen = isNew ? .add : .list
            }
            VStack(alignment: .leading, spacing: 10) {
                field("Name", $name)
                field("Command", $command)
                Text("{port} is replaced with the port below.").font(.caption).foregroundStyle(.secondary)
                field("Port", $port)
                Toggle("Start automatically when DevBar opens", isOn: $autostart)
                Text(original.path).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle).help(original.path)
                if let problem { Text(problem).font(.caption).foregroundStyle(.red) }
            }
            .padding(12)
            Divider()
            HStack {
                if !isNew {
                    if confirmsRemoval {
                        Button("Confirm removal", role: .destructive, action: remove)
                    } else {
                        Button("Remove") { confirmsRemoval = true }
                            .help("Removes it from DevBar. The project folder stays.")
                    }
                }
                Spacer()
                if isNew {
                    Button("Add") { save(start: false) }.disabled(problem != nil)
                    Button("Add and start") { save(start: true) }
                        .buttonStyle(.hoverProminent).keyboardShortcut(.defaultAction).disabled(problem != nil)
                } else {
                    Button("Save") { save(start: false) }
                        .buttonStyle(.hoverProminent).keyboardShortcut(.defaultAction).disabled(problem != nil)
                }
            }
            .buttonStyle(.hoverBordered)
            .padding(12)
        }
    }

    private func field(_ title: String, _ text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            TextField(title, text: text).textFieldStyle(.roundedBorder).labelsHidden()
        }
    }

    private func save(start: Bool) {
        guard problem == nil, let number = Int(port) else { return }
        var project = original
        project.name = name.trimmingCharacters(in: .whitespaces)
        project.command = command.trimmingCharacters(in: .whitespaces)
        project.port = number
        project.autostart = autostart
        store.save(project)
        if start {
            Task { await servers.start(project) }
        } else if project.needsRestart(comparedTo: original), servers.state(of: original).isActive {
            Task { await servers.restart(project) }
        }
        screen = .list
    }

    private func remove() {
        store.remove(original)
        Task { await servers.discard(original) }
        screen = .list
    }
}

struct SettingsView: View {
    @Binding var screen: PanelView.Screen
    @State private var opensAtLogin = LoginItem.isEnabled
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            ScreenHeader(title: "Settings") { screen = .list }
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Open DevBar at login", isOn: Binding(get: { opensAtLogin }, set: change))
                if let error { Text(error).font(.caption).foregroundStyle(.red) }
                if LoginItem.needsApproval {
                    Button("Allow in System Settings…") { SMAppService.openSystemSettingsLoginItems() }
                        .buttonStyle(.hoverBordered)
                }
                Text("Which servers start with DevBar is set per project, under Edit.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
        }
    }

    private func change(_ enabled: Bool) {
        do {
            try LoginItem.set(enabled)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        opensAtLogin = LoginItem.isEnabled
    }
}
