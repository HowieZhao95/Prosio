import AppKit
@preconcurrency import ScreenCaptureKit

/// On macOS 26 Control Center hosts third-party status buttons as separate windows.
/// A display crop would lose the ones obscured by the notch. Read only matched button
/// windows, never the desktop or any application's document windows.
nonisolated enum MenuButtonArt {
    struct Face: Sendable {
        let image: CGImage
        let width: CGFloat
        let height: CGFloat
        let lightInk: Bool?
    }

    @concurrent static func read(_ items: [MenuIcon], height: CGFloat) async -> [String: Face] {
        guard !items.isEmpty, CGPreflightScreenCaptureAccess(),
              let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        else { return [:] }
        let windows = content.windows.filter {
            $0.windowLayer == 25 && $0.owningApplication?.bundleIdentifier == "com.apple.controlcenter"
                && abs($0.frame.minY) < 1 && abs($0.frame.height - height) < 2
        }
        var result: [String: Face] = [:]
        for item in items {
            if Task.isCancelled { break }
            guard let window = windows.min(by: { abs($0.frame.midX - item.center) < abs($1.frame.midX - item.center) }),
                  abs(window.frame.midX - item.center) < 6,
                  abs(window.frame.width - item.width) < 12 else { continue }
            let config = SCScreenshotConfiguration()
            config.showsCursor = false
            config.ignoreClipping = true
            config.ignoreShadows = true
            config.dynamicRange = .sdr
            let filter = SCContentFilter(desktopIndependentWindow: window)
            guard let shot = try? await SCScreenshotManager.captureScreenshot(contentFilter: filter, configuration: config),
                  let image = shot.sdrImage, let light = classify(image) else { continue }
            result[item.id] = Face(image: image, width: window.frame.width, height: window.frame.height, lightInk: light == .color ? nil : light == .light)
        }
        return result
    }

    // Some fullscreen spaces return an entirely transparent buffer. Retain the last
    // known button rather than replacing it with an invisible click target.
    private enum Ink { case color, light, dark }
    private static func classify(_ image: CGImage) -> Ink? {
        var pixels = [UInt8](repeating: 0, count: 24 * 24 * 4)
        pixels.withUnsafeMutableBytes { bytes in
            let ctx = CGContext(data: bytes.baseAddress, width: 24, height: 24, bitsPerComponent: 8,
                                bytesPerRow: 96, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            ctx?.interpolationQuality = .high
            ctx?.draw(image, in: CGRect(x: 0, y: 0, width: 24, height: 24))
        }
        var alpha = 0, intensity = 0, color = 0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let r = Int(pixels[i]), g = Int(pixels[i+1]), b = Int(pixels[i+2]), a = Int(pixels[i+3])
            alpha += a
            intensity += r + g + b
            if max(r,g,b) - min(r,g,b) > 14 { color += a }
        }
        guard alpha > 400 else { return nil }
        if color > alpha / 16 { return .color }
        return intensity > alpha * 3 / 2 ? .light : .dark
    }

    // An offline status item has no window. Read only menu-specific artwork
    // from the installed bundle, never its Dock icon or executable.
    @MainActor static func resource(for item: MenuIcon) -> Face? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: item.bundle),
              let bundle = Bundle(url: url) else { return nil }
        let names = ["StatusIcon", "statusBarImageEnabled", "statusBarShapeCircleEnabled", "menubar-icon-dark",
                     "menubar_icon", "MenuBarIcon", "StatusBarIcon", "TrayIcon", "StatusItemTemplate"]
        for name in names {
            guard let icon = bundle.image(forResource: name),
                  icon.size.width > 0, icon.size.height > 0, icon.size.height <= 36,
                  let cg = icon.cgImage(forProposedRect: nil, context: nil, hints: nil),
                  let ink = classify(cg) else { continue }
            return Face(image: cg, width: icon.size.width, height: icon.size.height,
                        lightInk: ink == .color ? nil : ink == .light)
        }
        return nil
    }

    @MainActor static func saved(_ data: Data) -> Face? {
        guard let rep = NSBitmapImageRep(data: data), let cg = rep.cgImage,
              let ink = classify(cg) else { return nil }
        return Face(image: cg, width: rep.size.width, height: rep.size.height,
                    lightInk: ink == .color ? nil : ink == .light)
    }

    @MainActor static func encode(_ face: Face) -> Data? {
        let rep = NSBitmapImageRep(cgImage: face.image)
        rep.size = NSSize(width: face.width, height: face.height)
        return rep.representation(using: .png, properties: [:])
    }
}

private extension MenuIcon {
    nonisolated var center: Double { x + width / 2 }
}
