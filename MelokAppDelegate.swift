import AppKit
import Darwin

final class MelokAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        signal(SIGPIPE, SIG_IGN)
        OverlayModel.shared.installHotKey()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(windowVisibilityChanged(_:)),
            name: NSWindow.willCloseNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(windowVisibilityChanged(_:)),
            name: NSWindow.didMiniaturizeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(windowVisibilityChanged(_:)),
            name: NSWindow.didResignKeyNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(applicationDidBecomeActive(_:)),
            name: NSApplication.didBecomeActiveNotification,
            object: nil
        )

        if UserDefaults.standard.bool(forKey: "melok.codex.configured") {
            enterBackgroundMode()
        } else {
            showInitialSettings()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        OverlayModel.shared.showOverlay()
        return false
    }

    @objc private func windowVisibilityChanged(_ notification: Notification) {
        scheduleBackgroundCheck()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        scheduleBackgroundCheck()
    }

    private func scheduleBackgroundCheck() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            self.hideLauncherWindows()
            OverlayModel.shared.returnToBackgroundIfNoNormalWindows()
        }
    }

    private func showInitialSettings() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            self.hideLauncherWindows()
            NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
        }
    }

    private func enterBackgroundMode() {
        NSApp.setActivationPolicy(.accessory)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            self.hideLauncherWindows()
        }
    }

    private func hideLauncherWindows() {
        NSApp.windows
            .filter { $0.identifier?.rawValue != "overlay" }
            .filter { String(describing: type(of: $0)).contains("NSWindow") }
            .forEach { window in
                if window.title == "melok" || window.title.isEmpty {
                    window.orderOut(nil)
                }
            }
    }
}
