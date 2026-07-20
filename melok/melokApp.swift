import SwiftUI

@main
struct melokApp: App {
    @NSApplicationDelegateAdaptor(MelokAppDelegate.self) private var appDelegate
    @StateObject private var overlayModel = OverlayModel.shared

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(overlayModel)
        }
        .commands {
            CommandMenu("Melok") {
                Button("Open Overlay") {
                    overlayModel.showOverlay()
                }
                .keyboardShortcut(.space, modifiers: [.option])
            }
        }

        MenuBarExtra("Melok", systemImage: "sparkles.rectangle.stack") {
            Button("Open Overlay") {
                overlayModel.showOverlay()
            }
            .keyboardShortcut(.space, modifiers: [.option])

            Button("Open Window") {
                overlayModel.openMainWindow()
            }

            Button("Settings") {
                overlayModel.openSettings()
            }
            .keyboardShortcut(",", modifiers: [.command])

            Divider()

            Button("Quit Melok") {
                overlayModel.quit()
            }
            .keyboardShortcut("q", modifiers: [.command])
        }
        .menuBarExtraStyle(.menu)

        Settings {
            SettingsView()
        }
    }
}
