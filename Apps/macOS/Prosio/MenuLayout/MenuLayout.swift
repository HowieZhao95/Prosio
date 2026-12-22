import Foundation

nonisolated struct MenuIcon: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let bundle: String
    let pid: Int32
    let index: Int
    let x: Double
    let y: Double
    let width: Double

    static let prosioBundle = "app.prosio.mac"
    var isProsio: Bool { bundle == Self.prosioBundle }
    var isShelfButton: Bool { isProsio && id == Self.prosioBundle + "#shelf" }

    // Use the system control identity, not the mutable AX child index, for toggles.
    nonisolated var systemControl: String? {
        switch id {
        case "com.apple.controlcenter#bluetooth": "controlcenter-bluetooth-id"
        case "com.apple.controlcenter#sound": "controlcenter-sound-id"
        case "com.apple.controlcenter#nowplaying": "controlcenter-nowPlaying-id"
        case "com.apple.systemuiserver#siri": "controlcenter-siri-id"
        case "com.apple.systemuiserver#timemachine": "controlcenter-timeMachine-id"
        case "com.apple.TextInputMenuAgent#input": "controlcenter-textInput-id"
        default: nil
        }
    }

    static func offline(_ id: String, name: String) -> Self {
        MenuIcon(id: id, name: name, bundle: String(id.split(separator: "#").first ?? ""),
                 pid: 0, index: 0, x: 0, y: 0, width: 0)
    }
}

enum MenuZone: Int, Codable, CaseIterable {
    case pinned, shelf, hidden
    var title: String {
        switch self { case .pinned: "常驻"; case .shelf: "收纳"; case .hidden: "隐藏" }
    }
}

struct MenuLayout: Codable {
    var rules: [String: MenuZone] = [:]
    var order: [String] = []
    // A system-hidden item can disappear from AX completely. Keep a handle for restoring it.
    var hiddenNames: [String: String] = [:]

    static let storageKey = "prosio.menu.layout.v1"

    static func load(_ defaults: UserDefaults, legacy: [String: Any]) -> Self {
        if let data = defaults.data(forKey: storageKey),
           let saved = try? JSONDecoder().decode(Self.self, from: data) { return saved }
        let previous = legacy["zones"] as? [String: Int] ?? [:]
        var migrated = Self(rules: previous.compactMapValues(MenuZone.init(rawValue:)),
                            order: legacy["order"] as? [String] ?? [],
                            hiddenNames: legacy["hiddenNames"] as? [String: String] ?? [:])
        for key in migrated.hiddenNames.keys { migrated.rules[key] = .hidden }
        migrated.store(defaults)
        return migrated
    }

    func store(_ defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.storageKey) }
    }

    func arranged(_ live: [MenuIcon]) -> [MenuIcon] {
        var known = Set(live.map(\.id))
        let missing = hiddenNames.keys.sorted().filter { !known.contains($0) }
            .map { MenuIcon.offline($0, name: hiddenNames[$0]!) }
        let items = live + missing
        known.removeAll()
        let ranks = Dictionary(uniqueKeysWithValues: order.filter { known.insert($0).inserted }.enumerated().map { ($1, $0) })
        return items.sorted { ranks[$0.id, default: .max] < ranks[$1.id, default: .max] }
    }

    // A shelf shortcut is a copy. Its source stays in the physical menu bar.
    // Never use saved drag order for a view that mirrors the system bar.
    func lane(_ zone: MenuZone, items: [MenuIcon], left: Double) -> [MenuIcon] {
        if zone == .pinned {
            return items.filter {
                $0.pid != 0 && $0.x >= left && rules[$0.id] != .hidden
            }.sorted { $0.x < $1.x }
        }
        return items.filter { !$0.isProsio && self.zone($0, left: left) == zone }
    }

    // Legacy layout writes could mark a still-visible item as hidden. An
    // externally restored button must also return to the current live layout.
    mutating func reconcile(_ live: [MenuIcon]) -> Bool {
        // Early builds recorded a local-only hide for these system items,
        // keyed by a transient index. Never replay it against a different switch.
        let stale = rules.keys.filter { key in
            guard let bundle = key.split(separator: "#").first, let suffix = key.split(separator: "#").last else { return false }
            return ["com.apple.controlcenter", "com.apple.systemuiserver", "com.apple.TextInputMenuAgent"].contains(String(bundle))
                && Int(suffix) != nil && hiddenNames[key] == nil
        }
        for id in stale { rules.removeValue(forKey: id) }
        var changed = !stale.isEmpty
        for item in live where item.pid != 0 && rules[item.id] == .hidden {
            rules.removeValue(forKey: item.id)
            hiddenNames.removeValue(forKey: item.id)
            changed = true
        }
        return changed
    }

    func zone(_ item: MenuIcon, left: Double) -> MenuZone {
        rules[item.id] ?? (item.x < left ? .shelf : .pinned)
    }

    func shelf(_ items: [MenuIcon], left: Double, all: Bool) -> [MenuIcon] {
        let shortcuts = items.filter {
            !$0.isProsio && $0.pid != 0 && rules[$0.id] != .hidden && (all || $0.x < left || rules[$0.id] == .shelf)
        }
        return all ? shortcuts.sorted { $0.x < $1.x } : shortcuts
    }

    mutating func move(_ id: String, to zone: MenuZone?, before next: String?, items: [MenuIcon]) {
        guard id != next, items.contains(where: { $0.id == id }) else { return }
        rules[id] = zone
        var seen: Set<String> = [id]
        order = (items.map(\.id) + order).filter { seen.insert($0).inserted }
        order.insert(id, at: next.flatMap { order.firstIndex(of: $0) } ?? order.count)
    }

    mutating func reset() {
        rules = hiddenNames.mapValues { _ in .hidden }
        order = []
    }
}
