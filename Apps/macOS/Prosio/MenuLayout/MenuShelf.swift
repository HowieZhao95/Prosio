import SwiftUI

final class MenuShelf: NSObject {
    private var statusItem: NSStatusItem?
    private unowned let manager: MenuOrganizer
    private let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
    private var outside: Any?
    private var inside: Any?
    private var presentingPID: pid_t?
    var isVisible: Bool { panel.isVisible }

    init(manager: MenuOrganizer) {
        self.manager = manager
        super.init()
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient]
        panel.hidesOnDeactivate = false
    }

    func installButton() {
        guard statusItem == nil else { return }
        // Keep the shortcut and the button independent. A disabled or conflicting
        // hotkey must not make the shelf inaccessible.
        let name = "ProsioShelf"
        let defaults = UserDefaults.standard
        let key = "NSStatusItem Preferred Position " + name
        if defaults.object(forKey: key) == nil {
            let anchor = defaults.integer(forKey: "NSStatusItem Preferred Position Item-0")
            defaults.set((100...600).contains(anchor) ? anchor + 28 : 260, forKey: key)
        }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.autosaveName = name
        item.button?.target = self
        item.button?.action = #selector(toggleShelf)
        item.button?.sendAction(on: .leftMouseDown)
        statusItem = item
        updateButton(expanded: false)
    }

    func uninstallButton() {
        close()
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
        statusItem = nil
    }

    @objc private func toggleShelf() { manager.toggle() }

    private func updateButton(expanded: Bool) {
        let title = expanded ? "收起收纳栏" : "展开收纳栏"
        let image = NSImage(systemSymbolName: expanded ? "chevron.up.circle.fill" : "chevron.down.circle",
                            accessibilityDescription: title)
        statusItem?.button?.image = image?.withSymbolConfiguration(.init(pointSize: 16, weight: .semibold))
        statusItem?.button?.setAccessibilityLabel(title)
        statusItem?.button?.toolTip = "Prosio · " + title
    }

    func show(error: String? = nil) {
        close()
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
        let frame = screen.frame
        let width = min(648, frame.width - 24)
        let top = frame.maxY - max(screen.safeAreaInsets.top, NSStatusBar.system.thickness) - 6
        let size = NSSize(width: width, height: manager.authorized ? 86 : 112)
        let content = MenuShelfView(organizer: manager, error: error, dismiss: { [weak self] in self?.close() })
        panel.contentView = NSHostingView(rootView: content.frame(width: width, height: size.height))
        panel.setFrame(NSRect(origin: NSPoint(x: frame.maxX - width - 12, y: top - size.height), size: size), display: true)
        panel.orderFrontRegardless()
        updateButton(expanded: true)
        // A nonactivating panel may already belong to a background app. Keyboard
        // app switches and Space changes need no mouse event or Prosio deactivation.
        presentingPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification,
                     NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            workspace.addObserver(self, selector: #selector(contextChanged), name: name, object: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(contextChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        let events: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]
        outside = NSEvent.addGlobalMonitorForEvents(matching: events) { [weak self] event in
            if event.type != .keyDown || event.keyCode == 53 { self?.close() }
        }
        inside = NSEvent.addLocalMonitorForEvents(matching: events) { [weak self] event in
            guard let self else { return event }
            if event.type == .keyDown {
                if event.keyCode == 53 { close(); return nil }
            } else if event.window !== panel {
                if let buttonWindow = statusItem?.button?.window, event.window === buttonWindow { return event }
                close()
            }
            return event
        }
    }

    @objc private func contextChanged(_ notification: Notification) {
        // A queued activation of the already-frontmost app can arrive just after show().
        if notification.name == NSWorkspace.didActivateApplicationNotification,
           let presentingPID,
           let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
           app.processIdentifier == presentingPID { return }
        close()
    }

    func close() {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self, name: NSApplication.didChangeScreenParametersNotification, object: nil)
        for monitor in [outside, inside].compactMap({$0}) { NSEvent.removeMonitor(monitor) }
        presentingPID = nil
        outside = nil
        inside = nil
        updateButton(expanded: false)
        panel.orderOut(nil)
        panel.contentView = nil
    }
}

