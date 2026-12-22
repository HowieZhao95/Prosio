import SwiftUI

struct SettingsRootView: View {
    let environment: AppEnvironment

    var body: some View {
        @Bindable var navigation = environment.settingsNavigation
        TabView(selection: $navigation.selection) {
            GeneralSettingsView(environment: environment)
                .tag(SettingsTab.general)
                .tabItem { Label("General", systemImage: "gearshape") }

            NotesSettingsView(notes: environment.notes)
                .tag(SettingsTab.notes)
                .tabItem { Label("便签", systemImage: "note.text") }

            MenuLayoutSettings(organizer: environment.menuOrganizer) {
                MenuBarContentView(environment: environment)
            }
            .tag(SettingsTab.menuLayout)
            .tabItem { Label("菜单栏", systemImage: "menubar.rectangle") }

            PresentationSettingsView(coordinator: environment.presentation)
                .tag(SettingsTab.presentation)
                .tabItem { Label("演示", systemImage: "cursorarrow.rays") }

            DictionarySettingsView(dictionary: environment.dictionary)
                .tag(SettingsTab.dictionary)
                .tabItem { Label("Dictionary", systemImage: "text.book.closed") }

            HistorySettingsView(history: environment.history, settings: environment.settings)
                .tag(SettingsTab.history)
                .tabItem { Label("History", systemImage: "clock.arrow.circlepath") }

            AccountSettingsView(environment: environment)
                .tag(SettingsTab.account)
                .tabItem { Label("Cloud", systemImage: "key") }
        }
        .frame(width: navigation.selection == .menuLayout ? 696 : 520,
               height: navigation.selection == .menuLayout ? 490 : 460)
        // The window title tracks the selected tab's own (localized) name.
        .navigationTitle(title(for: navigation.selection))
    }

    private func title(for tab: SettingsTab) -> LocalizedStringKey {
        switch tab {
        case .menuLayout: "菜单栏"
        case .notes: "便签"
        case .general: "General"
        case .dictionary: "Dictionary"
        case .history: "History"
        case .account: "Cloud"
        case .presentation: "演示"
        }
    }
}

#if DEBUG
#Preview {
    SettingsRootView(environment: AppEnvironment())
}
#endif
