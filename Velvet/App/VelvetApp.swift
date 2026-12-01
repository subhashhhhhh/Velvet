import SwiftUI

@main
enum VelvetMain {
    static func main() {
        // The unit tests load into this app. Without this, a test run would start a second
        // signed-in Velvet (feeds, inbox polling, tool updates) beside the user's own.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            TestHostApp.main()
        } else {
            VelvetApp.main()
        }
    }
}

/// What runs instead of Velvet while it hosts the unit tests: no window, no `AppModel`.
private struct TestHostApp: App {
    var body: some Scene {
        Settings { EmptyView() }
    }
}

struct VelvetApp: App {
    @State private var app = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(app)
                .tint(.velvetAccent)
                .toggleStyle(VelvetSwitchStyle())
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    // Quitting doesn't change scenePhase; persist the final position here.
                    app.watching?.close()
                    app.progress.saveNow()
                }
                .frame(minWidth: 820, minHeight: 520)
                // Links handed to Velvet (Open With, `open -a Velvet <url>`, `velvet://`) go to
                // this window; without this, SwiftUI opens a new window for each one.
                .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
                .onOpenURL { app.handleOpenedURLs([$0]) }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    app.checkClipboardForLink()
                }
        }
        .windowToolbarStyle(.unified)
        // Before the window has a saved size of its own (the minimum is too small for a grid).
        .defaultSize(width: 1280, height: 800)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About Velvet") { AboutPanel.show(tools: app.tools) }
                Button("Check for Updates…") {
                    app.openSettings(.about)
                    app.updates.checkNow()
                }
            }
            CommandGroup(replacing: .sidebar) {
                Button(app.isSidebarCollapsed ? "Expand Sidebar" : "Collapse Sidebar") { app.toggleSidebar() }
                    .keyboardShortcut("s", modifiers: .command)
                Button("Search YouTube") { app.searchFocusRequest += 1 }
                    .keyboardShortcut("f")
                Divider()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { app.watching?.saveProgress(); app.progress.saveNow() }
        }

        Settings {
            SettingsView()
                .environment(app)
                .tint(.velvetAccent)
                .toggleStyle(VelvetSwitchStyle())
        }
    }
}