private struct MenuShelfView: View {
    let organizer: MenuOrganizer
    let error: String?
    let dismiss: () -> Void
    @State private var all = false
    @State private var offset: CGFloat = 0
    @State private var limit: CGFloat = 0
    @State private var position = ScrollPosition(edge: .leading)

    var body: some View {
        let icons = organizer.layout.shelf(organizer.items, left: organizer.cutoff, all: all)
        VStack(spacing: 4) {
            HStack(spacing: 10) {
                Text(all ? "全部按钮" : "收纳").fontWeight(.semibold)
                Text("\(icons.count)").foregroundStyle(.secondary).monospacedDigit()
                if organizer.refreshing { ProgressView().controlSize(.mini) }
                if let error { Text(error).font(.caption).foregroundStyle(.secondary) }
                Spacer()
                if organizer.authorized && !organizer.permissions.screenCaptureGranted {
                    Button("显示原按钮…") { dismiss(); organizer.requestButtonAccess() }
                        .help("需要屏幕录制权限来显示菜单栏按钮")
                }
                Button(all ? "仅收纳" : "全部按钮") { all.toggle(); position.scrollTo(edge: .leading) }
                Button {
                    dismiss()
                    organizer.openLayoutSettings()
                } label: { Image(systemName: "slider.horizontal.3") }.help("管理菜单栏布局")
                Button(action: dismiss) { Image(systemName: "xmark") }.help("收起 (Esc)")
            }.padding(.horizontal, 9)
            if !organizer.authorized {
                MenuAccessPrompt(organizer: organizer, beforeRequest: dismiss)
            } else if icons.isEmpty {
                Text(organizer.refreshing ? "正在读取菜单栏…" : "没有收纳项。点「全部按钮」查看其他按钮。")
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 4) {
                    Button { position.scrollTo(x: max(0, offset - 432)) } label: {
                        Image(systemName: "chevron.left").frame(width: 22, height: 40)
                    }.disabled(offset <= 0)
                    ScrollView(.horizontal) {
                        HStack(spacing: 4) {
                            ForEach(icons) { icon in
                                Button { organizer.activate(icon) } label: { MenuButtonFace(organizer: organizer, item: icon) }
                            }
                        }.scrollTargetLayout()
                    }
                    .scrollIndicators(.hidden)
                    .scrollPosition($position)
                    .onScrollGeometryChange(for: CGPoint.self) {
                        CGPoint(x: $0.contentOffset.x, y: $0.contentSize.width - $0.containerSize.width)
                    } action: { _, metrics in
                        offset = max(0, metrics.x)
                        limit = max(0, metrics.y)
                    }
                    .background(WheelBridge { delta in
                        position.scrollTo(x: min(limit, max(0, offset + delta)))
                    })
                    Button { position.scrollTo(x: min(limit, offset + 432)) } label: {
                        Image(systemName: "chevron.right").frame(width: 22, height: 40)
                    }.disabled(offset >= limit - 1)
                }
            }
        }
        .buttonStyle(.plain).padding(10)
        .task { await organizer.watchButtons() }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 17))
    }
}

/// Preserve native trackpad momentum. Translate vertical wheels only inside the shelf.
private struct WheelBridge: NSViewRepresentable {
    let scroll: (CGFloat) -> Void
    func makeNSView(context: Context) -> Bridge { Bridge() }
    func updateNSView(_ view: Bridge, context: Context) { view.scroll = scroll }

    final class Bridge: NSView {
        var scroll: ((CGFloat) -> Void)?
        private var monitor: Any?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, window === event.window, bounds.contains(convert(event.locationInWindow, from: nil)),
                      abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX) else { return event }
                scroll?(-event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 24))
                return nil
            }
        }
    }
}
