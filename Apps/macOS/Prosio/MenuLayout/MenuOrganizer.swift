import AppKit
import Carbon.HIToolbox
import Observation

@Observable final class MenuOrganizer {
    private let defaults: UserDefaults
    let permissions: PermissionsManager
    private(set) var layout: MenuLayout
    private(set) var live: [MenuIcon] = []
    private(set) var cutoff: Double = 0
    private(set) var refreshing = false
    private(set) var syncing = false
    private(set) var conflict = false
    private let savedFaceKey = "prosio.menu.hiddenButtonPNG"
    private(set) var faces: [String: MenuButtonArt.Face] = [:]
    @ObservationIgnored private var readingButtons = false
    @ObservationIgnored private let dragToken = UUID().uuidString + ":"
    var notice: String?
    // Only an explicit user action may reinsert a removed status item.
    var mainItemInserted = true
    let openLayoutSettings: () -> Void
    @ObservationIgnored private(set) var activation: Task<Void, Never>?
    @ObservationIgnored private var lastActivationError: String?
    var enabled: Bool {
        didSet { defaults.set(enabled, forKey: "prosio.menu.shortcut"); start() }
    }
    @ObservationIgnored private var scan: Task<Void, Never>?
    @ObservationIgnored private var sync: Task<Void, Never>?
    @ObservationIgnored private var shortcut: EventHotKeyRef?
    @ObservationIgnored private var handler: EventHandlerRef?
    @ObservationIgnored private lazy var shelf = MenuShelf(manager: self)

    init(defaults: UserDefaults, permissions: PermissionsManager, openLayoutSettings: @escaping () -> Void) {
        self.openLayoutSettings = openLayoutSettings
        self.defaults = defaults
        self.permissions = permissions
        enabled = defaults.object(forKey: "prosio.menu.shortcut") as? Bool ?? true
        let legacy = defaults === UserDefaults.standard ? defaults.persistentDomain(forName: "local.howiez.TopBar") : nil
        layout = MenuLayout.load(defaults, legacy: legacy ?? [:])
    }

    var items: [MenuIcon] { layout.arranged(live) }
    var authorized: Bool { permissions.statuses[.accessibility] == .granted }

    // A process-local nonce prevents arbitrary dropped text from changing system settings.
    func dragPayload(_ icon: MenuIcon) -> String { dragToken + icon.id }

    func draggedID(_ text: String) -> String? {
        guard text.hasPrefix(dragToken) else { return nil }
        let id = String(text.dropFirst(dragToken.count))
        return items.contains(where: { $0.id == id && !$0.isProsio }) ? id : nil
    }

    func watchButtons(followBar: Bool = false) async {
        var previousFrames: [Int: CGRect]?
        while !Task.isCancelled {
            let visible = authorized && !refreshing && !syncing && NSApp.windows.contains {
                $0.isVisible && $0.frame.height > 50 && $0.occlusionState.contains(.visible)
            }
            if followBar, visible, let frames = MenuAccessibility.barFrames() {
                // Refresh AX positions only on a layout change, not on every icon animation.
                if let previousFrames, previousFrames != frames { refresh() }
                previousFrames = frames
            }
            if visible, !refreshing, permissions.screenCaptureGranted, !live.isEmpty, !readingButtons {
                readingButtons = true
                let snapshot = live
                let height = max(NSStatusBar.system.thickness, NSScreen.screens.first?.safeAreaInsets.top ?? 0)
                let updated = await MenuButtonArt.read(snapshot, height: height)
                readingButtons = false
                if !Task.isCancelled && snapshot == live && !updated.isEmpty {
                    faces.merge(updated) { _, newer in newer }
                }
            }
            do { try await Task.sleep(for: .milliseconds(refreshing ? 160 : 1800)) }
            catch { return }
        }
    }

    func restoreMainItem() {
        mainItemInserted = true
        notice = "如图标仍未出现，请在系统菜单栏设置中检查 Prosio 开关。"
    }

