import Testing
import Foundation

@MainActor struct MenuLayoutTests {
    private let icons = [1400, 1100, 800].enumerated().map { index, x in
        MenuIcon(id: String(index), name: "Test", bundle: "app", pid: 1, index: index,
                 x: Double(x), y: 7, width: 22)
    }

    @Test func testNotchAndHiddenOverride() {
        var layout = MenuLayout()
        #expect(layout.shelf(icons, left: 1022, all: false).map(\.id) == ["2"])
        layout.move("2", to: .pinned, before: nil, items: icons)
        #expect(layout.shelf(icons, left: 1022, all: false).map(\.id) == ["2"])
        layout.move("2", to: .hidden, before: nil, items: icons)
        // The input fixture runs right to left. The all-buttons view mirrors screen X.
        #expect(layout.shelf(icons, left: 1022, all: true).map(\.id) == ["1", "0"])
        #expect(layout.shelf(icons, left: 1022, all: false).isEmpty)
    }

    @Test func testMoveAcrossAndWithinLanes() {
        var layout = MenuLayout()
        layout.move("0", to: .shelf, before: nil, items: icons)
        #expect(layout.shelf(layout.arranged(icons), left: 1022, all: false).map(\.id) == ["2","0"])
        layout.move("0", to: .shelf, before: "2", items: layout.arranged(icons))
        #expect(layout.arranged(icons).map(\.id) == ["1","0","2"])
        layout.move("0", to: nil, before: nil, items: icons)
        #expect(layout.zone(icons[0], left: 1022) == .pinned)
    }

    @Test func testLegacyMigrationIsOnceOnlyAndKeepsRestoreHandles() {
        let name = "menu-test-\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        var layout = MenuLayout.load(defaults, legacy: ["zones": ["1":1, "2":2], "order":["1","1","2"], "hiddenNames":["2":"Test"]])
        #expect(layout.arranged(Array(icons.prefix(2))).map(\.id) == ["1","2","0"])
        layout.reset()
        layout.store(defaults)
        let loaded = MenuLayout.load(defaults, legacy: ["zones":["0":2]])
        #expect(loaded.rules == ["2":.hidden])
        #expect(loaded.arranged([]).first?.name == "Test")
    }

    @Test func visibleItemsReturnToTheirActualPositions() {
        var layout = MenuLayout(rules: ["0": .hidden, "3": .hidden], order: ["0","1","2","3"],
                                hiddenNames: ["0":"Test","3":"Offline"])
        let changed = layout.reconcile(icons)
        #expect(changed)
        #expect(layout.rules == ["3": .hidden])
        let items = layout.arranged(icons)
        #expect(layout.lane(.pinned, items: items, left: 1022).map(\.id) == ["1","0"])
        #expect(layout.lane(.hidden, items: items, left: 1022).map(\.id) == ["3"])
        let changedAgain = layout.reconcile(icons)
        #expect(!changedAgain)
    }

    @Test func physicalRowIncludesShelfSourcesAndProsioInScreenOrder() {
        let main = MenuIcon(id: "app.prosio.mac#main", name: "Prosio", bundle: MenuIcon.prosioBundle,
                            pid: 2, index: 1, x: 1220, y: 7, width: 22)
        let shelf = MenuIcon(id: "app.prosio.mac#shelf", name: "Prosio 收纳栏", bundle: MenuIcon.prosioBundle,
                             pid: 2, index: 0, x: 1190, y: 7, width: 22)
        let layout = MenuLayout(rules: ["0": .shelf], order: ["0", "2", "1"], hiddenNames: ["missing": "Offline"])
        let items = layout.arranged(icons + [main, shelf])
        #expect(layout.lane(.pinned, items: items, left: 1022).map(\.id) == ["1", shelf.id, main.id, "0"])
        #expect(layout.shelf(items, left: 1022, all: true).map(\.id) == ["2", "1", "0"])
        #expect(layout.shelf(items, left: 1022, all: false).map(\.id) == ["0", "2"])
        #expect(shelf.isShelfButton && !main.isShelfButton)
    }

    @Test func systemSwitchIsIndependentOfAXIndex() {
        let bluetooth = MenuIcon.offline("com.apple.controlcenter#bluetooth", name: "蓝牙")
        let backup = MenuIcon.offline("com.apple.systemuiserver#timemachine", name: "时间机器")
        var legacy = MenuLayout(rules: ["com.apple.controlcenter#0": .hidden])
        let migrated = legacy.reconcile([])
        #expect(migrated)
        #expect(legacy.rules.isEmpty)
        #expect(bluetooth.systemControl == "controlcenter-bluetooth-id")
        #expect(backup.systemControl == "controlcenter-timeMachine-id")
        #expect(MenuIcon.offline("com.apple.controlcenter#0", name: "蓝牙").systemControl == nil)
    }
}

@MainActor struct MenuWindowTests {
    @Test func openingSettingsSelectsBeforeTheWindowExists() {
        let navigation = SettingsNavigation()
        for tab in [SettingsTab.history, .notes, .account, .menuLayout] {
            let previous = navigation.requestID
            navigation.open(tab)
            #expect(navigation.selection == tab)
            #expect(navigation.requestID == previous + 1)
        }
        navigation.open()
        #expect(navigation.selection == .menuLayout)
    }

    @Test func tabChangesDoNotRaiseWindowsButExplicitReopenDoes() {
        let navigation = SettingsNavigation()
        navigation.selection = .notes
        #expect(navigation.requestID == 0)
        navigation.open(.notes)
        navigation.open(.notes)
        #expect(navigation.requestID == 2)
    }

    @Test func repeatedRemovalDoesNotForceReinsertionOrOpenSettings() async {
        await withOrganizer { organizer in
            organizer.mainItemInserted = false
            organizer.mainItemInserted = false
            #expect(!organizer.mainItemInserted)
            #expect(!organizer.isShelfVisible)
            organizer.restoreMainItem()
            #expect(organizer.mainItemInserted)
        }
    }

    @Test func unavailableItemDoesNotReopenShelf() async {
        await withOrganizer { organizer in
            organizer.activate(.offline("missing#0", name: "Missing"))
            await organizer.activation?.value
            #expect(organizer.notice != nil)
            #expect(!organizer.isShelfVisible)
        }
    }

    @Test func switchingToSettingsCancelsPendingActivation() async {
        await withOrganizer { organizer in
            organizer.activate(.offline("missing#0", name: "Missing"))
            let pending = organizer.activation
            organizer.dismissShelf()
            await pending?.value
            #expect(pending?.isCancelled == true)
            #expect(organizer.notice == nil)
            #expect(!organizer.isShelfVisible)
        }
    }

    private func withOrganizer(_ test: (MenuOrganizer) async -> Void) async {
        let name = "menu-window-test-\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        let organizer = MenuOrganizer(defaults: defaults, permissions: PermissionsManager()) {}
        defer {
            organizer.shutdown()
            defaults.removePersistentDomain(forName: name)
        }
        await test(organizer)
    }
}
