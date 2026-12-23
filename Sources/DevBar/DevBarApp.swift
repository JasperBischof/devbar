import ServiceManagement
import SwiftUI

@main
struct DevBarApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        MenuBarExtra {
            PanelView(store: delegate.store, servers: delegate.servers)
        } label: {
            MenuBarIcon(servers: delegate.servers)
        }
        .menuBarExtraStyle(.window)
    }
}

private struct MenuBarIcon: View {
    @ObservedObject var servers: ServerManager

    var body: some View {
        Image(systemName: servers.hasFailure ? "exclamationmark.triangle" : "server.rack")
            .accessibilityLabel(servers.hasFailure
                ? "DevBar, a server failed" : "DevBar, \(servers.runningCount) running")
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = ProjectStore()
    let servers = ServerManager()

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard Bundle.main.bundleIdentifier == "local.jasper.devbar" else { return }
        LoginItem.restore()
        for project in store.projects where project.autostart {
            Task { await servers.start(project) }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task {
            await servers.stopAll()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

enum LoginItem {
    private static let key = "opensAtLogin"

    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }
    static var needsApproval: Bool { SMAppService.mainApp.status == .requiresApproval }

    static func set(_ enabled: Bool) throws {
        if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        UserDefaults.standard.set(enabled, forKey: key)
    }

    /// Registers again if needed: without a signing certificate, macOS can treat each build as a new app.
    /// On by default. Leaves it alone if it was turned off here or in System Settings.
    static func restore() {
        UserDefaults.standard.register(defaults: [key: true])
        guard UserDefaults.standard.bool(forKey: key), !isEnabled, !needsApproval else { return }
        do { try SMAppService.mainApp.register() } catch { NSLog("DevBar: login item failed: \(error)") }
    }
}