    func requestButtonAccess() {
        permissions.requestScreenCapture()
        if !permissions.screenCaptureGranted { permissions.openScreenCaptureSettings() }
    }

    private func updateHiddenFaces() {
        let saved = defaults.dictionary(forKey: savedFaceKey) as? [String: Data] ?? [:]
        let retained = saved.filter { layout.hiddenNames[$0.key] != nil }
        if retained.count != saved.count { defaults.set(retained, forKey: savedFaceKey) }
        for item in items where item.pid == 0 && faces[item.id] == nil {
            faces[item.id] = retained[item.id].flatMap(MenuButtonArt.saved) ?? MenuButtonArt.resource(for: item)
        }
    }

    private func rememberFace(_ id: String) {
        guard let face = faces[id], let data = MenuButtonArt.encode(face) else { return }
        var saved = defaults.dictionary(forKey: savedFaceKey) as? [String: Data] ?? [:]
        saved[id] = data
        defaults.set(saved, forKey: savedFaceKey)
    }

    func refresh() {
        permissions.refresh()
        if !authorized || !permissions.screenCaptureGranted { faces = [:] }
        guard authorized else { live = []; return }
        guard !refreshing, !syncing, let display = NSScreen.screens.first else { return }
        // AXExtrasMenuBar reports primary-screen coordinates even for mirrored menu bars.
        let frame = display.frame
        let height = max(32, display.safeAreaInsets.top, NSStatusBar.system.thickness)
        cutoff = Double(display.auxiliaryTopRightArea?.minX ?? min(420, frame.width * 0.35))
        let bounds = CGRect(x: 0, y: 0, width: frame.width, height: height)
        let apps: [MenuAccessibility.Source] = NSWorkspace.shared.runningApplications.compactMap { app in
            guard let name = app.localizedName,
                  let id = app.bundleIdentifier ?? app.bundleURL?.path,
                  id != "local.howiez.TopBar",
                  app.activationPolicy != .prohibited || ["com.apple.controlcenter","com.apple.systemuiserver"].contains(id)
            else { return nil }
            return .init(pid: app.processIdentifier, bundle: id, name: name)
        }
        refreshing = true
        scan = Task {
            defer { refreshing = false }
            let icons = await MenuAccessibility.scan(apps, bounds: bounds)
            guard !Task.isCancelled, AXIsProcessTrusted() else { live = []; return }
            if !syncing, layout.reconcile(icons) {
                layout.store(defaults)
                notice = "已按顶部菜单栏实际状态更新分组。"
            }
            let ids = Set(icons.map(\.id)).union(layout.hiddenNames.keys)
            faces = faces.filter { ids.contains($0.key) }
            live = icons
            updateHiddenFaces()
        }
    }

    func move(_ id: String, to zone: MenuZone?, before next: String? = nil) {
        guard !syncing, !refreshing, id != next, let item = items.first(where: { $0.id == id }), !item.isProsio else { return }
        let previous = layout.zone(item, left: cutoff)
        let hiding = previous != .hidden && zone == .hidden
        let restoring = zone != .hidden && layout.hiddenNames[id] != nil
        if hiding && item.systemControl == nil {
            guard !item.bundle.hasPrefix("com.apple."),
                  live.filter({ $0.name == item.name || $0.bundle == item.bundle }).count == 1 else {
                notice = "无法单独隐藏此按钮，请在系统菜单栏设置中调整。"
                return
            }
        }
        if previous == .pinned && zone == .pinned {
            notice = "常驻顺序跟随系统。请按住 ⌘ 在顶部菜单栏拖动按钮。"
            return
        }
        var proposed = layout
        proposed.move(id, to: zone, before: next, items: items)
        notice = nil
        if hiding || restoring {
            if hiding { proposed.hiddenNames[id] = item.name }
            else { proposed.hiddenNames.removeValue(forKey: id) }
            synchronize(item, visible: restoring, proposed: proposed)
        } else {
            layout = proposed
            layout.store(defaults)
            if zone == .pinned && item.x < cutoff {
                notice = "此按钮仍在遮挡区。按住 ⌘ 将原按钮拖到右侧，或从下排打开。"
            }
        }
    }

