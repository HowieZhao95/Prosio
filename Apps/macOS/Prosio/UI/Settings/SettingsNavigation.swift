import Observation

enum SettingsTab: Hashable {
    case general, dictionary, history, account, presentation, notes, menuLayout
}

/// Selection survives a closed window. Only an explicit open request raises it,
/// including repeated requests for the same tab after closing or minimizing.
@Observable final class SettingsNavigation {
    var selection: SettingsTab = .general
    private(set) var requestID = 0

    func open(_ tab: SettingsTab? = nil) {
        if let tab { selection = tab }
        requestID += 1
    }
}
