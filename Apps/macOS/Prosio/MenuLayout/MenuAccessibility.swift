import AppKit
@preconcurrency import ApplicationServices

/// Keep cross-process calls off the UI thread and AX references local to a single operation.
nonisolated enum MenuAccessibility {
    struct Source: Sendable {
        let pid: pid_t
        let bundle: String
        let name: String
    }

    private static func value(_ item: AXUIElement, _ name: String) -> CFTypeRef? {
        var result: CFTypeRef?
        AXUIElementCopyAttributeValue(item, name as CFString, &result)
        return result
    }

    private static func children(_ item: AXUIElement) -> [AXUIElement] {
        value(item, "AXChildren") as? [AXUIElement] ?? []
    }

    private static func extras(_ pid: pid_t) -> [AXUIElement] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        guard let bar = value(app, "AXExtrasMenuBar"), CFGetTypeID(bar) == AXUIElementGetTypeID() else { return [] }
        return children(bar as! AXUIElement)
    }

    // Window numbers and frames only. Keep the physical order current after
    // Command-drag, display changes and third-party items appearing or closing.
    @MainActor static func barFrames() -> [Int: CGRect]? {
        guard let windows = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] else { return nil }
        var frames: [Int: CGRect] = [:]
        for window in windows where window["kCGWindowLayer"] as? Int == 25 {
            guard let number = window["kCGWindowNumber"] as? Int,
                  let bounds = window["kCGWindowBounds"] as? [String: Double],
                  let x = bounds["X"], let y = bounds["Y"], abs(y) < 1,
                  let width = bounds["Width"], let height = bounds["Height"] else { continue }
            frames[number] = CGRect(x: x, y: y, width: width, height: height)
        }
        return frames
    }

    private static func timeMachineCenter() -> Double? {
        guard CGPreflightScreenCaptureAccess(),
              let windows = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String:Any]] else { return nil }
        for w in windows where w["kCGWindowLayer"] as? Int == 25
            && w["kCGWindowName"] as? String == "com.apple.menuextra.TimeMachine" {
            if let b = w["kCGWindowBounds"] as? [String:Double], let x = b["X"], let width = b["Width"] {
                return x + width / 2
            }
        }
        return nil
    }

    @concurrent static func scan(_ apps: [Source], bounds: CGRect) async -> [MenuIcon] {
        await withTaskGroup(of: [MenuIcon].self) { group in
            for lane in 0..<5 {
                group.addTask {
                    var icons: [MenuIcon] = []
                    for i in stride(from: lane, to: apps.count, by: 5) {
                        if Task.isCancelled { break }
                        let source = apps[i]
                        let system = ["com.apple.controlcenter", "com.apple.systemuiserver"].contains(source.bundle)
                        for (index, item) in extras(source.pid).enumerated() {
                            var point = CGPoint.zero
                            var size = CGSize.zero
                            guard let p = value(item, "AXPosition"), let s = value(item, "AXSize"),
                                  CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID(),
                                  AXValueGetValue(p as! AXValue, .cgPoint, &point),
                                  AXValueGetValue(s as! AXValue, .cgSize, &size),
                                  bounds.contains(point), size.width > 0 else { continue }
                            var label = value(item, "AXDescription") as? String ?? ""
                            var suffix = String(index)
                            if source.bundle == MenuIcon.prosioBundle {
                                let help = value(item, "AXHelp") as? String ?? ""
                                suffix = label.contains("收纳栏") || help.contains("收纳栏") ? "shelf" : "main"
                            } else if source.bundle == "com.apple.systemuiserver" {
                                if label == "Siri" { suffix = "siri" }
                                else if label.isEmpty {
                                    if let x = timeMachineCenter(), abs(x - point.x - size.width / 2) < 5 {
                                        label = "时间机器"
                                        suffix = "timemachine"
                                    } else {
                                        label = "系统菜单栏按钮"
                                    }
                                }
                            } else if source.bundle == "com.apple.controlcenter",
                                      let key = value(item, "AXIdentifier") as? String,
                                      key.hasPrefix("com.apple.menuextra.") {
                                suffix = String(key.dropFirst("com.apple.menuextra.".count)).lowercased()
                                if ["clock","controlcenter"].contains(suffix) { continue }
                            } else if source.bundle == "com.apple.TextInputMenuAgent" {
                                suffix = "input"
                            }
                            // Ignore empty separators (e.g. six-point tray spacers).
                            guard size.width > 8 else { continue }
                            if system && (label.isEmpty || ["时钟","Clock","状态菜单","Status Menu"].contains(label)
                                || label.hasPrefix("控制中心") || label.hasPrefix("Control Center")) { continue }
                            let name = suffix == "shelf" ? "Prosio 收纳栏" : suffix == "input" ? "输入法" : (system ? label : source.name)
                            let id = source.bundle + "#" + suffix
                            icons.append(MenuIcon(id: id, name: name, bundle: source.bundle, pid: source.pid,
                                                  index: index, x: point.x, y: point.y, width: size.width))
                        }
                    }
                    return icons
                }
            }
            var icons: [MenuIcon] = []
            for await batch in group { icons += batch }
            var seen = Set<String>()
            return icons.sorted { $0.x < $1.x }.filter { seen.insert($0.id).inserted }
        }
    }

    @concurrent static func press(_ icon: MenuIcon) async -> Bool {
        let items = extras(icon.pid)
        guard !Task.isCancelled, items.indices.contains(icon.index) else { return false }
        let item = items[icon.index]
        AXUIElementSetMessagingTimeout(item, 0.8)
        let result = AXUIElementPerformAction(item, kAXPressAction as CFString)
        // Some items run a modal menu until the user dismisses it. Never re-press on timeout.
        return result == .success || result == .cannotComplete
    }

    // macOS 26 Settings exposes the third-party list as alternating labels and switches.
    // Refuse other hierarchies, duplicate labels and identified system controls.
    private static func toggle(in node: AXUIElement, name: String, control: String?, depth: Int = 0) -> AXUIElement? {
        guard depth < 11 else { return nil }
        let nodes = children(node)
        if let control {
            let matches = nodes.filter { value($0, "AXIdentifier") as? String == control && value($0, "AXRole") as? String == "AXCheckBox" }
            if matches.count == 1 { return matches.first }
        }
        if control == nil, nodes.count >= 2, nodes.count.isMultiple(of: 2),
           value(nodes[0], "AXRole") as? String == "AXStaticText",
           value(nodes[1], "AXRole") as? String == "AXCheckBox" {
            let matches = nodes.indices.filter { value(nodes[$0], "AXValue") as? String == name }
            guard matches.count == 1, let i = matches.first, i.isMultiple(of: 2),
                  value(nodes[i], "AXRole") as? String == "AXStaticText",
                  value(nodes[i+1], "AXRole") as? String == "AXCheckBox",
                  value(nodes[i+1], "AXIdentifier") == nil else { return nil }
            return nodes[i+1]
        }
        for child in nodes where ["AXGroup","AXSplitGroup","AXScrollArea"].contains(value(child,"AXRole") as? String ?? "") {
            if let box = toggle(in: child, name: name, control: control, depth: depth+1) { return box }
        }
        return nil
    }

    enum PaneState: Equatable { case closed, ready, occupied, unavailable }

    // AXWindows can be empty for a background pane that is still exposed as
    // AXMainWindow. Reuse that window without raising or unhiding the app.
    private static func settingsWindows(_ root: AXUIElement) -> [AXUIElement]? {
        let listed = value(root, "AXWindows") as? [AXUIElement]
        if let listed, !listed.isEmpty { return listed }
        for attribute in ["AXMainWindow", "AXFocusedWindow"] {
            if let window = value(root, attribute), CFGetTypeID(window) == AXUIElementGetTypeID() {
                return [window as! AXUIElement]
            }
        }
        return listed
    }

    private static func menuWindow(_ windows: [AXUIElement]) -> AXUIElement? {
        windows.first { ["菜单栏", "Menu Bar"].contains(value($0, "AXTitle") as? String ?? "") }
    }

    @concurrent static func paneState(pid: pid_t) async -> PaneState {
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.35)
        guard let windows = settingsWindows(root) else { return .unavailable }
        if windows.isEmpty { return .closed }
        return menuWindow(windows) == nil ? .occupied : .ready
    }

    // Opening a Settings URL normally activates Settings, even when the correct
    // pane is already present. Only launch in the background when no pane exists.
    @MainActor static func backgroundPane() async -> (pid: pid_t?, state: PaneState) {
        guard AXIsProcessTrusted(), !Task.isCancelled else { return (nil, .unavailable) }
        let id = "com.apple.systempreferences"
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first {
            let state = await paneState(pid: app.processIdentifier)
            switch state {
            case .ready: return (app.processIdentifier, .ready)
            case .occupied, .unavailable: return (nil, state)
            case .closed: break
            }
        }
        guard !Task.isCancelled, let url = URL(string: "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension") else {
            return (nil, .unavailable)
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        config.hides = true
        config.addsToRecentItems = false
        guard let app = try? await NSWorkspace.shared.open(url, configuration: config),
              app.bundleIdentifier == id else { return (nil, .unavailable) }
        for _ in 0..<18 {
            guard !Task.isCancelled, !app.isTerminated else { return (nil, .unavailable) }
            if await paneState(pid: app.processIdentifier) == .ready {
                return (app.processIdentifier, .ready)
            }
            try? await Task.sleep(for: .milliseconds(150))
        }
        return (nil, .unavailable)
    }

    enum SwitchResult: Equatable { case notReady, verified, failed }

    @concurrent static func setVisible(_ visible: Bool, name: String, control: String?, settingsPID: pid_t) async -> SwitchResult {
        let root = AXUIElementCreateApplication(settingsPID)
        AXUIElementSetMessagingTimeout(root, 0.35)
        guard let windows = settingsWindows(root),
              let win = menuWindow(windows), !Task.isCancelled else { return .failed }
        guard let box = toggle(in: win, name: name, control: control),
              let current = value(box, "AXValue") as? NSNumber else { return .notReady }
        if current.boolValue == visible { return .verified }
        // Never retry a press after an ambiguous reply. A second press could undo it.
        guard !Task.isCancelled, AXUIElementPerformAction(box, kAXPressAction as CFString) == .success else { return .failed }
        for _ in 0..<5 {
            try? await Task.sleep(for: .milliseconds(100))
            if (value(box, "AXValue") as? NSNumber)?.boolValue == visible { return .verified }
        }
        return .failed
    }
}
