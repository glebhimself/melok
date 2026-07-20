import AppKit
import SwiftUI

@MainActor
final class OverlayWindowController: NSObject, NSWindowDelegate {
    private let model: OverlayModel
    private var window: OverlayWindow?
    private var localMonitor: Any?
    private weak var previousFrontmostApplication: NSRunningApplication?

    init(model: OverlayModel) {
        self.model = model
        super.init()

        let frame = NSScreen.screens.map(\.frame).reduce(CGRect.null) { $0.union($1) }
        let window = OverlayWindow(
            contentRect: frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.identifier = NSUserInterfaceItemIdentifier("overlay")
        window.isReleasedWhenClosed = false
        window.backgroundColor = .clear
        window.isOpaque = false
        window.level = .screenSaver
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        window.ignoresMouseEvents = false
        window.delegate = self
        let hostingView = NSHostingView(rootView: OverlayView(
            model: model,
            windowProvider: { [weak window] in window },
            contentViewProvider: { [weak window] in window?.contentView }
        ))
        window.contentView = hostingView
        self.window = window
    }

    func show() {
        guard let window else { return }
        rememberFrontmostApplication()
        window.setFrame(NSScreen.screens.map(\.frame).reduce(CGRect.null) { $0.union($1) }, display: true)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeMain()
        window.makeKey()

        installLocalMonitor()

        DispatchQueue.main.async {
            self.focusInput()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            self.focusInput()
        }
    }

    func hide() {
        window?.orderOut(nil)
        removeLocalMonitor()
        restoreFrontmostApplication()
    }

    func windowWillClose(_ notification: Notification) {
        removeLocalMonitor()
    }

    private func rememberFrontmostApplication() {
        let frontmost = NSWorkspace.shared.frontmostApplication
        if frontmost?.bundleIdentifier != Bundle.main.bundleIdentifier {
            previousFrontmostApplication = frontmost
        }
    }

    private func restoreFrontmostApplication() {
        guard let previousFrontmostApplication, !previousFrontmostApplication.isTerminated else { return }
        self.previousFrontmostApplication = nil

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            previousFrontmostApplication.activate(options: [])
        }
    }

    private func installLocalMonitor() {
        removeLocalMonitor()
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handle(event)
        }
    }

    private func removeLocalMonitor() {
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
    }

    private func handle(_ event: NSEvent) -> NSEvent? {
        if event.keyCode == 53 {
            model.hideOverlay()
            return nil
        }

        if event.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.command), event.charactersIgnoringModifiers == "," {
            model.openSettings()
            return nil
        }

        if event.keyCode == 36 {
            model.sendCurrentDraft()
            return nil
        }

        if event.keyCode == 117 {
            model.startNewConversation()
            return nil
        }

        return event
    }

    private func focusInput() {
        guard let window, let textView = findTextView(in: window.contentView) else { return }
        window.makeFirstResponder(textView)
    }

    private func findTextView(in view: NSView?) -> NSTextView? {
        guard let view else { return nil }
        if let textView = view as? NSTextView {
            return textView
        }
        for subview in view.subviews {
            if let found = findTextView(in: subview) {
                return found
            }
        }
        return nil
    }
}
