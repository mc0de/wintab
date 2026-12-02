import AppKit
import ScreenCaptureKit

/// Window thumbnails via ScreenCaptureKit, cached so minimized windows
/// (which can't be captured) still show their last known contents.
@MainActor
final class Thumbnailer {
    static let shared = Thumbnailer()

    /// Capture size in pixels: the tile's thumbnail area at 2x, no larger.
    nonisolated static let maxPixels = CGSize(width: 440, height: 290)

    private(set) var cache: [CGWindowID: CGImage] = [:]
    private var frontCaptureScheduled = false
    private var periodic: Timer?

    var hasPermission: Bool { CGPreflightScreenCaptureAccess() }

    func start() {
        // Keep the active window's thumbnail fresh, so it's there after it gets minimized.
        periodic = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in
            MainActor.assumeIsolated { self.captureFrontWindowSoon() }
        }
        periodic?.tolerance = 2
    }

    func retain(only alive: Set<CGWindowID>) {
        cache = cache.filter { alive.contains($0.key) }
    }

    func captureFrontWindowSoon() {
        guard !frontCaptureScheduled, hasPermission else { return }
        frontCaptureScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            self.frontCaptureScheduled = false
            guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier, pid != getpid() else { return }
            let axApp = AXUIElementCreateApplication(pid)
            guard let w = axApp.element(kAXFocusedWindowAttribute), let id = w.windowID,
                  w.bool(kAXMinimizedAttribute) != true else { return }
            self.capture([id], onBatch: nil)
        }
    }

    /// Captures the given on-screen windows. `onBatch` gets new images on the
    /// main actor, coalesced so the UI re-renders once per run-loop turn, not per window.
    func capture(_ ids: [CGWindowID], onBatch: (([CGWindowID: CGImage]) -> Void)?) {
        guard !ids.isEmpty, hasPermission else { return }
        let wanted = Set(ids)
        Task { @MainActor in
            // On-screen only: minimized / hidden windows can't be captured anyway,
            // and the on-screen list is much cheaper to build.
            guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) else { return }
            let windows = content.windows.filter { wanted.contains($0.windowID) }
            var pending: [CGWindowID: CGImage] = [:]
            var flushScheduled = false
            await withTaskGroup(of: (CGWindowID, CGImage?).self) { group in
                for window in windows {
                    group.addTask { (window.windowID, await Self.shot(window)) }
                }
                for await (id, image) in group {
                    guard let image else { continue }
                    self.cache[id] = image
                    guard let onBatch else { continue }
                    pending[id] = image
                    if !flushScheduled {
                        flushScheduled = true
                        DispatchQueue.main.async {
                            flushScheduled = false
                            let batch = pending
                            pending.removeAll()
                            if !batch.isEmpty { onBatch(batch) }
                        }
                    }
                }
            }
        }
    }

    nonisolated private static func shot(_ window: SCWindow) async -> CGImage? {
        let frame = window.frame
        guard frame.width > 1, frame.height > 1 else { return nil }
        let ratio = min(maxPixels.width / frame.width, maxPixels.height / frame.height, 2)
        let config = SCStreamConfiguration()
        config.width = max(1, Int(frame.width * ratio))
        config.height = max(1, Int(frame.height * ratio))
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        let filter = SCContentFilter(desktopIndependentWindow: window)
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) else { return nil }
        return isBlank(image) ? nil : image
    }

    /// Windows mid-animation sometimes come back as fully transparent frames.
    nonisolated private static func isBlank(_ image: CGImage) -> Bool {
        let w = 8, h = 8
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return stride(from: 3, to: pixels.count, by: 4).allSatisfy { pixels[$0] == 0 }
    }
}
