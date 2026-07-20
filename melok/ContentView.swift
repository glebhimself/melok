import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var overlayModel: OverlayModel

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "sparkles.rectangle.stack")
                .font(.system(size: 46))
                .foregroundStyle(.green)

            Text("Melok is running")
                .font(.title2.weight(.semibold))

            Text("Melok runs in the background. Press Option-Space from any app to open the overlay. Configure Codex in Settings first.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 420)

            Button("Open Overlay") {
                overlayModel.showOverlay()
            }
            .keyboardShortcut(.space, modifiers: [.option])
        }
        .padding(32)
        .frame(minWidth: 520, minHeight: 300)
    }
}

#Preview {
    ContentView()
        .environmentObject(OverlayModel())
}
