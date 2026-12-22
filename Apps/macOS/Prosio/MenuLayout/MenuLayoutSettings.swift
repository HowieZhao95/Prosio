import SwiftUI

/// Each control corresponds to an AX status item, including apps with multiple items.
struct MenuButtonFace: View {
    let organizer: MenuOrganizer
    let item: MenuIcon
    @State private var hovering = false
    @Environment(\.colorScheme) private var scheme

    static func width(_ item: MenuIcon, organizer: MenuOrganizer) -> CGFloat {
        let width = organizer.faces[item.id]?.width ?? CGFloat(item.width)
        return min(330, max(34, width + 6))
    }

    var body: some View {
        Group {
            if item.isProsio {
                Image(systemName: item.isShelfButton ? "chevron.down.circle" : "waveform")
                    .font(.system(size: 16, weight: .semibold))
            } else if let face = organizer.faces[item.id] {
                let image = Image(decorative: face.image, scale: CGFloat(face.image.width) / face.width)
                    .resizable().scaledToFit().frame(maxWidth: face.width, maxHeight: face.height)
                if item.pid == 0 && face.lightInk != nil && face.height <= 24 {
                    Color.primary.frame(width: face.width, height: face.height).mask(image)
                } else if let light = face.lightInk, light != (scheme == .dark) {
                    image.colorInvert()
                } else {
                    image
                }
            } else {
                // Keep unavailable controls draggable without substituting app artwork or labels.
                Image(systemName: "ellipsis.circle").font(.system(size: 16)).foregroundStyle(.secondary)
            }
        }
        .frame(width: Self.width(item, organizer: organizer), height: 40)
        .background(hovering ? Color.primary.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 7))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .help(item.name)
        .accessibilityLabel(item.name)
    }
}

struct MenuAccessPrompt: View {
    let organizer: MenuOrganizer
    var beforeRequest: () -> Void = {}

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "accessibility").font(.title2)
            Text("允许 Prosio 使用辅助功能，才能读取和打开菜单栏按钮。")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("前往授权") {
                beforeRequest()
                Task {
                    await organizer.permissions.request(.accessibility)
                    if !organizer.authorized { organizer.permissions.openSystemSettings(for: .accessibility) }
                }
            }
        }.padding(12)
    }
}

struct MenuLayoutSettings<MainMenu: View>: View {
    @Bindable var organizer: MenuOrganizer
    @ViewBuilder let mainMenu: () -> MainMenu
    @State private var presentingMenu = false
    @State private var resetting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Toggle("⌥⌘B 展开下排", isOn: $organizer.enabled).toggleStyle(.switch).controlSize(.small)
                if organizer.conflict { Text("快捷键被占用").foregroundStyle(.orange) }
                Spacer()
                if organizer.authorized && !organizer.permissions.screenCaptureGranted {
                    Button("显示原按钮…") { organizer.requestButtonAccess() }
                        .help("授权屏幕录制以读取菜单栏按钮外观，仅在本机显示。")
                }
                if organizer.refreshing || organizer.syncing { ProgressView().controlSize(.small) }
                Button { organizer.refresh() } label: { Image(systemName: "arrow.clockwise") }
                    .help("重新读取按钮").disabled(organizer.refreshing || organizer.syncing)
                Button("预览下排") { organizer.toggle() }.disabled(!organizer.authorized)
            }
            if organizer.authorized {
                ForEach(MenuZone.allCases, id: \.self) { zone in
                    MenuLane(organizer: organizer, zone: zone)
                }.disabled(organizer.syncing)
                Text(organizer.notice ?? "悬停查看名称，拖动分组。常驻按钮请按住 ⌘ 在系统顶栏排序。")
                    .font(.callout).foregroundStyle(.secondary).lineLimit(2).frame(height: 34, alignment: .topLeading)
            } else {
                Spacer()
                MenuAccessPrompt(organizer: organizer)
                Spacer()
            }
            HStack {
                Button("系统菜单栏设置…") { organizer.openSystemPane() }
                if !organizer.mainItemInserted {
                    Button {
                        presentingMenu = true
                    } label: {
                        Label("Prosio 主菜单", systemImage: "waveform")
                    }
                    .popover(isPresented: $presentingMenu, arrowEdge: .top, content: mainMenu)
                    Button("恢复 Prosio 图标") { organizer.restoreMainItem() }
                }
                Spacer()
                Button("恢复自动布局…") { resetting = true }.disabled(organizer.syncing)
            }
        }
        .padding(20)
        .confirmationDialog("恢复自动布局并清除排序？系统隐藏项会保留。", isPresented: $resetting, titleVisibility: .visible) {
            Button("恢复自动布局") { organizer.reset() }
        }
        .onAppear { organizer.refresh() }
        .task { await organizer.watchButtons(followBar: true) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in organizer.refresh() }
    }
}

