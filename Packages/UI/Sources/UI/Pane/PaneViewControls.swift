import SwiftUI

/// The pane's view mode picker and size slider, at the right of the status bar.
struct PaneViewControls: View {
    let model: PaneViewModel

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 6) {
            Picker(String(localized: "View", bundle: .module), selection: $model.viewSettings.mode) {
                ForEach(PaneViewMode.allCases) { mode in
                    Image(systemName: mode.symbol)
                        .help(mode.title)
                        .accessibilityLabel(mode.title)
                        .tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Slider(
                value: $model.viewSettings.zoom,
                in: model.viewSettings.mode.zoomRange
            )
            .controlSize(.mini)
            .frame(width: 70)
            .accessibilityLabel(String(localized: "Size", bundle: .module))
        }
        .controlSize(.mini)
    }
}
