import SwiftUI

/// The dropdown. All screens live inside it, so no extra windows are needed.
struct PanelView: View {
    enum Screen: Equatable {
        case list
        case add
        case edit(Project, isNew: Bool)
        case settings
    }

    @ObservedObject var store: ProjectStore
    @ObservedObject var servers: ServerManager
    @State private var screen = Screen.list

    var body: some View {
        Group {
            switch screen {
            case .list:
                ProjectListView(store: store, servers: servers, screen: $screen)
            case .add:
                AddProjectView(store: store, screen: $screen)
            case .edit(let project, let isNew):
                EditProjectView(store: store, servers: servers, screen: $screen, original: project, isNew: isNew)
            case .settings:
                SettingsView(screen: $screen)
            }
        }
        .frame(width: 360)
    }
}

/// Title bar with a back button, used by every screen except the list.
struct ScreenHeader: View {
    let title: String
    let back: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Button(action: back) { Image(systemName: "chevron.left") }
                .buttonStyle(.hoverIcon)
                .help("Back")
                .accessibilityLabel("Back")
            Text(title).font(.headline)
            Spacer()
        }
        .padding(.horizontal, HoverButtonStyle.inset)
        .padding(.vertical, 6)
        Divider()
    }
}

struct ProjectListView: View {
    @ObservedObject var store: ProjectStore
    @ObservedObject var servers: ServerManager
    @Binding var screen: PanelView.Screen

    var body: some View {
        VStack(spacing: 0) {
            if let error = store.error {
                Text(error).font(.callout).foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                Divider()
            }
            if store.projects.isEmpty {
                VStack(spacing: 4) {
                    Text("No projects yet").font(.headline)
                    Text("Add a project to run its dev server from here.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                .padding(24)
            } else {
                FittingScrollView(rows: store.projects.count, rowHeight: 48) {
                    ForEach(store.projects) { project in
                        ProjectRow(project: project, servers: servers) {
                            screen = .edit(project, isNew: false)
                        }
                    }
                }
            }
            Divider()
            HStack(spacing: 0) {
                Button { screen = .add } label: { Label("Add project", systemImage: "plus") }
                Spacer()
                Button("Settings") { screen = .settings }
                Button("Quit") { NSApp.terminate(nil) }
                    .help("Stops all servers and quits DevBar")
            }
            .buttonStyle(.hoverPlain)
            .padding(.horizontal, HoverButtonStyle.inset)
            .padding(.vertical, 6)
        }
        .task {
            // Runs while the list is on screen.
            while !Task.isCancelled {
                await servers.refresh(store.projects)
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }
}

/// Grows with its rows and scrolls once there are more than eight.
struct FittingScrollView<Content: View>: View {
    let rows: Int
    let rowHeight: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(spacing: 0) { content }.padding(.vertical, HoverButtonStyle.inset)
        }
        .frame(height: CGFloat(min(rows, 8)) * rowHeight + HoverButtonStyle.inset * 2)
    }
}

struct ProjectRow: View {
    let project: Project
    @ObservedObject var servers: ServerManager
    let edit: () -> Void
    @State private var isHovered = false

    private var state: ServerManager.State { servers.state(of: project) }
    private var isForeign: Bool { !state.isActive && servers.foreignPorts.contains(project.port) }

    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 8, height: 8).accessibilityHidden(true)
                .padding(.trailing, 4)
            VStack(alignment: .leading, spacing: 1) {
                Text(project.name).fontWeight(.medium)
                Text(status).font(.caption).foregroundStyle(.secondary).help(status)
            }
            .lineLimit(1)
            .truncationMode(.tail)
            Spacer(minLength: 4)

            if state == .running || isForeign {
                Button("Open") { NSWorkspace.shared.open(project.url) }
                    .buttonStyle(.hoverBordered)
                    .help("Open \(project.url.absoluteString)")
            }
            if case .failed = state, hasLog {
                Button("Log", action: showLog).buttonStyle(.hoverBordered).help("Show log")
            }
            switch state {
            case .starting, .running:
                iconButton("stop.fill", "Stop") { await servers.stop(project) }
            case .stopping:
                ProgressView().controlSize(.small).frame(width: HoverButtonStyle.height)
            case .stopped, .failed:
                iconButton("play.fill", "Start") { await servers.start(project) }
                    .disabled(isForeign)
            }
            Menu {
                Button("Restart") { Task { await servers.restart(project) } }
                    .disabled(state != .running && state != .starting)
                Button("Show log", action: showLog).disabled(!hasLog)
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: project.path)])
                }
                Divider()
                Button("Edit…", action: edit)
            } label: {
                Image(nsImage: Self.menuIcon)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .hoverIconBackground()
            .help("More")
            .accessibilityLabel("More for \(project.name)")
        }
        .padding(.leading, HoverButtonStyle.inset + HoverButtonStyle.padding)
        .padding(.trailing, HoverButtonStyle.inset * 2)
        .frame(height: 48)
        .rowHighlight(opacity: isHovered ? 0.1 : 0)
        .onHover { isHovered = $0 }
    }

    /// macOS makes a menu only as tall as its image, so the image fills the height to make all of it clickable.
    private static let menuIcon: NSImage = {
        let symbol = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .regular)) ?? NSImage()
        let image = NSImage(size: NSSize(width: symbol.size.width, height: HoverButtonStyle.height), flipped: false) {
            symbol.draw(at: NSPoint(x: 0, y: ($0.height - symbol.size.height) / 2), from: .zero,
                        operation: .sourceOver, fraction: 1)
            return true
        }
        image.isTemplate = true
        return image
    }()

    private var hasLog: Bool { FileManager.default.fileExists(atPath: servers.logFile(for: project).path) }

    private func showLog() { NSWorkspace.shared.open(servers.logFile(for: project)) }

    private func iconButton(_ symbol: String, _ title: String, action: @escaping () async -> Void) -> some View {
        Button { Task { await action() } } label: { Image(systemName: symbol) }
            .buttonStyle(.hoverIcon)
            .help(title)
            .accessibilityLabel("\(title) \(project.name)")
    }

    private var status: String {
        if isForeign { return "Port \(project.port) is used outside DevBar" }
        switch state {
        case .stopped: return "Stopped"
        case .starting: return "Starting on port \(project.port)…"
        case .running: return "localhost:\(project.port)"
        case .stopping: return "Stopping…"
        case .failed(let message): return message
        }
    }

    private var color: Color {
        if isForeign { return .orange }
        switch state {
        case .stopped: return .secondary.opacity(0.4)
        case .starting, .stopping: return .yellow
        case .running: return .green
        case .failed: return .red
        }
    }
}