private struct MenuLane: View {
    let organizer: MenuOrganizer
    let zone: MenuZone
    @State private var targeted = false
    @State private var position = ScrollPosition(edge: .leading)
    @State private var metrics = CGPoint.zero

    private var detail: String {
        switch zone {
        case .pinned: "与系统顶栏顺序一致，包含已收纳的原按钮"
        case .shelf: "始终在下排显示，保留原按钮"
        case .hidden: "关闭系统菜单栏按钮，拖回可恢复"
        }
    }

    var body: some View {
        let icons = organizer.layout.lane(zone, items: organizer.items, left: organizer.cutoff)
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                Text(zone.title).fontWeight(.semibold)
                Text("\(icons.count)").monospacedDigit().foregroundStyle(.secondary)
                Text(detail).font(.caption).foregroundStyle(.secondary)
                Spacer()
                if metrics.y > 1 {
                    Button { position.scrollTo(x: max(0, metrics.x - 576)) } label: {
                        Image(systemName: "chevron.left").frame(width: 22, height: 16)
                    }.disabled(metrics.x < 1).help("上一页").buttonStyle(.plain)
                    Button { position.scrollTo(x: min(metrics.y, metrics.x + 576)) } label: {
                        Image(systemName: "chevron.right").frame(width: 22, height: 16)
                    }.disabled(metrics.x >= metrics.y - 1).help("下一页").buttonStyle(.plain)
                }
            }
            GeometryReader { geometry in
                ScrollView(.horizontal) {
                    HStack(spacing: 4) {
                        ForEach(icons) { icon in
                            if icon.isProsio {
                                MenuButtonFace(organizer: organizer, item: icon)
                            } else {
                                MenuButtonFace(organizer: organizer, item: icon)
                                    .draggable(organizer.dragPayload(icon)) { MenuButtonFace(organizer: organizer, item: icon) }
                                    .onTapGesture {
                                        if zone != .hidden { organizer.activate(icon) }
                                    }
                                    .contextMenu {
                                        ForEach(MenuZone.allCases, id: \.self) { destination in
                                            Button(destination.title) { organizer.move(icon.id, to: destination) }
                                                .disabled(destination == organizer.layout.zone(icon, left: organizer.cutoff))
                                        }
                                        Divider()
                                        Button("自动分组") { organizer.move(icon.id, to: nil) }
                                    }
                            }
                        }
                        if icons.isEmpty {
                            Text(targeted ? "松开放入" : "拖动菜单栏按钮到这里").font(.callout).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .padding(.horizontal, 6)
                    .frame(minWidth: geometry.size.width, minHeight: 70, alignment: .leading)
                    .contentShape(Rectangle())
                    .dropDestination(for: String.self) { payload, point in
                        guard let first = payload.first, let id = organizer.draggedID(first) else { return false }
                        var x: CGFloat = 6
                        let next = icons.first { icon in
                            let width = MenuButtonFace.width(icon, organizer: organizer)
                            defer { x += width + 4 }
                            return point.x < x + width / 2
                        }
                        organizer.move(id, to: zone, before: zone == .pinned ? nil : next?.id)
                        return true
                    } isTargeted: { targeted = $0 }
                }
                .scrollIndicators(.hidden)
                .scrollPosition($position)
                .onScrollGeometryChange(for: CGPoint.self) {
                    CGPoint(x: $0.contentOffset.x, y: $0.contentSize.width - $0.containerSize.width)
                } action: { _, point in metrics = point }
                .background(targeted ? Color.accentColor.opacity(0.10) : Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 11))
                .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(targeted ? Color.accentColor : .clear, lineWidth: 1.5))
            }.frame(height: 70)
        }
    }
}
