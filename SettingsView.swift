import AppKit
import SwiftUI

struct SettingsView: View {
    @AppStorage("melok.codex.path") private var codexPath = ""
    @AppStorage("melok.codex.model") private var model = ""
    @AppStorage("melok.codex.cwd") private var workingDirectory = ""
    @AppStorage("melok.codex.configured") private var isConfigured = false

    @State private var isTesting = false
    @State private var testStatus = ""

    var body: some View {
        TabView {
            Form {
                TextField("Codex executable path", text: $codexPath)
                    .textFieldStyle(.roundedBorder)

                TextField("Model", text: $model)
                    .textFieldStyle(.roundedBorder)

                TextField("Working directory", text: $workingDirectory)
                    .textFieldStyle(.roundedBorder)

                Text("Leave executable empty to auto-detect ~/.local/bin/codex, Homebrew codex, or PATH. Leave model empty to use Codex default. Leave working directory empty to use your home folder.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack {
                    Button(isTesting ? "Testing..." : "Test Codex Turn") {
                        testCodexTurn()
                    }
                    .disabled(isTesting)

                    Button("Copy Diagnostics") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(testStatus, forType: .string)
                    }
                    .disabled(testStatus.isEmpty)

                    Button("Save and Run in Background") {
                        isConfigured = true
                        NSApp.windows
                            .filter { $0.identifier?.rawValue != "overlay" }
                            .forEach { $0.orderOut(nil) }
                        NSApp.setActivationPolicy(.accessory)
                    }
                    .keyboardShortcut(.defaultAction)

                    if isConfigured {
                        Label("Configured", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    }
                }

                if !testStatus.isEmpty {
                    ScrollView {
                        Text(testStatus)
                            .font(.system(.footnote, design: .monospaced))
                            .foregroundStyle(testStatus.hasPrefix("Connected") ? .green : .red)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .frame(minHeight: 120)
                }
            }
            .padding(20)
            .tabItem {
                Label("Codex", systemImage: "terminal.fill")
            }
        }
        .frame(width: 680, height: 460)
    }

    private func testCodexTurn() {
        isTesting = true
        testStatus = "Testing Codex generation..."

        Task {
            do {
                let reply = try await CodexAppServerClient().send(text: "Reply with exactly: ok", imageData: nil)
                await MainActor.run {
                    testStatus = "Connected. Test reply: \(reply)"
                    isTesting = false
                }
            } catch {
                await MainActor.run {
                    testStatus = error.localizedDescription
                    isTesting = false
                }
            }
        }
    }
}

#Preview {
    SettingsView()
}