    func reset() {
        guard !syncing else { return }
        layout.reset()
        layout.store(defaults)
        notice = "已恢复自动排列，系统隐藏项仍可拖回。"
    }

    func openSystemPane() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    private func synchronize(_ item: MenuIcon, visible: Bool, proposed: MenuLayout) {
        syncing = true
        let name = layout.hiddenNames[item.id] ?? item.name
        notice = "正在核对系统菜单栏开关…"
        sync = Task {
            defer { syncing = false }
            let pane = await MenuAccessibility.backgroundPane()
            guard let pid = pane.pid else {
                notice = pane.state == .occupied
                    ? "系统设置正在显示其他页面。请先关闭该窗口，再拖动按钮。"
                    : "无法在后台读取菜单栏设置。请点下方「系统菜单栏设置」后重试。"
                return
            }
            var verified = false
            for _ in 0..<5 {
                guard !Task.isCancelled else { return }
                let result = await MenuAccessibility.setVisible(visible, name: name, control: item.systemControl, settingsPID: pid)
                if result != .notReady {
                    verified = result == .verified
                    break
                }
                try? await Task.sleep(for: .milliseconds(160))
            }
            guard !Task.isCancelled else { return }
            if verified {
                if !visible { rememberFace(item.id) }
                layout = proposed
                layout.store(defaults)
                notice = visible ? "系统已允许显示此按钮。" : "已隐藏，拖回即可恢复。"
            } else {
                notice = "未能确认系统开关，已保留原分组。可在系统菜单栏设置中调整。"
            }
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            syncing = false
            refresh()
        }
    }

    var isShelfVisible: Bool { shelf.isVisible }

    func dismissShelf() {
        activation?.cancel()
        activation = nil
        shelf.close()
    }

    func toggle() {
        if isShelfVisible { dismissShelf(); return }
        activation?.cancel()
        refresh()
        shelf.show(error: lastActivationError)
        lastActivationError = nil
    }

    func activate(_ icon: MenuIcon) {
        guard !icon.isProsio else { return }
        dismissShelf()
        lastActivationError = nil
        activation = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(90)) } catch { return }
            if let app = NSRunningApplication(processIdentifier: icon.pid),
               (app.bundleIdentifier ?? app.bundleURL?.path) == icon.bundle,
               await MenuAccessibility.press(icon) { return }
            guard !Task.isCancelled, let self else { return }
            // A delayed AX failure must never resurrect a dismissed popup.
            let error = "无法打开菜单，请使用原按钮。"
            lastActivationError = error
            notice = error
        }
    }

    func start() {
        shelf.installButton()
        unregister()
        conflict = false
        guard enabled else { return }
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, data in
            guard let event, let data else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                 nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr, id.signature == 0x50724D42, id.id == 1
            else { return OSStatus(eventNotHandledErr) }
            MainActor.assumeIsolated { Unmanaged<MenuOrganizer>.fromOpaque(data).takeUnretainedValue().toggle() }
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr, RegisterEventHotKey(UInt32(kVK_ANSI_B), UInt32(cmdKey | optionKey),
              EventHotKeyID(signature: 0x50724D42, id: 1), GetApplicationEventTarget(), 0, &shortcut) == noErr
        else { conflict = true; unregister(); return }
    }

    private func unregister() {
        if let shortcut { UnregisterEventHotKey(shortcut) }
        if let handler { RemoveEventHandler(handler) }
        shortcut = nil
        handler = nil
    }

    func shutdown() {
        unregister()
        activation?.cancel()
        scan?.cancel()
        sync?.cancel()
        shelf.uninstallButton()
    }
}
