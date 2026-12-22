import SwiftUI
import Testing

@MainActor
struct MenuBarShellTests {
    @Test func everyTabReservesSpaceForActions() {
        #expect(MenuBarPane.allCases == [.voice, .capture, .meeting, .presentation, .recording, .menuLayout])
        for pane in MenuBarPane.allCases {
            let shell = MenuBarShell(selectedPane: .constant(pane)) { selected in
                Text(selected.title).frame(height: 700)
            } footer: {
                Text("便签").frame(height: 60)
            }
            let host = NSHostingController(rootView: shell)
            // The header and footer alone occupy about 190 points.
            let size = host.sizeThatFits(in: CGSize(width: 352, height: 0))
            #expect(size.height >= 280)
            #expect(size.height <= 560)
        }
    }
}
