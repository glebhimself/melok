import AppKit
import Combine
import SwiftUI

@MainActor
final class OverlayModel: ObservableObject {
    static let shared = OverlayModel()
    @Published var draft = ""
    @Published var messages: [ConversationMessage] = []
    @Published var selectedImageData: Data?
    @Published var selectionRect: CGRect?
    @Published var captureDebugText: String?
    @Published var isSending = false
    @Published var errorMessage: String?

    private let persistenceKey = "melok.conversation.messages"
    private let client = CodexAppServerClient()
    private var overlayController: OverlayWindowController?

    init() {
        loadMessages()
    }

    func installHotKey() {
        HotKeyManager.shared.registerOptionSpace { [weak self] in
            Task { @MainActor in
                self?.showOverlay()
            }
        }
    }

    func showOverlay() {
        if overlayController == nil {
            overlayController = OverlayWindowController(model: self)
        }
        overlayController?.show()
    }

    func hideOverlay() {
        overlayController?.hide()
        returnToBackgroundIfNoNormalWindows()
    }

    func openMainWindow() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)

        if let window = NSApp.windows.first(where: { $0.identifier?.rawValue != "overlay" && ($0.title == "melok" || $0.title.isEmpty) }) {
            window.makeKeyAndOrderFront(nil)
            return
        }

        NSApp.sendAction(Selector(("newWindowForTab:")), to: nil, from: nil)
    }

    func openSettings() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
    }

    func quit() {
        NSApp.terminate(nil)
    }

    func returnToBackgroundIfNoNormalWindows() {
        let hasVisibleNormalWindow = NSApp.windows.contains { window in
            isUserFacingNormalWindow(window)
        }
        if !hasVisibleNormalWindow {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    private func isUserFacingNormalWindow(_ window: NSWindow) -> Bool {
        guard window.identifier?.rawValue != "overlay", window.isVisible, !window.isMiniaturized else {
            return false
        }
        guard window.level == .normal else {
            return false
        }
        let title = window.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title == "melok" || title == "Settings" || title.contains("Settings")
    }

    func rememberSelection(_ rect: CGRect, from window: NSWindow) {
        selectionRect = rect
        selectedImageData = nil
        captureDebugText = "Capturing screen rect x:\(Int(rect.minX)) y:\(Int(rect.minY)) w:\(Int(rect.width)) h:\(Int(rect.height))"
        errorMessage = nil

        Task {
            window.orderOut(nil)
            try? await Task.sleep(for: .milliseconds(90))
            do {
                let data = try await ScreenRegionCapture.capture(rect: rect)
                await MainActor.run {
                    selectedImageData = data
                    captureDebugText = captureDescription(rect: rect, imageData: data)
                    window.makeKeyAndOrderFront(nil)
                }
            } catch {
                await MainActor.run {
                    errorMessage = "Screen capture failed: \(error.localizedDescription)"
                    window.makeKeyAndOrderFront(nil)
                }
            }
        }
    }

    func clearSelection() {
        selectionRect = nil
        selectedImageData = nil
        captureDebugText = nil
    }

    private func captureDescription(rect: CGRect, imageData: Data?) -> String {
        let rectText = "rect x:\(Int(rect.minX)) y:\(Int(rect.minY)) w:\(Int(rect.width)) h:\(Int(rect.height))"
        guard let imageData, let bitmap = NSBitmapImageRep(data: imageData) else {
            return "Captured \(rectText)"
        }
        return "Captured \(rectText), image \(bitmap.pixelsWide)x\(bitmap.pixelsHigh) px"
    }

    func startNewConversation() {
        draft = ""
        messages.removeAll()
        clearSelection()
        errorMessage = nil
        Task {
            await client.resetThread()
        }
        persistMessages()
    }

    func sendCurrentDraft() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || selectedImageData != nil else { return }
        guard !isSending else { return }

        let displayText = text.isEmpty ? "Analyze selected screen area." : text
        let imageData = selectedImageData
        let userMessage = ConversationMessage(role: .user, text: displayText, includesImage: imageData != nil)
        messages.append(userMessage)
        draft = ""
        clearSelection()
        errorMessage = nil
        isSending = true
        persistMessages()

        Task {
            do {
                let reply = try await client.send(text: displayText, imageData: imageData)
                await MainActor.run {
                    messages.append(ConversationMessage(role: .assistant, text: reply, includesImage: false))
                    isSending = false
                    persistMessages()
                }
            } catch {
                await MainActor.run {
                    errorMessage = error.localizedDescription
                    isSending = false
                }
            }
        }
    }

    private func loadMessages() {
        guard let data = UserDefaults.standard.data(forKey: persistenceKey) else { return }
        messages = (try? JSONDecoder().decode([ConversationMessage].self, from: data)) ?? []
    }

    private func persistMessages() {
        guard let data = try? JSONEncoder().encode(messages) else { return }
        UserDefaults.standard.set(data, forKey: persistenceKey)
    }
}

struct ConversationMessage: Identifiable, Codable, Equatable {
    enum Role: String, Codable {
        case user
        case assistant
    }

    var id = UUID()
    let role: Role
    let text: String
    let includesImage: Bool
}
