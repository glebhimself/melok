import AppKit
import ScreenCaptureKit

struct ScreenRegionCapture {
    static func capture(rect: CGRect) async throws -> Data? {
        guard rect.width > 1, rect.height > 1 else { return nil }
        let image = try await SCScreenshotManager.captureImage(in: rect)
        let bitmap = NSBitmapImageRep(cgImage: image)
        return bitmap.representation(using: .png, properties: [:])
    }
}
