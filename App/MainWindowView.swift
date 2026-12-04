import SwiftUI
import UI

/// The main window: two file panes side by side. The panes are empty until M1 wires in the local provider.
struct MainWindowView: View {
    var body: some View {
        HSplitView {
            PaneTableView(items: [])
                .accessibilityLabel(String(localized: "Left pane"))
            PaneTableView(items: [])
                .accessibilityLabel(String(localized: "Right pane"))
        }
        .frame(minWidth: 900, minHeight: 500)
    }
}
