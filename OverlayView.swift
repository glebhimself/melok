import SwiftUI

struct OverlayView: View {
    @ObservedObject var model: OverlayModel
    let windowProvider: () -> NSWindow?
    let contentViewProvider: () -> NSView?

    @State private var dragStart: CGPoint?
    @State private var dragCurrent: CGPoint?

    private let darkGreen = Color(red: 0.02, green: 0.18, blue: 0.12)

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color.black.opacity(0.28)
                    .ignoresSafeArea()
                    .gesture(selectionGesture(in: proxy.size))

                if let selectionBox {
                    Rectangle()
                        .fill(Color.white.opacity(0.10))
                        .overlay(
                            Rectangle()
                                .stroke(Color.white.opacity(0.85), lineWidth: 1.5)
                        )
                        .frame(width: selectionBox.width, height: selectionBox.height)
                        .position(x: selectionBox.midX, y: selectionBox.midY)
                }

                VStack(spacing: 14) {
                    Spacer()

                    ScrollViewReader { scrollProxy in
                        ScrollView {
                            VStack(spacing: 12) {
                                ForEach(model.messages) { message in
                                    MessageBubble(message: message, darkGreen: darkGreen)
                                        .id(message.id)
                                }

                                if model.isSending {
                                    HStack {
                                        Text("Thinking...")
                                            .font(.body)
                                            .foregroundStyle(.white.opacity(0.86))
                                            .padding(.horizontal, 18)
                                            .padding(.vertical, 12)
                                            .background(darkGreen.opacity(0.75), in: RoundedRectangle(cornerRadius: 8))
                                        Spacer(minLength: 140)
                                    }
                                }

                                if let errorMessage = model.errorMessage {
                                    HStack {
                                        Text(errorMessage)
                                            .font(.callout)
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 18)
                                            .padding(.vertical, 12)
                                            .background(Color.red.opacity(0.82), in: RoundedRectangle(cornerRadius: 8))
                                        Spacer(minLength: 140)
                                    }
                                }
                            }
                            .padding(.vertical, 8)
                        }
                        .frame(maxHeight: 420)
                        .onChange(of: model.messages) { _, messages in
                            if let last = messages.last {
                                scrollProxy.scrollTo(last.id, anchor: .bottom)
                            }
                        }
                    }

                    HStack(spacing: 10) {
                        if model.selectedImageData != nil || model.captureDebugText != nil {
                            VStack(alignment: .leading, spacing: 3) {
                                Label("Screen area attached", systemImage: "selection.pin.in.out")
                                    .font(.callout)
                                if let captureDebugText = model.captureDebugText {
                                    Text(captureDebugText)
                                        .font(.caption2)
                                        .lineLimit(2)
                                }
                            }
                            .foregroundStyle(.white.opacity(0.9))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))

                            Button {
                                model.clearSelection()
                            } label: {
                                Image(systemName: "xmark")
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.white.opacity(0.9))
                            .help("Remove selected screen area")
                        }

                        FocusedTextEditor(
                            text: $model.draft,
                            placeholder: "Ask Codex...",
                            backgroundColor: NSColor(red: 0.02, green: 0.18, blue: 0.12, alpha: 1.0)
                        )
                        .frame(minHeight: 52, maxHeight: 118)
                        .clipShape(RoundedRectangle(cornerRadius: 8))

                        Button {
                            model.sendCurrentDraft()
                        } label: {
                            Image(systemName: "paperplane.fill")
                                .font(.title3)
                                .frame(width: 42, height: 42)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.white)
                        .background(darkGreen, in: RoundedRectangle(cornerRadius: 8))
                        .disabled(model.isSending)
                        .help("Send")
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 16)
                    .background(.black.opacity(0.18), in: RoundedRectangle(cornerRadius: 10))
                }
                .frame(maxWidth: 900)
                .padding(.horizontal, 96)
                .padding(.bottom, 70)
            }

        }
    }

    private var selectionBox: CGRect? {
        guard let dragStart, let dragCurrent else { return nil }
        return CGRect(
            x: min(dragStart.x, dragCurrent.x),
            y: min(dragStart.y, dragCurrent.y),
            width: abs(dragCurrent.x - dragStart.x),
            height: abs(dragCurrent.y - dragStart.y)
        )
    }

    private func screenRect(for selectionBox: CGRect, in window: NSWindow) -> CGRect {
        guard let contentView = contentViewProvider() else {
            return fallbackScreenRect(for: selectionBox, in: window)
        }

        let flippedRect = CGRect(
            x: selectionBox.minX,
            y: contentView.bounds.height - selectionBox.maxY,
            width: selectionBox.width,
            height: selectionBox.height
        )
        let windowRect = contentView.convert(flippedRect, to: nil)
        return window.convertToScreen(windowRect).integral
    }

    private func fallbackScreenRect(for selectionBox: CGRect, in window: NSWindow) -> CGRect {
        CGRect(
            x: window.frame.minX + selectionBox.minX,
            y: window.frame.maxY - selectionBox.maxY,
            width: selectionBox.width,
            height: selectionBox.height
        ).integral
    }

    private func selectionGesture(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .local)
            .onChanged { value in
                if dragStart == nil {
                    dragStart = value.startLocation
                }
                dragCurrent = CGPoint(
                    x: min(max(value.location.x, 0), size.width),
                    y: min(max(value.location.y, 0), size.height)
                )
            }
            .onEnded { _ in
                defer {
                    dragStart = nil
                    dragCurrent = nil
                }
                guard let selectionBox, selectionBox.width > 12, selectionBox.height > 12, let window = windowProvider() else { return }
                let rect = screenRect(for: selectionBox, in: window)
                model.rememberSelection(rect, from: window)
            }
    }
}

private struct MessageBubble: View {
    let message: ConversationMessage
    let darkGreen: Color

    var body: some View {
        HStack {
            if message.role == .user {
                Spacer(minLength: 180)
            }

            VStack(alignment: .leading, spacing: 8) {
                if message.includesImage {
                    Label("Selected screen area", systemImage: "selection.pin.in.out")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.72))
                }

                Text(message.text)
                    .font(.body)
                    .foregroundStyle(.white)
                    .textSelection(.enabled)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(darkGreen.opacity(message.role == .assistant ? 0.75 : 1.0), in: RoundedRectangle(cornerRadius: 8))

            if message.role == .assistant {
                Spacer(minLength: 180)
            }
        }
    }
}
